use std::collections::BTreeSet;

use rusqlite::{Connection, OptionalExtension, Transaction, TransactionBehavior, params};
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::derive;
use crate::error::{Error, Result};
use crate::id::Id;
use crate::ops::Op;
use crate::store::{ApplyMode, Store, apply_single_op_with_mode, verify_touched_invariants};
use crate::types::{Origin, TxMeta};

pub const SYNC_ENTRY_FORMAT: u32 = 1;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncState {
    pub graph_id: Id,
    pub device_id: Id,
    pub pulled_seq: i64,
    pub head_hash: [u8; 32],
    pub snapshot_seq: i64,
    pub txn_floor: i64,
    pub view_floor: i64,
    pub rebase_epoch: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncConflict {
    pub seq: i64,
    pub ts: i64,
    pub txn_id: Id,
    pub kind: String,
    pub entity_id: Id,
    pub copy_id: Option<Id>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncTxnEntry {
    pub id: Id,
    pub device_id: Id,
    pub ts: i64,
    pub origin: Origin,
    pub actor: String,
    pub session: Option<String>,
    pub summary: String,
    pub undoes: Option<Id>,
    pub undo_group: Option<String>,
    pub ops: Vec<Op>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncViewEntry {
    pub id: Id,
    pub device_id: Id,
    pub ts: i64,
    pub actor: String,
    pub op: Op,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SyncEntry {
    Txn(SyncTxnEntry),
    View(SyncViewEntry),
}

impl SyncEntry {
    pub fn id(&self) -> Id {
        match self {
            Self::Txn(t) => t.id,
            Self::View(v) => v.id,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ApplyRemoteOutcome {
    Applied { pulled_seq: i64, rebased: bool },
    AlreadyApplied,
    Stale { current_pulled_seq: i64 },
}

#[derive(Serialize)]
struct WireTxnEntry<'a> {
    format: u32,
    kind: &'static str,
    id: Id,
    device_id: Id,
    ts: i64,
    origin: Origin,
    actor: &'a str,
    session: Option<&'a str>,
    summary: &'a str,
    undoes: Option<Id>,
    undo_group: Option<&'a str>,
    ops: Vec<Op>,
}

#[derive(Serialize)]
struct WireViewEntry<'a> {
    format: u32,
    kind: &'static str,
    id: Id,
    device_id: Id,
    ts: i64,
    actor: &'a str,
    op: Op,
}

#[derive(Deserialize)]
struct RawTxnEntry {
    id: Id,
    device_id: Id,
    ts: i64,
    origin: Origin,
    actor: String,
    session: Option<String>,
    summary: String,
    undoes: Option<Id>,
    undo_group: Option<String>,
    ops: Vec<Value>,
}

#[derive(Deserialize)]
struct RawViewEntry {
    id: Id,
    device_id: Id,
    ts: i64,
    actor: String,
    op: Value,
}

pub fn encode_entry(entry: &SyncEntry) -> Result<String> {
    match entry {
        SyncEntry::Txn(t) => {
            let wire = WireTxnEntry {
                format: SYNC_ENTRY_FORMAT,
                kind: "txn",
                id: t.id,
                device_id: t.device_id,
                ts: t.ts,
                origin: t.origin,
                actor: &t.actor,
                session: t.session.as_deref(),
                summary: &t.summary,
                undoes: t.undoes,
                undo_group: t.undo_group.as_deref(),
                ops: t.ops.iter().map(Op::without_expected_version).collect(),
            };
            Ok(serde_json::to_string(&wire)?)
        }
        SyncEntry::View(v) => {
            let wire = WireViewEntry {
                format: SYNC_ENTRY_FORMAT,
                kind: "view",
                id: v.id,
                device_id: v.device_id,
                ts: v.ts,
                actor: &v.actor,
                op: v.op.without_expected_version(),
            };
            Ok(serde_json::to_string(&wire)?)
        }
    }
}

pub fn decode_entry(raw: &str) -> Result<SyncEntry> {
    let value: Value = serde_json::from_str(raw)?;
    let format = value
        .get("format")
        .and_then(Value::as_u64)
        .ok_or_else(|| Error::InvariantViolation("sync entry missing format".to_string()))?;
    let format_u32 = u32::try_from(format).unwrap_or(u32::MAX);
    if format_u32 > SYNC_ENTRY_FORMAT {
        return Err(Error::SyncFormatTooNew(format_u32));
    }
    if format_u32 == 0 {
        return Err(Error::InvariantViolation(
            "sync entry format 0 is invalid".to_string(),
        ));
    }
    let kind = value
        .get("kind")
        .and_then(Value::as_str)
        .ok_or_else(|| Error::InvariantViolation("sync entry missing kind".to_string()))?;

    match kind {
        "txn" => {
            let parsed: RawTxnEntry = serde_json::from_value(value)?;
            let mut ops = Vec::with_capacity(parsed.ops.len());
            for op_val in parsed.ops {
                let op: Op = serde_json::from_value(op_val)
                    .map_err(|_| Error::SyncFormatTooNew(format_u32))?;
                ops.push(op.without_expected_version());
            }
            Ok(SyncEntry::Txn(SyncTxnEntry {
                id: parsed.id,
                device_id: parsed.device_id,
                ts: parsed.ts,
                origin: parsed.origin,
                actor: parsed.actor,
                session: parsed.session,
                summary: parsed.summary,
                undoes: parsed.undoes,
                undo_group: parsed.undo_group,
                ops,
            }))
        }
        "view" => {
            let parsed: RawViewEntry = serde_json::from_value(value)?;
            let op: Op = serde_json::from_value(parsed.op)
                .map_err(|_| Error::SyncFormatTooNew(format_u32))?;
            if !op.is_view_state() {
                return Err(Error::SyncFormatTooNew(format_u32));
            }
            Ok(SyncEntry::View(SyncViewEntry {
                id: parsed.id,
                device_id: parsed.device_id,
                ts: parsed.ts,
                actor: parsed.actor,
                op,
            }))
        }
        _ => Err(Error::SyncFormatTooNew(format_u32)),
    }
}

pub(crate) fn read_sync_state(conn: &Connection) -> Result<Option<SyncState>> {
    let row = conn
        .query_row(
            "SELECT graph_id, device_id, pulled_seq, head_hash, snapshot_seq,
                    txn_floor, view_floor, rebase_epoch
             FROM sync_state
             LIMIT 1",
            [],
            |r| {
                Ok((
                    r.get::<_, Vec<u8>>(0)?,
                    r.get::<_, Vec<u8>>(1)?,
                    r.get::<_, i64>(2)?,
                    r.get::<_, Vec<u8>>(3)?,
                    r.get::<_, i64>(4)?,
                    r.get::<_, i64>(5)?,
                    r.get::<_, i64>(6)?,
                    r.get::<_, i64>(7)?,
                ))
            },
        )
        .optional()?;

    let Some((
        graph_bytes,
        device_bytes,
        pulled_seq,
        hash_bytes,
        snapshot_seq,
        txn_floor,
        view_floor,
        rebase_epoch,
    )) = row
    else {
        return Ok(None);
    };

    let graph_id = Id::from_slice(&graph_bytes)
        .ok_or_else(|| Error::InvariantViolation("invalid graph_id in sync_state".to_string()))?;
    let device_id = Id::from_slice(&device_bytes)
        .ok_or_else(|| Error::InvariantViolation("invalid device_id in sync_state".to_string()))?;
    let head_hash: [u8; 32] = hash_bytes.try_into().map_err(|_| {
        Error::InvariantViolation("invalid head_hash length in sync_state".to_string())
    })?;

    Ok(Some(SyncState {
        graph_id,
        device_id,
        pulled_seq,
        head_hash,
        snapshot_seq,
        txn_floor,
        view_floor,
        rebase_epoch,
    }))
}

pub(crate) fn local_device_id(conn: &Connection) -> Result<Option<Id>> {
    let bytes: Option<Vec<u8>> = conn
        .prepare_cached("SELECT device_id FROM sync_state LIMIT 1")?
        .query_row([], |r| r.get(0))
        .optional()?;
    bytes
        .map(|b| {
            Id::from_slice(&b).ok_or_else(|| {
                Error::InvariantViolation("invalid device_id in sync_state".to_string())
            })
        })
        .transpose()
}

pub(crate) fn current_rebase_epoch(conn: &Connection) -> Result<i64> {
    Ok(conn
        .prepare_cached("SELECT rebase_epoch FROM sync_state LIMIT 1")?
        .query_row([], |r| r.get(0))
        .optional()?
        .unwrap_or(0))
}

fn has_pending_in_conn(conn: &Connection, state: &SyncState) -> Result<bool> {
    let has_txn: Option<i64> = conn
        .query_row(
            "SELECT 1 FROM txns
             WHERE server_seq IS NULL
               AND seq > ?1
               AND (device_id IS NULL OR device_id = ?2)
             LIMIT 1",
            params![state.txn_floor, state.device_id.as_bytes().as_slice()],
            |r| r.get(0),
        )
        .optional()?;
    if has_txn.is_some() {
        return Ok(true);
    }
    let has_view: Option<i64> = conn
        .query_row(
            "SELECT 1 FROM view_log
             WHERE server_seq IS NULL
               AND seq > ?1
               AND (device_id IS NULL OR device_id = ?2)
             LIMIT 1",
            params![state.view_floor, state.device_id.as_bytes().as_slice()],
            |r| r.get(0),
        )
        .optional()?;
    Ok(has_view.is_some())
}

fn entry_exists_locally(tx: &Transaction<'_>, entry: &SyncEntry) -> Result<bool> {
    let found: Option<i64> = match entry {
        SyncEntry::Txn(t) => tx
            .prepare_cached("SELECT 1 FROM txns WHERE id = ?1 LIMIT 1")?
            .query_row(params![t.id.as_bytes().as_slice()], |r| r.get(0))
            .optional()?,
        SyncEntry::View(v) => tx
            .prepare_cached("SELECT 1 FROM view_log WHERE id = ?1 LIMIT 1")?
            .query_row(params![v.id.as_bytes().as_slice()], |r| r.get(0))
            .optional()?,
    };
    Ok(found.is_some())
}

fn mark_own_entry_seq(tx: &Transaction<'_>, seq: i64, entry: &SyncEntry) -> Result<()> {
    match entry {
        SyncEntry::Txn(t) => {
            tx.prepare_cached("UPDATE txns SET server_seq = ?1 WHERE id = ?2")?
                .execute(params![seq, t.id.as_bytes().as_slice()])?;
        }
        SyncEntry::View(v) => {
            tx.prepare_cached("UPDATE view_log SET server_seq = ?1 WHERE id = ?2")?
                .execute(params![seq, v.id.as_bytes().as_slice()])?;
        }
    }
    Ok(())
}

fn apply_remote_txn_entry(
    tx: &Transaction<'_>,
    server_seq: i64,
    entry: &SyncTxnEntry,
) -> Result<()> {
    let meta = TxMeta {
        origin: entry.origin,
        actor: entry.actor.clone(),
        session: entry.session.clone(),
        summary: entry.summary.clone(),
        undo_group: entry.undo_group.clone(),
    };
    let mut applied_content = Vec::with_capacity(entry.ops.len());
    let mut all_touched = BTreeSet::new();
    let mut renamed_pages = BTreeSet::new();

    for raw_op in &entry.ops {
        let op = raw_op.without_expected_version();
        let applied = apply_single_op_with_mode(tx, &op, &meta, entry.ts, ApplyMode::Remote)?;
        if let Op::RenamePage { id, .. } = &op {
            renamed_pages.insert(*id);
        }
        all_touched.extend(applied.touched.iter().copied());
        applied_content.push(applied);
    }

    derive::sync_derived_in_tx(tx, &all_touched, &renamed_pages)?;
    verify_touched_invariants(tx, &all_touched)?;

    let id_rev = entry.id.reversed_hex();
    tx.execute(
        "INSERT INTO txns (
            id, id_rev, ts, origin, actor, session, summary, undoes, undo_group, device_id, server_seq
         ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
        params![
            entry.id.as_bytes().as_slice(),
            id_rev,
            entry.ts,
            entry.origin.as_str(),
            entry.actor,
            entry.session,
            entry.summary,
            entry.undoes.map(|id| id.as_bytes().to_vec()),
            entry.undo_group,
            entry.device_id.as_bytes().as_slice(),
            server_seq,
        ],
    )?;

    for (seq, item) in applied_content.iter().enumerate() {
        tx.execute(
            "INSERT INTO ops (txn_id, seq, forward, inverse) VALUES (?1, ?2, ?3, ?4)",
            params![
                entry.id.as_bytes().as_slice(),
                seq as i64,
                serde_json::to_string(&item.forward)?,
                serde_json::to_string(&item.inverse)?,
            ],
        )?;
    }

    for entity_id in &all_touched {
        tx.execute(
            "INSERT INTO txn_blocks (txn_id, block_id) VALUES (?1, ?2)",
            params![
                entry.id.as_bytes().as_slice(),
                entity_id.as_bytes().as_slice(),
            ],
        )?;
    }

    Ok(())
}

fn apply_remote_view_entry(
    tx: &Transaction<'_>,
    server_seq: i64,
    entry: &SyncViewEntry,
) -> Result<()> {
    let meta = TxMeta::new(Origin::User, &entry.actor, "");
    apply_single_op_with_mode(tx, &entry.op, &meta, entry.ts, ApplyMode::Remote)?;
    tx.execute(
        "INSERT INTO view_log (ts, actor, op, id, device_id, server_seq)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
        params![
            entry.ts,
            entry.actor,
            serde_json::to_string(&entry.op)?,
            entry.id.as_bytes().as_slice(),
            entry.device_id.as_bytes().as_slice(),
            server_seq,
        ],
    )?;
    Ok(())
}

impl Store {
    pub fn sync_state(&self) -> Result<Option<SyncState>> {
        read_sync_state(&self.conn)
    }

    pub fn enable_sync(&mut self, graph_id: Id, device_id: Id) -> Result<SyncState> {
        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        if read_sync_state(&tx)?.is_some() {
            return Err(Error::SyncAlreadyEnabled);
        }
        let txn_floor: i64 =
            tx.query_row("SELECT COALESCE(MAX(seq), 0) FROM txns", [], |r| r.get(0))?;
        let view_floor: i64 =
            tx.query_row("SELECT COALESCE(MAX(seq), 0) FROM view_log", [], |r| {
                r.get(0)
            })?;
        let head_hash = [0u8; 32];
        tx.execute(
            "INSERT INTO sync_state (
                graph_id, device_id, pulled_seq, head_hash, snapshot_seq,
                txn_floor, view_floor, rebase_epoch
             ) VALUES (?1, ?2, 0, ?3, 0, ?4, ?5, 0)",
            params![
                graph_id.as_bytes().as_slice(),
                device_id.as_bytes().as_slice(),
                head_hash.as_slice(),
                txn_floor,
                view_floor,
            ],
        )?;
        tx.commit()?;
        Ok(SyncState {
            graph_id,
            device_id,
            pulled_seq: 0,
            head_hash,
            snapshot_seq: 0,
            txn_floor,
            view_floor,
            rebase_epoch: 0,
        })
    }

    pub fn sync_conflicts(&self) -> Result<Vec<SyncConflict>> {
        let mut stmt = self.conn.prepare(
            "SELECT seq, ts, txn_id, kind, entity_id, copy_id
             FROM sync_conflicts
             ORDER BY seq ASC",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, i64>(1)?,
                r.get::<_, Vec<u8>>(2)?,
                r.get::<_, String>(3)?,
                r.get::<_, Vec<u8>>(4)?,
                r.get::<_, Option<Vec<u8>>>(5)?,
            ))
        })?;
        let mut out = Vec::new();
        for row in rows {
            let (seq, ts, txn_bytes, kind, entity_bytes, copy_bytes) = row?;
            let txn_id = Id::from_slice(&txn_bytes).ok_or_else(|| {
                Error::InvariantViolation("invalid txn_id in sync_conflicts".to_string())
            })?;
            let entity_id = Id::from_slice(&entity_bytes).ok_or_else(|| {
                Error::InvariantViolation("invalid entity_id in sync_conflicts".to_string())
            })?;
            let copy_id = copy_bytes
                .map(|b| {
                    Id::from_slice(&b).ok_or_else(|| {
                        Error::InvariantViolation("invalid copy_id in sync_conflicts".to_string())
                    })
                })
                .transpose()?;
            out.push(SyncConflict {
                seq,
                ts,
                txn_id,
                kind,
                entity_id,
                copy_id,
            });
        }
        Ok(out)
    }

    pub fn has_pending_entries(&self) -> Result<bool> {
        let state = read_sync_state(&self.conn)?.ok_or(Error::SyncNotEnabled)?;
        has_pending_in_conn(&self.conn, &state)
    }

    pub fn pending_entries(&self, max_count: usize) -> Result<Vec<SyncEntry>> {
        let state = read_sync_state(&self.conn)?.ok_or(Error::SyncNotEnabled)?;
        if max_count == 0 {
            return Ok(Vec::new());
        }

        let mut out = Vec::new();
        {
            let mut stmt = self.conn.prepare(
                "SELECT id, device_id, ts, origin, actor, session, summary, undoes, undo_group
                 FROM txns
                 WHERE server_seq IS NULL
                   AND seq > ?1
                   AND (device_id IS NULL OR device_id = ?2)
                 ORDER BY seq ASC
                 LIMIT ?3",
            )?;
            let mut ops_stmt = self
                .conn
                .prepare("SELECT forward FROM ops WHERE txn_id = ?1 ORDER BY seq ASC")?;
            let rows = stmt.query_map(
                params![
                    state.txn_floor,
                    state.device_id.as_bytes().as_slice(),
                    max_count as i64
                ],
                |r| {
                    Ok((
                        r.get::<_, Vec<u8>>(0)?,
                        r.get::<_, Option<Vec<u8>>>(1)?,
                        r.get::<_, i64>(2)?,
                        r.get::<_, String>(3)?,
                        r.get::<_, String>(4)?,
                        r.get::<_, Option<String>>(5)?,
                        r.get::<_, String>(6)?,
                        r.get::<_, Option<Vec<u8>>>(7)?,
                        r.get::<_, Option<String>>(8)?,
                    ))
                },
            )?;
            for row in rows {
                let (
                    id_bytes,
                    dev_bytes,
                    ts,
                    origin_str,
                    actor,
                    session,
                    summary,
                    undoes_bytes,
                    undo_group,
                ) = row?;
                let id = Id::from_slice(&id_bytes).ok_or_else(|| {
                    Error::InvariantViolation("invalid txn id in pending_entries".to_string())
                })?;
                let device_id = match dev_bytes {
                    Some(b) => Id::from_slice(&b).ok_or_else(|| {
                        Error::InvariantViolation("invalid device_id in txns".to_string())
                    })?,
                    None => state.device_id,
                };
                let origin = Origin::parse(&origin_str).ok_or_else(|| {
                    Error::InvariantViolation(format!("invalid origin in txns: {origin_str}"))
                })?;
                let undoes = undoes_bytes
                    .map(|b| {
                        Id::from_slice(&b).ok_or_else(|| {
                            Error::InvariantViolation("invalid undoes id in txns".to_string())
                        })
                    })
                    .transpose()?;
                let mut ops = Vec::new();
                let op_rows = ops_stmt
                    .query_map(params![id.as_bytes().as_slice()], |r| r.get::<_, String>(0))?;
                for op_row in op_rows {
                    let op: Op = serde_json::from_str(&op_row?)?;
                    ops.push(op.without_expected_version());
                }
                out.push(SyncEntry::Txn(SyncTxnEntry {
                    id,
                    device_id,
                    ts,
                    origin,
                    actor,
                    session,
                    summary,
                    undoes,
                    undo_group,
                    ops,
                }));
            }
        }

        if out.len() < max_count {
            let remaining = (max_count - out.len()) as i64;
            let mut stmt = self.conn.prepare(
                "SELECT id, device_id, ts, actor, op
                 FROM view_log
                 WHERE server_seq IS NULL
                   AND seq > ?1
                   AND (device_id IS NULL OR device_id = ?2)
                 ORDER BY seq ASC
                 LIMIT ?3",
            )?;
            let rows = stmt.query_map(
                params![
                    state.view_floor,
                    state.device_id.as_bytes().as_slice(),
                    remaining
                ],
                |r| {
                    Ok((
                        r.get::<_, Option<Vec<u8>>>(0)?,
                        r.get::<_, Option<Vec<u8>>>(1)?,
                        r.get::<_, i64>(2)?,
                        r.get::<_, String>(3)?,
                        r.get::<_, String>(4)?,
                    ))
                },
            )?;
            for row in rows {
                let (id_bytes, dev_bytes, ts, actor, op_json) = row?;
                let id = id_bytes.and_then(|b| Id::from_slice(&b)).ok_or_else(|| {
                    Error::InvariantViolation("missing view_log id on pending row".to_string())
                })?;
                let device_id = match dev_bytes {
                    Some(b) => Id::from_slice(&b).ok_or_else(|| {
                        Error::InvariantViolation("invalid device_id in view_log".to_string())
                    })?,
                    None => state.device_id,
                };
                let op: Op = serde_json::from_str(&op_json)?;
                out.push(SyncEntry::View(SyncViewEntry {
                    id,
                    device_id,
                    ts,
                    actor,
                    op,
                }));
            }
        }

        Ok(out)
    }

    pub fn apply_remote(
        &mut self,
        after_seq: i64,
        entries: &[(i64, SyncEntry)],
        new_head_hash: [u8; 32],
    ) -> Result<ApplyRemoteOutcome> {
        for (idx, (seq, _)) in entries.iter().enumerate() {
            let expected = after_seq + (idx as i64) + 1;
            if *seq != expected {
                return Err(Error::InvariantViolation(format!(
                    "non-contiguous server_seq: expected {expected}, got {seq}"
                )));
            }
        }

        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let state = read_sync_state(&tx)?.ok_or(Error::SyncNotEnabled)?;

        let last_seq = entries.last().map(|(s, _)| *s).unwrap_or(after_seq);
        if state.pulled_seq >= last_seq {
            if entries.is_empty() && state.pulled_seq != after_seq {
                return Ok(ApplyRemoteOutcome::Stale {
                    current_pulled_seq: state.pulled_seq,
                });
            }
            return Ok(ApplyRemoteOutcome::AlreadyApplied);
        }
        if state.pulled_seq != after_seq {
            return Ok(ApplyRemoteOutcome::Stale {
                current_pulled_seq: state.pulled_seq,
            });
        }

        let mut has_foreign = false;
        let mut is_own = Vec::with_capacity(entries.len());
        for (_, entry) in entries {
            let own = entry_exists_locally(&tx, entry)?;
            if !own {
                has_foreign = true;
            }
            is_own.push(own);
        }

        if !has_foreign {
            for (seq, entry) in entries {
                mark_own_entry_seq(&tx, *seq, entry)?;
            }
            tx.execute(
                "UPDATE sync_state SET pulled_seq = ?1, head_hash = ?2",
                params![last_seq, new_head_hash.as_slice()],
            )?;
            tx.commit()?;
            return Ok(ApplyRemoteOutcome::Applied {
                pulled_seq: last_seq,
                rebased: false,
            });
        }

        if has_pending_in_conn(&tx, &state)? {
            return Err(Error::InvariantViolation(
                "rebase not yet implemented".to_string(),
            ));
        }

        for ((seq, entry), own) in entries.iter().zip(is_own.iter()) {
            if *own {
                mark_own_entry_seq(&tx, *seq, entry)?;
                continue;
            }
            match entry {
                SyncEntry::Txn(t) => apply_remote_txn_entry(&tx, *seq, t)?,
                SyncEntry::View(v) => apply_remote_view_entry(&tx, *seq, v)?,
            }
        }

        tx.execute(
            "UPDATE sync_state SET pulled_seq = ?1, head_hash = ?2",
            params![last_seq, new_head_hash.as_slice()],
        )?;
        tx.commit()?;
        Ok(ApplyRemoteOutcome::Applied {
            pulled_seq: last_seq,
            rebased: false,
        })
    }
}
