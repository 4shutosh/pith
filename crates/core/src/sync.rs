use std::collections::{BTreeSet, HashMap, HashSet};
use std::io::{Read, Write};

use chrono::{DateTime, Datelike};
use rusqlite::{Connection, OptionalExtension, Transaction, TransactionBehavior, params};
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::derive;
use crate::error::{Error, Result};
use crate::id::Id;
use crate::journal::format_journal_day;
use crate::ops::Op;
use crate::order;
use crate::parser;
use crate::store::{
    AppliedOp, ApplyMode, Store, apply_single_op_with_mode, ensure_not_ancestor, fetch_block,
    fetch_page, verify_invariants_conn, verify_touched_invariants,
};
use crate::types::{Origin, TxMeta};

pub const SYNC_ENTRY_FORMAT: u32 = 1;
pub const SNAPSHOT_FORMAT: u32 = 1;
const CANONICAL_STATE_VERSION: u8 = 1;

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

struct StoredPendingOp {
    forward: Op,
    inverse: Vec<Op>,
}

struct StoredPendingTxn {
    id: Id,
    device_id: Option<Id>,
    ts: i64,
    origin: Origin,
    actor: String,
    session: Option<String>,
    summary: String,
    undoes: Option<Id>,
    undo_group: Option<String>,
    ops: Vec<StoredPendingOp>,
}

struct StoredPendingView {
    id: Id,
    device_id: Option<Id>,
    ts: i64,
    actor: String,
    op: Op,
}

enum SavedEntityVersion {
    Block { version: i64, content: String },
    Page { version: i64, title: String },
}

#[derive(Default)]
struct RemoteEffects {
    content_edited: HashSet<Id>,
    moved: HashSet<Id>,
    deleted: HashSet<Id>,
    created: HashSet<Id>,
    subtree_touched: HashSet<Id>,
    page_touched: HashSet<Id>,
    renamed: HashSet<Id>,
}

impl RemoteEffects {
    fn mentions_any(&self, ids: &[Id]) -> bool {
        ids.iter().any(|id| {
            self.content_edited.contains(id)
                || self.moved.contains(id)
                || self.deleted.contains(id)
                || self.created.contains(id)
                || self.subtree_touched.contains(id)
                || self.page_touched.contains(id)
                || self.renamed.contains(id)
        })
    }
}

#[derive(Default)]
struct RebaseState {
    page_remap: HashMap<Id, Id>,
    copy_of: HashMap<Id, Id>,
}

enum RestoreOutcome {
    AlreadyLive,
    Restored,
    Blocked { holder_page: Option<Id> },
}

struct ConflictRecord {
    kind: &'static str,
    entity_id: Id,
    copy_id: Option<Id>,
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

#[derive(Default)]
struct BatchDerived {
    touched: BTreeSet<Id>,
    renamed: BTreeSet<Id>,
    fresh_blocks: HashSet<Id>,
}

fn fetch_parent_id(tx: &Transaction<'_>, id: Id) -> Result<Option<Id>> {
    let bytes: Option<Vec<u8>> = tx
        .prepare_cached("SELECT parent_id FROM blocks WHERE id = ?1")?
        .query_row(params![id.as_bytes().as_slice()], |r| r.get(0))
        .optional()?
        .flatten();
    bytes
        .map(|b| {
            Id::from_slice(&b)
                .ok_or_else(|| Error::InvariantViolation("invalid parent_id bytes".to_string()))
        })
        .transpose()
}

fn block_ancestors_from_parent(
    tx: &Transaction<'_>,
    id: Id,
    first_parent: Option<Id>,
) -> Result<Vec<Id>> {
    let Some(mut cur) = first_parent else {
        return Ok(Vec::new());
    };
    let mut ancestors = Vec::new();
    let mut seen = HashSet::new();
    seen.insert(id);
    while seen.insert(cur) {
        ancestors.push(cur);
        match fetch_parent_id(tx, cur)? {
            Some(next) => cur = next,
            None => break,
        }
    }
    Ok(ancestors)
}

fn block_ancestors(tx: &Transaction<'_>, id: Id) -> Result<Vec<Id>> {
    let first = fetch_parent_id(tx, id)?;
    block_ancestors_from_parent(tx, id, first)
}

fn apply_remote_txn_entry(
    tx: &Transaction<'_>,
    server_seq: i64,
    entry: &SyncTxnEntry,
    mut effects: Option<&mut RemoteEffects>,
    derived: &mut BatchDerived,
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

    for raw_op in &entry.ops {
        let op = raw_op.without_expected_version();
        let pre_update_content = match &op {
            Op::UpdateBlock { id, .. } => fetch_block(tx, *id)?.map(|b| (b.content, b.page_id)),
            _ => None,
        };
        let pre_move_info = match &op {
            Op::MoveBlock { id, .. } => {
                if let Some(b) = fetch_block(tx, *id)? {
                    Some((
                        b.page_id,
                        block_ancestors_from_parent(tx, *id, b.parent_id)?,
                    ))
                } else {
                    None
                }
            }
            _ => None,
        };

        let applied = apply_single_op_with_mode(tx, &op, &meta, entry.ts, ApplyMode::Remote)?;
        match &op {
            Op::RenamePage { id, .. } | Op::CreatePage { id, .. } => {
                derived.renamed.insert(*id);
            }
            Op::InsertBlock { id, .. } => {
                derived.fresh_blocks.insert(*id);
            }
            _ => {}
        }

        if let Some(eff) = effects.as_deref_mut() {
            match &op {
                Op::CreatePage { id, .. } => {
                    eff.created.insert(*id);
                }
                Op::RenamePage { id, .. } => {
                    eff.renamed.insert(*id);
                }
                Op::DeletePage { .. } => {
                    eff.deleted.extend(applied.touched.iter().copied());
                }
                Op::InsertBlock {
                    id,
                    page_id,
                    parent_id,
                    ..
                } => {
                    eff.created.insert(*id);
                    eff.page_touched.insert(*page_id);
                    eff.subtree_touched
                        .extend(block_ancestors_from_parent(tx, *id, *parent_id)?);
                }
                Op::UpdateBlock { id, content, .. } => {
                    if let Some((old_content, page_id)) = pre_update_content {
                        if old_content != *content {
                            eff.content_edited.insert(*id);
                        }
                        eff.page_touched.insert(page_id);
                    }
                    eff.subtree_touched.extend(block_ancestors(tx, *id)?);
                }
                Op::MoveBlock {
                    id,
                    page_id,
                    parent_id,
                    ..
                } => {
                    eff.moved.insert(*id);
                    eff.page_touched.insert(*page_id);
                    if let Some((old_page_id, old_ancestors)) = pre_move_info {
                        eff.page_touched.insert(old_page_id);
                        eff.subtree_touched.extend(old_ancestors);
                    }
                    eff.subtree_touched
                        .extend(block_ancestors_from_parent(tx, *id, *parent_id)?);
                }
                Op::DeleteBlock { .. } => {
                    eff.deleted.extend(applied.touched.iter().copied());
                }
                Op::RestoreBlock { id } => {
                    if let Some(b) = fetch_block(tx, *id)? {
                        eff.page_touched.insert(b.page_id);
                        eff.subtree_touched.extend(block_ancestors_from_parent(
                            tx,
                            *id,
                            b.parent_id,
                        )?);
                    }
                }
                Op::RestorePage { .. }
                | Op::SetCollapsed { .. }
                | Op::SetPageFavorite { .. }
                | Op::SetPageShowLinkedRefs { .. }
                | Op::SetPageShowUnlinkedRefs { .. }
                | Op::SetPageTracked { .. }
                | Op::SetPageDefaultTag { .. }
                | Op::SetPageDocumentMode { .. } => {}
            }
        }

        all_touched.extend(applied.touched.iter().copied());
        applied_content.push(applied);
    }

    derived.touched.extend(all_touched.iter().copied());

    let id_rev = entry.id.reversed_hex();
    tx.prepare_cached(
        "INSERT INTO txns (
            id, id_rev, ts, origin, actor, session, summary, undoes, undo_group, device_id, server_seq
         ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
    )?
    .execute(params![
        entry.id.as_bytes().as_slice(),
        id_rev,
        entry.ts,
        entry.origin.as_str(),
        entry.actor,
        entry.session,
        entry.summary,
        entry.undoes.as_ref().map(|id| id.as_bytes().as_slice()),
        entry.undo_group,
        entry.device_id.as_bytes().as_slice(),
        server_seq,
    ])?;

    {
        let mut op_stmt = tx.prepare_cached(
            "INSERT INTO ops (txn_id, seq, forward, inverse) VALUES (?1, ?2, ?3, ?4)",
        )?;
        for (seq, item) in applied_content.iter().enumerate() {
            op_stmt.execute(params![
                entry.id.as_bytes().as_slice(),
                seq as i64,
                serde_json::to_string(&item.forward)?,
                serde_json::to_string(&item.inverse)?,
            ])?;
        }
    }

    {
        let mut tb_stmt =
            tx.prepare_cached("INSERT INTO txn_blocks (txn_id, block_id) VALUES (?1, ?2)")?;
        for entity_id in &all_touched {
            tb_stmt.execute(params![
                entry.id.as_bytes().as_slice(),
                entity_id.as_bytes().as_slice(),
            ])?;
        }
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
    tx.prepare_cached(
        "INSERT INTO view_log (ts, actor, op, id, device_id, server_seq)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
    )?
    .execute(params![
        entry.ts,
        entry.actor,
        serde_json::to_string(&entry.op)?,
        entry.id.as_bytes().as_slice(),
        entry.device_id.as_bytes().as_slice(),
        server_seq,
    ])?;
    Ok(())
}

fn is_precondition_error(err: &Error) -> bool {
    matches!(
        err,
        Error::NotFound(_)
            | Error::DeletedEntity(_)
            | Error::AlreadyExists(_)
            | Error::PageTitleExists { .. }
            | Error::JournalDayExists { .. }
            | Error::CycleDetected(_)
            | Error::ParentPageMismatch { .. }
            | Error::TagNotTracked(_)
            | Error::JournalCannotBeTag(_)
            | Error::JournalCannotBeDocument(_)
    )
}

fn physically_delete_block(tx: &Transaction<'_>, id: Id) -> Result<()> {
    let seq: Option<i64> = tx
        .prepare_cached("SELECT seq FROM blocks WHERE id = ?1")?
        .query_row(params![id.as_bytes().as_slice()], |r| r.get(0))
        .optional()?;
    let Some(seq) = seq else {
        return Ok(());
    };
    tx.prepare_cached("DELETE FROM refs WHERE src_block = ?1")?
        .execute(params![id.as_bytes().as_slice()])?;
    tx.prepare_cached("DELETE FROM props WHERE block_id = ?1")?
        .execute(params![id.as_bytes().as_slice()])?;
    tx.prepare_cached("DELETE FROM tasks WHERE block_id = ?1")?
        .execute(params![id.as_bytes().as_slice()])?;
    tx.prepare_cached("DELETE FROM blocks_fts WHERE rowid = ?1")?
        .execute(params![seq])?;
    tx.prepare_cached("DELETE FROM blocks WHERE id = ?1")?
        .execute(params![id.as_bytes().as_slice()])?;
    Ok(())
}

fn physically_delete_page(tx: &Transaction<'_>, id: Id) -> Result<()> {
    let seq: Option<i64> = tx
        .prepare_cached("SELECT seq FROM pages WHERE id = ?1")?
        .query_row(params![id.as_bytes().as_slice()], |r| r.get(0))
        .optional()?;
    let Some(seq) = seq else {
        return Ok(());
    };
    tx.prepare_cached("DELETE FROM pages_fts WHERE rowid = ?1")?
        .execute(params![seq])?;
    tx.prepare_cached("DELETE FROM pages WHERE id = ?1")?
        .execute(params![id.as_bytes().as_slice()])?;
    Ok(())
}

fn load_pending_txns(tx: &Transaction<'_>, state: &SyncState) -> Result<Vec<StoredPendingTxn>> {
    let mut stmt = tx.prepare(
        "SELECT id, device_id, ts, origin, actor, session, summary, undoes, undo_group
         FROM txns
         WHERE server_seq IS NULL
           AND seq > ?1
           AND (device_id IS NULL OR device_id = ?2)
         ORDER BY seq ASC",
    )?;
    let mut ops_stmt =
        tx.prepare("SELECT forward, inverse FROM ops WHERE txn_id = ?1 ORDER BY seq ASC")?;
    let rows = stmt.query_map(
        params![state.txn_floor, state.device_id.as_bytes().as_slice()],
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

    let mut out = Vec::new();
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
        let id = Id::from_slice(&id_bytes)
            .ok_or_else(|| Error::InvariantViolation("invalid pending txn id".to_string()))?;
        let device_id = dev_bytes
            .map(|b| {
                Id::from_slice(&b).ok_or_else(|| {
                    Error::InvariantViolation("invalid pending txn device_id".to_string())
                })
            })
            .transpose()?;
        let origin = Origin::parse(&origin_str)
            .ok_or_else(|| Error::InvariantViolation(format!("invalid origin: {origin_str}")))?;
        let undoes = undoes_bytes
            .map(|b| {
                Id::from_slice(&b)
                    .ok_or_else(|| Error::InvariantViolation("invalid undoes id".to_string()))
            })
            .transpose()?;

        let mut ops = Vec::new();
        let op_rows = ops_stmt.query_map(params![id.as_bytes().as_slice()], |r| {
            Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
        })?;
        for op_row in op_rows {
            let (fwd_json, inv_json) = op_row?;
            ops.push(StoredPendingOp {
                forward: serde_json::from_str(&fwd_json)?,
                inverse: serde_json::from_str(&inv_json)?,
            });
        }

        out.push(StoredPendingTxn {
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
        });
    }
    Ok(out)
}

fn load_pending_views(tx: &Transaction<'_>, state: &SyncState) -> Result<Vec<StoredPendingView>> {
    let mut stmt = tx.prepare(
        "SELECT id, device_id, ts, actor, op
         FROM view_log
         WHERE server_seq IS NULL
           AND seq > ?1
           AND (device_id IS NULL OR device_id = ?2)
         ORDER BY seq ASC",
    )?;
    let rows = stmt.query_map(
        params![state.view_floor, state.device_id.as_bytes().as_slice()],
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

    let mut out = Vec::new();
    for row in rows {
        let (id_bytes, dev_bytes, ts, actor, op_json) = row?;
        let id = id_bytes.and_then(|b| Id::from_slice(&b)).ok_or_else(|| {
            Error::InvariantViolation("missing view_log id on pending row".to_string())
        })?;
        let device_id = dev_bytes
            .map(|b| {
                Id::from_slice(&b).ok_or_else(|| {
                    Error::InvariantViolation("invalid pending view device_id".to_string())
                })
            })
            .transpose()?;
        let op: Op = serde_json::from_str(&op_json)?;
        out.push(StoredPendingView {
            id,
            device_id,
            ts,
            actor,
            op,
        });
    }
    Ok(out)
}

fn record_pre_rebase_versions(
    tx: &Transaction<'_>,
    pending_txns: &[StoredPendingTxn],
) -> Result<HashMap<Id, SavedEntityVersion>> {
    let mut touched_ids = BTreeSet::new();
    let mut stmt = tx.prepare("SELECT block_id FROM txn_blocks WHERE txn_id = ?1")?;
    for txn in pending_txns {
        let rows = stmt.query_map(params![txn.id.as_bytes().as_slice()], |r| {
            r.get::<_, Vec<u8>>(0)
        })?;
        for row in rows {
            let bytes = row?;
            if let Some(id) = Id::from_slice(&bytes) {
                touched_ids.insert(id);
            }
        }
    }

    let mut saved = HashMap::new();
    for id in touched_ids {
        if let Some(block) = fetch_block(tx, id)? {
            saved.insert(
                id,
                SavedEntityVersion::Block {
                    version: block.version,
                    content: block.content,
                },
            );
        } else if let Some(page) = fetch_page(tx, id)? {
            saved.insert(
                id,
                SavedEntityVersion::Page {
                    version: page.version,
                    title: page.title,
                },
            );
        }
    }
    Ok(saved)
}

fn find_live_page_by_title_or_journal(
    tx: &Connection,
    title_lower: &str,
    journal_day: Option<i32>,
    exclude: Option<Id>,
) -> Result<Option<Id>> {
    let by_title: Option<Vec<u8>> = tx
        .query_row(
            "SELECT id FROM pages WHERE title_lower = ?1 AND deleted_at IS NULL",
            params![title_lower],
            |r| r.get(0),
        )
        .optional()?;
    if let Some(bytes) = by_title {
        let id = Id::from_slice(&bytes)
            .ok_or_else(|| Error::InvariantViolation("invalid page id".to_string()))?;
        if exclude != Some(id) {
            return Ok(Some(id));
        }
    }
    if let Some(day) = journal_day {
        let by_day: Option<Vec<u8>> = tx
            .query_row(
                "SELECT id FROM pages WHERE journal_day = ?1 AND deleted_at IS NULL",
                params![day],
                |r| r.get(0),
            )
            .optional()?;
        if let Some(bytes) = by_day {
            let id = Id::from_slice(&bytes)
                .ok_or_else(|| Error::InvariantViolation("invalid page id".to_string()))?;
            if exclude != Some(id) {
                return Ok(Some(id));
            }
        }
    }
    Ok(None)
}

fn find_free_page_title(tx: &Connection, base: &str, exclude: Id) -> Result<String> {
    let mut suffix = 2u32;
    loop {
        let candidate = format!("{base} ({suffix})");
        let lower = candidate.to_lowercase();
        if find_live_page_by_title_or_journal(tx, &lower, None, Some(exclude))?.is_none() {
            return Ok(candidate);
        }
        suffix += 1;
    }
}

fn order_key_after_block(tx: &Connection, block_id: Id) -> Result<String> {
    let block = fetch_block(tx, block_id)?.ok_or(Error::NotFound(block_id))?;
    let next_key: Option<String> = match block.parent_id {
        Some(pid) => tx
            .query_row(
                "SELECT order_key FROM blocks
                 WHERE page_id = ?1 AND parent_id = ?2 AND deleted_at IS NULL AND order_key > ?3
                 ORDER BY order_key ASC
                 LIMIT 1",
                params![
                    block.page_id.as_bytes().as_slice(),
                    pid.as_bytes().as_slice(),
                    block.order_key
                ],
                |r| r.get(0),
            )
            .optional()?,
        None => tx
            .query_row(
                "SELECT order_key FROM blocks
                 WHERE page_id = ?1 AND parent_id IS NULL AND deleted_at IS NULL AND order_key > ?2
                 ORDER BY order_key ASC
                 LIMIT 1",
                params![block.page_id.as_bytes().as_slice(), block.order_key],
                |r| r.get(0),
            )
            .optional()?,
    };
    order::between(Some(&block.order_key), next_key.as_deref())
}

fn order_key_end_of_page(tx: &Connection, page_id: Id) -> Result<String> {
    let max_key: Option<String> = tx
        .query_row(
            "SELECT MAX(order_key) FROM blocks
             WHERE page_id = ?1 AND parent_id IS NULL AND deleted_at IS NULL",
            params![page_id.as_bytes().as_slice()],
            |r| r.get(0),
        )
        .optional()?
        .flatten();
    order::between(max_key.as_deref(), None)
}

fn utc_journal_day_from_ts(ts_millis: i64) -> (i32, String) {
    if let Some(dt) = DateTime::from_timestamp_millis(ts_millis) {
        let date = dt.date_naive();
        let day = date.year() * 10_000 + (date.month() as i32) * 100 + (date.day() as i32);
        return (day, format_journal_day(day));
    }
    (19700101, "1970-01-01".to_string())
}

fn remap_op(op: &Op, remap: &HashMap<Id, Id>) -> Op {
    if remap.is_empty() {
        return op.without_expected_version();
    }
    let map_id = |id: Id| *remap.get(&id).unwrap_or(&id);
    match op.without_expected_version() {
        Op::CreatePage {
            id,
            title,
            journal_day,
            document_mode,
        } => Op::CreatePage {
            id,
            title,
            journal_day,
            document_mode,
        },
        Op::RenamePage { id, title, .. } => Op::RenamePage {
            id: map_id(id),
            title,
            expected_version: None,
        },
        Op::DeletePage { id, .. } => Op::DeletePage {
            id: map_id(id),
            expected_version: None,
        },
        Op::RestorePage { id } => Op::RestorePage { id: map_id(id) },
        Op::InsertBlock {
            id,
            page_id,
            parent_id,
            order_key,
            content,
        } => Op::InsertBlock {
            id,
            page_id: map_id(page_id),
            parent_id,
            order_key,
            content: parser::remap_page_ids(&content, remap),
        },
        Op::UpdateBlock { id, content, .. } => Op::UpdateBlock {
            id,
            content: parser::remap_page_ids(&content, remap),
            expected_version: None,
        },
        Op::MoveBlock {
            id,
            page_id,
            parent_id,
            order_key,
            ..
        } => Op::MoveBlock {
            id,
            page_id: map_id(page_id),
            parent_id,
            order_key,
            expected_version: None,
        },
        Op::DeleteBlock { id, .. } => Op::DeleteBlock {
            id,
            expected_version: None,
        },
        Op::RestoreBlock { id } => Op::RestoreBlock { id },
        Op::SetCollapsed { id, collapsed } => Op::SetCollapsed { id, collapsed },
        Op::SetPageFavorite { id, favorite } => Op::SetPageFavorite {
            id: map_id(id),
            favorite,
        },
        Op::SetPageShowLinkedRefs { id, show } => Op::SetPageShowLinkedRefs {
            id: map_id(id),
            show,
        },
        Op::SetPageShowUnlinkedRefs { id, show } => Op::SetPageShowUnlinkedRefs {
            id: map_id(id),
            show,
        },
        Op::SetPageTracked { id, tracked } => Op::SetPageTracked {
            id: map_id(id),
            tracked,
        },
        Op::SetPageDefaultTag { id, is_default } => Op::SetPageDefaultTag {
            id: map_id(id),
            is_default,
        },
        Op::SetPageDocumentMode { id, document_mode } => Op::SetPageDocumentMode {
            id: map_id(id),
            document_mode,
        },
    }
}

fn op_targets(op: &Op) -> Vec<Id> {
    match op {
        Op::CreatePage { id, .. }
        | Op::RenamePage { id, .. }
        | Op::DeletePage { id, .. }
        | Op::RestorePage { id }
        | Op::UpdateBlock { id, .. }
        | Op::DeleteBlock { id, .. }
        | Op::RestoreBlock { id }
        | Op::SetCollapsed { id, .. }
        | Op::SetPageFavorite { id, .. }
        | Op::SetPageShowLinkedRefs { id, .. }
        | Op::SetPageShowUnlinkedRefs { id, .. }
        | Op::SetPageTracked { id, .. }
        | Op::SetPageDefaultTag { id, .. }
        | Op::SetPageDocumentMode { id, .. } => vec![*id],
        Op::InsertBlock {
            id,
            page_id,
            parent_id,
            ..
        }
        | Op::MoveBlock {
            id,
            page_id,
            parent_id,
            ..
        } => {
            let mut out = vec![*id, *page_id];
            if let Some(pid) = parent_id {
                out.push(*pid);
            }
            out
        }
    }
}

fn restore_chain_of_page(
    tx: &Connection,
    page_id: Id,
    meta: &TxMeta,
    ts: i64,
    out_applied: &mut Vec<AppliedOp>,
) -> Result<RestoreOutcome> {
    let Some(page) = fetch_page(tx, page_id)? else {
        return Ok(RestoreOutcome::Blocked { holder_page: None });
    };
    if page.deleted_at.is_none() {
        return Ok(RestoreOutcome::AlreadyLive);
    }
    if let Some(holder) =
        find_live_page_by_title_or_journal(tx, &page.title_lower, page.journal_day, Some(page_id))?
    {
        return Ok(RestoreOutcome::Blocked {
            holder_page: Some(holder),
        });
    }
    let op = Op::RestorePage { id: page_id };
    let applied = apply_single_op_with_mode(tx, &op, meta, ts, ApplyMode::Remote)?;
    out_applied.push(applied);
    Ok(RestoreOutcome::Restored)
}

fn restore_chain_of_block(
    tx: &Connection,
    block_id: Id,
    meta: &TxMeta,
    ts: i64,
    out_applied: &mut Vec<AppliedOp>,
) -> Result<RestoreOutcome> {
    let Some(target) = fetch_block(tx, block_id)? else {
        return Ok(RestoreOutcome::Blocked { holder_page: None });
    };

    let mut chain = vec![block_id];
    let mut seen = HashSet::new();
    seen.insert(block_id);
    let mut cur = target.parent_id;
    let mut root_page_id = target.page_id;
    while let Some(pid) = cur {
        if !seen.insert(pid) {
            return Ok(RestoreOutcome::Blocked { holder_page: None });
        }
        let Some(parent) = fetch_block(tx, pid)? else {
            return Ok(RestoreOutcome::Blocked { holder_page: None });
        };
        chain.push(pid);
        root_page_id = parent.page_id;
        cur = parent.parent_id;
    }

    let mut restored_any = false;
    match restore_chain_of_page(tx, root_page_id, meta, ts, out_applied)? {
        RestoreOutcome::Blocked { holder_page } => {
            return Ok(RestoreOutcome::Blocked { holder_page });
        }
        RestoreOutcome::Restored => restored_any = true,
        RestoreOutcome::AlreadyLive => {}
    }

    for &bid in chain.iter().rev() {
        let Some(b) = fetch_block(tx, bid)? else {
            return Ok(RestoreOutcome::Blocked { holder_page: None });
        };
        if b.deleted_at.is_some() {
            let op = Op::RestoreBlock { id: bid };
            let applied = apply_single_op_with_mode(tx, &op, meta, ts, ApplyMode::Remote)?;
            out_applied.push(applied);
            restored_any = true;
        }
    }

    if restored_any {
        Ok(RestoreOutcome::Restored)
    } else {
        Ok(RestoreOutcome::AlreadyLive)
    }
}

fn make_conflict_copy(
    tx: &Connection,
    target_block: Id,
    text: &str,
    meta: &TxMeta,
    ts: i64,
    out_applied: &mut Vec<AppliedOp>,
) -> Result<Id> {
    let target = fetch_block(tx, target_block)?.ok_or(Error::NotFound(target_block))?;
    let order_key = order_key_after_block(tx, target_block)?;
    let copy_id = Id::new();
    let op = Op::InsertBlock {
        id: copy_id,
        page_id: target.page_id,
        parent_id: target.parent_id,
        order_key,
        content: format!("{text}\nconflict-of:: (({target_block}))"),
    };
    let applied = apply_single_op_with_mode(tx, &op, meta, ts, ApplyMode::Remote)?;
    out_applied.push(applied);
    Ok(copy_id)
}

enum RehomeText<'a> {
    Insert { id: Id, content: &'a str },
    Update { target: Id, content: &'a str },
}

fn rehome_text_op(
    tx: &Connection,
    txn_ts: i64,
    preferred_holder_page: Option<Id>,
    text_op: RehomeText<'_>,
    meta: &TxMeta,
    out_applied: &mut Vec<AppliedOp>,
    rebase_state: &mut RebaseState,
) -> Result<Id> {
    let home_page = if let Some(holder) = preferred_holder_page
        && fetch_page(tx, holder)?.is_some_and(|p| p.deleted_at.is_none())
    {
        holder
    } else {
        let (day, title) = utc_journal_day_from_ts(txn_ts);
        if let Some(existing) =
            find_live_page_by_title_or_journal(tx, &title.to_lowercase(), Some(day), None)?
        {
            existing
        } else {
            let new_page_id = Id::new();
            let create = Op::CreatePage {
                id: new_page_id,
                title,
                journal_day: Some(day),
                document_mode: false,
            };
            let applied = apply_single_op_with_mode(tx, &create, meta, txn_ts, ApplyMode::Remote)?;
            out_applied.push(applied);
            new_page_id
        }
    };

    let order_key = order_key_end_of_page(tx, home_page)?;
    match text_op {
        RehomeText::Insert { id, content } => {
            let block_id = if fetch_block(tx, id)?.is_some() {
                Id::new()
            } else {
                id
            };
            let op = Op::InsertBlock {
                id: block_id,
                page_id: home_page,
                parent_id: None,
                order_key,
                content: content.to_string(),
            };
            let applied = apply_single_op_with_mode(tx, &op, meta, txn_ts, ApplyMode::Remote)?;
            out_applied.push(applied);
            Ok(block_id)
        }
        RehomeText::Update { target, content } => {
            let copy_id = Id::new();
            let op = Op::InsertBlock {
                id: copy_id,
                page_id: home_page,
                parent_id: None,
                order_key,
                content: format!("{content}\nconflict-of:: (({target}))"),
            };
            let applied = apply_single_op_with_mode(tx, &op, meta, txn_ts, ApplyMode::Remote)?;
            out_applied.push(applied);
            rebase_state.copy_of.insert(target, copy_id);
            Ok(copy_id)
        }
    }
}

fn holder_for_blocked_page(tx: &Connection, page_id: Id) -> Result<Option<Id>> {
    let Some(page) = fetch_page(tx, page_id)? else {
        return Ok(None);
    };
    find_live_page_by_title_or_journal(tx, &page.title_lower, page.journal_day, Some(page_id))
}

struct RebaseTxnCtx<'a> {
    meta: &'a TxMeta,
    txn_ts: i64,
    effects: &'a RemoteEffects,
    rebase_state: &'a mut RebaseState,
    applied: Vec<AppliedOp>,
    conflicts: Vec<ConflictRecord>,
}

fn reapply_pending_op(
    tx: &mut Transaction<'_>,
    raw_op: &Op,
    ctx: &mut RebaseTxnCtx<'_>,
) -> Result<()> {
    let meta = ctx.meta;
    let txn_ts = ctx.txn_ts;
    let effects = ctx.effects;
    let rebase_state = &mut *ctx.rebase_state;
    let out_applied = &mut ctx.applied;
    let out_conflicts = &mut ctx.conflicts;
    let op = remap_op(raw_op, &rebase_state.page_remap);
    let targets = op_targets(&op);
    let has_copy =
        matches!(&op, Op::UpdateBlock { id, .. } if rebase_state.copy_of.contains_key(id));

    if !has_copy && !effects.mentions_any(&targets) {
        let sp = tx.savepoint()?;
        match apply_single_op_with_mode(&sp, &op, meta, txn_ts, ApplyMode::Remote) {
            Ok(applied) => {
                sp.commit()?;
                out_applied.push(applied);
                return Ok(());
            }
            Err(err) if is_precondition_error(&err) => {
                drop(sp);
            }
            Err(err) => return Err(err),
        }
    }

    match op {
        Op::UpdateBlock { id: b, content, .. } => {
            if let Some(&copy_id) = rebase_state.copy_of.get(&b) {
                let sp = tx.savepoint()?;
                let update_copy = Op::UpdateBlock {
                    id: copy_id,
                    content: format!("{content}\nconflict-of:: (({b}))"),
                    expected_version: None,
                };
                match apply_single_op_with_mode(&sp, &update_copy, meta, txn_ts, ApplyMode::Remote)
                {
                    Ok(applied) => {
                        sp.commit()?;
                        out_applied.push(applied);
                        return Ok(());
                    }
                    Err(err) if is_precondition_error(&err) => {
                        drop(sp);
                        let new_id = rehome_text_op(
                            tx,
                            txn_ts,
                            None,
                            RehomeText::Update {
                                target: b,
                                content: &content,
                            },
                            meta,
                            out_applied,
                            rebase_state,
                        )?;
                        out_conflicts.push(ConflictRecord {
                            kind: "rehomed",
                            entity_id: b,
                            copy_id: Some(new_id),
                        });
                        return Ok(());
                    }
                    Err(err) => return Err(err),
                }
            }

            let sp = tx.savepoint()?;
            let mut local_applied = Vec::new();
            let restore_outcome = restore_chain_of_block(&sp, b, meta, txn_ts, &mut local_applied)?;
            match restore_outcome {
                RestoreOutcome::Blocked { holder_page } => {
                    drop(sp);
                    let new_id = rehome_text_op(
                        tx,
                        txn_ts,
                        holder_page,
                        RehomeText::Update {
                            target: b,
                            content: &content,
                        },
                        meta,
                        out_applied,
                        rebase_state,
                    )?;
                    out_conflicts.push(ConflictRecord {
                        kind: "rehomed",
                        entity_id: b,
                        copy_id: Some(new_id),
                    });
                    return Ok(());
                }
                RestoreOutcome::Restored | RestoreOutcome::AlreadyLive => {
                    let restored = matches!(restore_outcome, RestoreOutcome::Restored);
                    if effects.content_edited.contains(&b) {
                        match make_conflict_copy(&sp, b, &content, meta, txn_ts, &mut local_applied)
                        {
                            Ok(copy_id) => {
                                sp.commit()?;
                                out_applied.extend(local_applied);
                                rebase_state.copy_of.insert(b, copy_id);
                                if restored {
                                    out_conflicts.push(ConflictRecord {
                                        kind: "edit_delete",
                                        entity_id: b,
                                        copy_id: None,
                                    });
                                }
                                out_conflicts.push(ConflictRecord {
                                    kind: "edit_edit",
                                    entity_id: b,
                                    copy_id: Some(copy_id),
                                });
                            }
                            Err(err) if is_precondition_error(&err) => {
                                drop(sp);
                                let new_id = rehome_text_op(
                                    tx,
                                    txn_ts,
                                    None,
                                    RehomeText::Update {
                                        target: b,
                                        content: &content,
                                    },
                                    meta,
                                    out_applied,
                                    rebase_state,
                                )?;
                                out_conflicts.push(ConflictRecord {
                                    kind: "rehomed",
                                    entity_id: b,
                                    copy_id: Some(new_id),
                                });
                            }
                            Err(err) => return Err(err),
                        }
                    } else {
                        let update = Op::UpdateBlock {
                            id: b,
                            content: content.clone(),
                            expected_version: None,
                        };
                        match apply_single_op_with_mode(
                            &sp,
                            &update,
                            meta,
                            txn_ts,
                            ApplyMode::Remote,
                        ) {
                            Ok(applied) => {
                                local_applied.push(applied);
                                sp.commit()?;
                                out_applied.extend(local_applied);
                                if restored {
                                    out_conflicts.push(ConflictRecord {
                                        kind: "edit_delete",
                                        entity_id: b,
                                        copy_id: None,
                                    });
                                }
                            }
                            Err(err) if is_precondition_error(&err) => {
                                drop(sp);
                                let new_id = rehome_text_op(
                                    tx,
                                    txn_ts,
                                    None,
                                    RehomeText::Update {
                                        target: b,
                                        content: &content,
                                    },
                                    meta,
                                    out_applied,
                                    rebase_state,
                                )?;
                                out_conflicts.push(ConflictRecord {
                                    kind: "rehomed",
                                    entity_id: b,
                                    copy_id: Some(new_id),
                                });
                            }
                            Err(err) => return Err(err),
                        }
                    }
                }
            }
        }

        Op::InsertBlock {
            id,
            mut page_id,
            parent_id,
            order_key,
            content,
        } => {
            let sp = tx.savepoint()?;
            let mut local_applied = Vec::new();
            let mut restored_target = false;
            if let Some(pid) = parent_id {
                match restore_chain_of_block(&sp, pid, meta, txn_ts, &mut local_applied)? {
                    RestoreOutcome::Blocked { holder_page } => {
                        let fallback_holder = match holder_page {
                            Some(h) => Some(h),
                            None => holder_for_blocked_page(&sp, page_id)?,
                        };
                        drop(sp);
                        let new_id = rehome_text_op(
                            tx,
                            txn_ts,
                            fallback_holder,
                            RehomeText::Insert {
                                id,
                                content: &content,
                            },
                            meta,
                            out_applied,
                            rebase_state,
                        )?;
                        out_conflicts.push(ConflictRecord {
                            kind: "rehomed",
                            entity_id: id,
                            copy_id: Some(new_id),
                        });
                        return Ok(());
                    }
                    RestoreOutcome::Restored => restored_target = true,
                    RestoreOutcome::AlreadyLive => {}
                }
                if let Some(parent) = fetch_block(&sp, pid)? {
                    page_id = parent.page_id;
                }
            } else {
                match restore_chain_of_page(&sp, page_id, meta, txn_ts, &mut local_applied)? {
                    RestoreOutcome::Blocked { holder_page } => {
                        drop(sp);
                        let new_id = rehome_text_op(
                            tx,
                            txn_ts,
                            holder_page,
                            RehomeText::Insert {
                                id,
                                content: &content,
                            },
                            meta,
                            out_applied,
                            rebase_state,
                        )?;
                        out_conflicts.push(ConflictRecord {
                            kind: "rehomed",
                            entity_id: id,
                            copy_id: Some(new_id),
                        });
                        return Ok(());
                    }
                    RestoreOutcome::Restored => restored_target = true,
                    RestoreOutcome::AlreadyLive => {}
                }
            }

            let insert = Op::InsertBlock {
                id,
                page_id,
                parent_id,
                order_key,
                content: content.clone(),
            };
            match apply_single_op_with_mode(&sp, &insert, meta, txn_ts, ApplyMode::Remote) {
                Ok(applied) => {
                    local_applied.push(applied);
                    sp.commit()?;
                    out_applied.extend(local_applied);
                    if restored_target {
                        out_conflicts.push(ConflictRecord {
                            kind: "into_deleted",
                            entity_id: id,
                            copy_id: None,
                        });
                    }
                }
                Err(err) if is_precondition_error(&err) => {
                    drop(sp);
                    let new_id = rehome_text_op(
                        tx,
                        txn_ts,
                        None,
                        RehomeText::Insert {
                            id,
                            content: &content,
                        },
                        meta,
                        out_applied,
                        rebase_state,
                    )?;
                    out_conflicts.push(ConflictRecord {
                        kind: "rehomed",
                        entity_id: id,
                        copy_id: Some(new_id),
                    });
                }
                Err(err) => return Err(err),
            }
        }

        Op::MoveBlock {
            id: b,
            mut page_id,
            parent_id,
            order_key,
            ..
        } => {
            let sp = tx.savepoint()?;
            let mut local_applied = Vec::new();
            let restored_source =
                match restore_chain_of_block(&sp, b, meta, txn_ts, &mut local_applied)? {
                    RestoreOutcome::Blocked { .. } => {
                        drop(sp);
                        out_conflicts.push(ConflictRecord {
                            kind: "edit_delete",
                            entity_id: b,
                            copy_id: None,
                        });
                        return Ok(());
                    }
                    RestoreOutcome::Restored => true,
                    RestoreOutcome::AlreadyLive => false,
                };

            let restored_target = if let Some(pid) = parent_id {
                match restore_chain_of_block(&sp, pid, meta, txn_ts, &mut local_applied)? {
                    RestoreOutcome::Blocked { .. } => {
                        drop(sp);
                        out_conflicts.push(ConflictRecord {
                            kind: "into_deleted",
                            entity_id: b,
                            copy_id: None,
                        });
                        return Ok(());
                    }
                    RestoreOutcome::Restored => true,
                    RestoreOutcome::AlreadyLive => false,
                }
            } else {
                match restore_chain_of_page(&sp, page_id, meta, txn_ts, &mut local_applied)? {
                    RestoreOutcome::Blocked { .. } => {
                        drop(sp);
                        out_conflicts.push(ConflictRecord {
                            kind: "into_deleted",
                            entity_id: b,
                            copy_id: None,
                        });
                        return Ok(());
                    }
                    RestoreOutcome::Restored => true,
                    RestoreOutcome::AlreadyLive => false,
                }
            };

            if let Some(pid) = parent_id {
                if let Some(parent) = fetch_block(&sp, pid)? {
                    page_id = parent.page_id;
                }
                if pid == b || ensure_not_ancestor(&sp, b, pid).is_err() {
                    drop(sp);
                    out_conflicts.push(ConflictRecord {
                        kind: "move_cycle",
                        entity_id: b,
                        copy_id: None,
                    });
                    return Ok(());
                }
            }

            let mv = Op::MoveBlock {
                id: b,
                page_id,
                parent_id,
                order_key,
                expected_version: None,
            };
            match apply_single_op_with_mode(&sp, &mv, meta, txn_ts, ApplyMode::Remote) {
                Ok(applied) => {
                    local_applied.push(applied);
                    sp.commit()?;
                    out_applied.extend(local_applied);
                    if restored_source {
                        out_conflicts.push(ConflictRecord {
                            kind: "edit_delete",
                            entity_id: b,
                            copy_id: None,
                        });
                    }
                    if restored_target {
                        out_conflicts.push(ConflictRecord {
                            kind: "into_deleted",
                            entity_id: b,
                            copy_id: None,
                        });
                    }
                }
                Err(err) if is_precondition_error(&err) => {
                    drop(sp);
                    out_conflicts.push(ConflictRecord {
                        kind: "dropped",
                        entity_id: b,
                        copy_id: None,
                    });
                }
                Err(err) => return Err(err),
            }
        }

        Op::DeleteBlock { id: b, .. } => {
            let Some(block) = fetch_block(tx, b)? else {
                return Ok(());
            };
            if block.deleted_at.is_some() {
                return Ok(());
            }
            if effects.content_edited.contains(&b) || effects.subtree_touched.contains(&b) {
                out_conflicts.push(ConflictRecord {
                    kind: "delete_edit",
                    entity_id: b,
                    copy_id: None,
                });
                return Ok(());
            }
            let sp = tx.savepoint()?;
            match apply_single_op_with_mode(
                &sp,
                &Op::DeleteBlock {
                    id: b,
                    expected_version: None,
                },
                meta,
                txn_ts,
                ApplyMode::Remote,
            ) {
                Ok(applied) => {
                    sp.commit()?;
                    out_applied.push(applied);
                }
                Err(err) if is_precondition_error(&err) => {
                    drop(sp);
                    out_conflicts.push(ConflictRecord {
                        kind: "dropped",
                        entity_id: b,
                        copy_id: None,
                    });
                }
                Err(err) => return Err(err),
            }
        }

        Op::RestoreBlock { id: b } => {
            let Some(block) = fetch_block(tx, b)? else {
                return Ok(());
            };
            if block.deleted_at.is_none() {
                return Ok(());
            }
            let parent_or_page_deleted = match block.parent_id {
                Some(pid) => fetch_block(tx, pid)?.is_none_or(|p| p.deleted_at.is_some()),
                None => false,
            } || fetch_page(tx, block.page_id)?
                .is_none_or(|p| p.deleted_at.is_some());

            let sp = tx.savepoint()?;
            let mut local_applied = Vec::new();
            match restore_chain_of_block(&sp, b, meta, txn_ts, &mut local_applied)? {
                RestoreOutcome::Blocked { .. } => {
                    drop(sp);
                    out_conflicts.push(ConflictRecord {
                        kind: "into_deleted",
                        entity_id: b,
                        copy_id: None,
                    });
                }
                RestoreOutcome::Restored | RestoreOutcome::AlreadyLive => {
                    sp.commit()?;
                    out_applied.extend(local_applied);
                    if parent_or_page_deleted {
                        out_conflicts.push(ConflictRecord {
                            kind: "into_deleted",
                            entity_id: b,
                            copy_id: None,
                        });
                    }
                }
            }
        }

        Op::CreatePage {
            id: p,
            title,
            journal_day,
            document_mode,
        } => {
            let title_lower = title.to_lowercase();
            if let Some(existing) =
                find_live_page_by_title_or_journal(tx, &title_lower, journal_day, None)?
            {
                rebase_state.page_remap.insert(p, existing);
                return Ok(());
            }
            let sp = tx.savepoint()?;
            let create = Op::CreatePage {
                id: p,
                title,
                journal_day,
                document_mode,
            };
            match apply_single_op_with_mode(&sp, &create, meta, txn_ts, ApplyMode::Remote) {
                Ok(applied) => {
                    sp.commit()?;
                    out_applied.push(applied);
                }
                Err(err) if is_precondition_error(&err) => {
                    drop(sp);
                    out_conflicts.push(ConflictRecord {
                        kind: "dropped",
                        entity_id: p,
                        copy_id: None,
                    });
                }
                Err(err) => return Err(err),
            }
        }

        Op::RenamePage { id: p, title, .. } => {
            let sp = tx.savepoint()?;
            let mut local_applied = Vec::new();
            match restore_chain_of_page(&sp, p, meta, txn_ts, &mut local_applied)? {
                RestoreOutcome::Blocked { .. } => {
                    drop(sp);
                    out_conflicts.push(ConflictRecord {
                        kind: "title_taken",
                        entity_id: p,
                        copy_id: None,
                    });
                    return Ok(());
                }
                RestoreOutcome::Restored | RestoreOutcome::AlreadyLive => {}
            }

            let title_lower = title.to_lowercase();
            let (final_title, conflict) = if find_live_page_by_title_or_journal(
                &sp,
                &title_lower,
                None,
                Some(p),
            )?
            .is_some()
            {
                (find_free_page_title(&sp, &title, p)?, true)
            } else {
                (title, false)
            };

            let rename = Op::RenamePage {
                id: p,
                title: final_title,
                expected_version: None,
            };
            match apply_single_op_with_mode(&sp, &rename, meta, txn_ts, ApplyMode::Remote) {
                Ok(applied) => {
                    local_applied.push(applied);
                    sp.commit()?;
                    out_applied.extend(local_applied);
                    if conflict {
                        out_conflicts.push(ConflictRecord {
                            kind: "title_taken",
                            entity_id: p,
                            copy_id: None,
                        });
                    }
                }
                Err(err) if is_precondition_error(&err) => {
                    drop(sp);
                    out_conflicts.push(ConflictRecord {
                        kind: "dropped",
                        entity_id: p,
                        copy_id: None,
                    });
                }
                Err(err) => return Err(err),
            }
        }

        Op::DeletePage { id: p, .. } => {
            let Some(page) = fetch_page(tx, p)? else {
                return Ok(());
            };
            if page.deleted_at.is_some() {
                return Ok(());
            }
            if effects.page_touched.contains(&p) {
                out_conflicts.push(ConflictRecord {
                    kind: "delete_edit",
                    entity_id: p,
                    copy_id: None,
                });
                return Ok(());
            }
            let sp = tx.savepoint()?;
            match apply_single_op_with_mode(
                &sp,
                &Op::DeletePage {
                    id: p,
                    expected_version: None,
                },
                meta,
                txn_ts,
                ApplyMode::Remote,
            ) {
                Ok(applied) => {
                    sp.commit()?;
                    out_applied.push(applied);
                }
                Err(err) if is_precondition_error(&err) => {
                    drop(sp);
                    out_conflicts.push(ConflictRecord {
                        kind: "dropped",
                        entity_id: p,
                        copy_id: None,
                    });
                }
                Err(err) => return Err(err),
            }
        }

        Op::RestorePage { id: p } => {
            let Some(page) = fetch_page(tx, p)? else {
                return Ok(());
            };
            if page.deleted_at.is_none() {
                return Ok(());
            }
            if find_live_page_by_title_or_journal(tx, &page.title_lower, page.journal_day, Some(p))?
                .is_some()
            {
                out_conflicts.push(ConflictRecord {
                    kind: "title_taken",
                    entity_id: p,
                    copy_id: None,
                });
                return Ok(());
            }
            let sp = tx.savepoint()?;
            match apply_single_op_with_mode(
                &sp,
                &Op::RestorePage { id: p },
                meta,
                txn_ts,
                ApplyMode::Remote,
            ) {
                Ok(applied) => {
                    sp.commit()?;
                    out_applied.push(applied);
                }
                Err(err) if is_precondition_error(&err) => {
                    drop(sp);
                    out_conflicts.push(ConflictRecord {
                        kind: "dropped",
                        entity_id: p,
                        copy_id: None,
                    });
                }
                Err(err) => return Err(err),
            }
        }

        Op::SetPageTracked { .. }
        | Op::SetPageDefaultTag { .. }
        | Op::SetPageDocumentMode { .. } => {
            let sp = tx.savepoint()?;
            match apply_single_op_with_mode(&sp, &op, meta, txn_ts, ApplyMode::Remote) {
                Ok(applied) => {
                    sp.commit()?;
                    out_applied.push(applied);
                }
                Err(err) if is_precondition_error(&err) => {
                    drop(sp);
                }
                Err(err) => return Err(err),
            }
        }

        Op::SetCollapsed { .. }
        | Op::SetPageFavorite { .. }
        | Op::SetPageShowLinkedRefs { .. }
        | Op::SetPageShowUnlinkedRefs { .. } => {}
    }

    Ok(())
}

fn write_len_prefixed_str<W: Write>(writer: &mut W, s: &str) -> Result<()> {
    let bytes = s.as_bytes();
    writer
        .write_all(&(bytes.len() as u64).to_le_bytes())
        .map_err(|e| Error::InvariantViolation(format!("canonical write failed: {e}")))?;
    writer
        .write_all(bytes)
        .map_err(|e| Error::InvariantViolation(format!("canonical write failed: {e}")))?;
    Ok(())
}

fn write_bytes<W: Write>(writer: &mut W, bytes: &[u8]) -> Result<()> {
    writer
        .write_all(bytes)
        .map_err(|e| Error::InvariantViolation(format!("canonical write failed: {e}")))
}

fn default_true() -> bool {
    true
}

#[derive(Serialize, Deserialize)]
struct SnapshotPage {
    id: Id,
    title: String,
    journal_day: Option<i32>,
    document_mode: bool,
    favorite: bool,
    tracked: bool,
    default_tag: bool,
    #[serde(default = "default_true")]
    show_linked_refs: bool,
    #[serde(default = "default_true")]
    show_unlinked_refs: bool,
    created_at: i64,
    updated_at: i64,
    created_by: String,
    updated_by: String,
    deleted_at: Option<i64>,
}

#[derive(Serialize, Deserialize)]
struct SnapshotBlock {
    id: Id,
    page_id: Id,
    parent_id: Option<Id>,
    order_key: String,
    content: String,
    collapsed: bool,
    created_at: i64,
    updated_at: i64,
    created_by: String,
    updated_by: String,
    deleted_at: Option<i64>,
}

#[derive(Deserialize)]
struct SnapshotFormatHeader {
    format: u64,
}

#[derive(Serialize, Deserialize)]
struct Snapshot {
    format: u32,
    graph_id: Id,
    pulled_seq: i64,
    head_hash: [u8; 32],
    pages: Vec<SnapshotPage>,
    blocks: Vec<SnapshotBlock>,
}

struct ReadTxGuard<'a> {
    conn: &'a Connection,
    active: bool,
}

impl<'a> ReadTxGuard<'a> {
    fn begin(conn: &'a Connection) -> Result<Self> {
        conn.execute_batch("BEGIN DEFERRED")?;
        Ok(Self { conn, active: true })
    }

    fn finish(mut self) -> Result<()> {
        self.active = false;
        self.conn.execute_batch("COMMIT")?;
        Ok(())
    }
}

impl Drop for ReadTxGuard<'_> {
    fn drop(&mut self) {
        if self.active {
            let _ = self.conn.execute_batch("ROLLBACK");
        }
    }
}

impl Store {
    pub fn set_snapshot_seq(&mut self, seq: i64) -> Result<()> {
        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        if read_sync_state(&tx)?.is_none() {
            return Err(Error::SyncNotEnabled);
        }
        tx.execute(
            "UPDATE sync_state SET snapshot_seq = MAX(snapshot_seq, ?1)",
            params![seq],
        )?;
        tx.commit()?;
        Ok(())
    }

    pub fn write_snapshot<W: Write>(&self, writer: &mut W) -> Result<()> {
        let guard = ReadTxGuard::begin(&self.conn)?;
        let state = read_sync_state(&self.conn)?.ok_or(Error::SyncNotEnabled)?;
        if has_pending_in_conn(&self.conn, &state)? {
            return Err(Error::SyncPendingEntries);
        }

        let mut pages = Vec::new();
        {
            let mut stmt = self.conn.prepare(
                "SELECT id, title, journal_day, document_mode, favorite, tracked, default_tag,
                        show_linked_refs, show_unlinked_refs,
                        created_at, updated_at, created_by, updated_by, deleted_at
                 FROM pages
                 ORDER BY id ASC",
            )?;
            let rows = stmt.query_map([], |r| {
                Ok((
                    r.get::<_, Vec<u8>>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, Option<i32>>(2)?,
                    r.get::<_, i64>(3)?,
                    r.get::<_, i64>(4)?,
                    r.get::<_, i64>(5)?,
                    r.get::<_, i64>(6)?,
                    r.get::<_, i64>(7)?,
                    r.get::<_, i64>(8)?,
                    r.get::<_, i64>(9)?,
                    r.get::<_, i64>(10)?,
                    r.get::<_, String>(11)?,
                    r.get::<_, String>(12)?,
                    r.get::<_, Option<i64>>(13)?,
                ))
            })?;
            for row in rows {
                let (
                    id_b,
                    title,
                    journal_day,
                    doc_mode,
                    favorite,
                    tracked,
                    default_tag,
                    show_linked_refs,
                    show_unlinked_refs,
                    created_at,
                    updated_at,
                    created_by,
                    updated_by,
                    deleted_at,
                ) = row?;
                let id = Id::from_slice(&id_b)
                    .ok_or_else(|| Error::InvariantViolation("invalid page id".to_string()))?;
                pages.push(SnapshotPage {
                    id,
                    title,
                    journal_day,
                    document_mode: doc_mode != 0,
                    favorite: favorite != 0,
                    tracked: tracked != 0,
                    default_tag: default_tag != 0,
                    show_linked_refs: show_linked_refs != 0,
                    show_unlinked_refs: show_unlinked_refs != 0,
                    created_at,
                    updated_at,
                    created_by,
                    updated_by,
                    deleted_at,
                });
            }
        }

        let mut blocks = Vec::new();
        {
            let mut stmt = self.conn.prepare(
                "SELECT id, page_id, parent_id, order_key, content, collapsed,
                        created_at, updated_at, created_by, updated_by, deleted_at
                 FROM blocks
                 ORDER BY id ASC",
            )?;
            let rows = stmt.query_map([], |r| {
                Ok((
                    r.get::<_, Vec<u8>>(0)?,
                    r.get::<_, Vec<u8>>(1)?,
                    r.get::<_, Option<Vec<u8>>>(2)?,
                    r.get::<_, String>(3)?,
                    r.get::<_, String>(4)?,
                    r.get::<_, i64>(5)?,
                    r.get::<_, i64>(6)?,
                    r.get::<_, i64>(7)?,
                    r.get::<_, String>(8)?,
                    r.get::<_, String>(9)?,
                    r.get::<_, Option<i64>>(10)?,
                ))
            })?;
            for row in rows {
                let (
                    id_b,
                    page_b,
                    parent_b,
                    order_key,
                    content,
                    collapsed,
                    created_at,
                    updated_at,
                    created_by,
                    updated_by,
                    deleted_at,
                ) = row?;
                let id = Id::from_slice(&id_b)
                    .ok_or_else(|| Error::InvariantViolation("invalid block id".to_string()))?;
                let page_id = Id::from_slice(&page_b)
                    .ok_or_else(|| Error::InvariantViolation("invalid page id".to_string()))?;
                let parent_id = parent_b
                    .map(|b| {
                        Id::from_slice(&b).ok_or_else(|| {
                            Error::InvariantViolation("invalid parent id".to_string())
                        })
                    })
                    .transpose()?;
                blocks.push(SnapshotBlock {
                    id,
                    page_id,
                    parent_id,
                    order_key,
                    content,
                    collapsed: collapsed != 0,
                    created_at,
                    updated_at,
                    created_by,
                    updated_by,
                    deleted_at,
                });
            }
        }

        guard.finish()?;

        let snapshot = Snapshot {
            format: SNAPSHOT_FORMAT,
            graph_id: state.graph_id,
            pulled_seq: state.pulled_seq,
            head_hash: state.head_hash,
            pages,
            blocks,
        };
        serde_json::to_writer(writer, &snapshot)?;
        Ok(())
    }

    pub fn load_snapshot<R: Read>(&mut self, mut reader: R, device_id: Id) -> Result<SyncState> {
        let mut bytes = Vec::new();
        reader
            .read_to_end(&mut bytes)
            .map_err(serde_json::Error::io)?;
        let snapshot: Snapshot = match serde_json::from_slice(&bytes) {
            Ok(s) => s,
            Err(err) => {
                if let Ok(hdr) = serde_json::from_slice::<SnapshotFormatHeader>(&bytes)
                    && hdr.format > u64::from(SNAPSHOT_FORMAT)
                {
                    return Err(Error::SyncFormatTooNew(
                        u32::try_from(hdr.format).unwrap_or(u32::MAX),
                    ));
                }
                return Err(err.into());
            }
        };
        if snapshot.format > SNAPSHOT_FORMAT {
            return Err(Error::SyncFormatTooNew(snapshot.format));
        }
        if snapshot.format == 0 {
            return Err(Error::InvariantViolation(
                "snapshot format 0 is invalid".to_string(),
            ));
        }

        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        for table in ["pages", "blocks", "txns", "view_log", "sync_state"] {
            let count: i64 =
                tx.query_row(&format!("SELECT COUNT(*) FROM {table}"), [], |r| r.get(0))?;
            if count != 0 {
                return Err(Error::SyncStoreNotEmpty);
            }
        }

        {
            let mut stmt = tx.prepare(
                "INSERT INTO pages (
                    id, id_rev, title, title_lower, journal_day, document_mode,
                    created_at, updated_at, created_by, updated_by, deleted_at, version,
                    favorite, tracked, default_tag, show_linked_refs, show_unlinked_refs
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, 1, ?12, ?13, ?14, ?15, ?16)",
            )?;
            for page in &snapshot.pages {
                stmt.execute(params![
                    page.id.as_bytes().as_slice(),
                    page.id.reversed_hex(),
                    page.title,
                    page.title.to_lowercase(),
                    page.journal_day,
                    i64::from(page.document_mode),
                    page.created_at,
                    page.updated_at,
                    page.created_by,
                    page.updated_by,
                    page.deleted_at,
                    i64::from(page.favorite),
                    i64::from(page.tracked),
                    i64::from(page.default_tag),
                    i64::from(page.show_linked_refs),
                    i64::from(page.show_unlinked_refs),
                ])?;
            }
        }

        {
            let mut stmt = tx.prepare(
                "INSERT INTO blocks (
                    id, id_rev, page_id, parent_id, order_key, content, collapsed,
                    created_at, updated_at, created_by, updated_by, deleted_at, version
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, 1)",
            )?;
            for block in &snapshot.blocks {
                stmt.execute(params![
                    block.id.as_bytes().as_slice(),
                    block.id.reversed_hex(),
                    block.page_id.as_bytes().as_slice(),
                    block.parent_id.as_ref().map(|p| p.as_bytes().as_slice()),
                    block.order_key,
                    block.content,
                    i64::from(block.collapsed),
                    block.created_at,
                    block.updated_at,
                    block.created_by,
                    block.updated_by,
                    block.deleted_at,
                ])?;
            }
        }

        tx.execute(
            "INSERT INTO sync_state (
                graph_id, device_id, pulled_seq, head_hash, snapshot_seq,
                txn_floor, view_floor, rebase_epoch
             ) VALUES (?1, ?2, ?3, ?4, ?5, 0, 0, 0)",
            params![
                snapshot.graph_id.as_bytes().as_slice(),
                device_id.as_bytes().as_slice(),
                snapshot.pulled_seq,
                snapshot.head_hash.as_slice(),
                snapshot.pulled_seq,
            ],
        )?;

        derive::rebuild_all_in_tx(&tx)?;
        verify_invariants_conn(&tx)?;
        tx.commit()?;

        Ok(SyncState {
            graph_id: snapshot.graph_id,
            device_id,
            pulled_seq: snapshot.pulled_seq,
            head_hash: snapshot.head_hash,
            snapshot_seq: snapshot.pulled_seq,
            txn_floor: 0,
            view_floor: 0,
            rebase_epoch: 0,
        })
    }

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

    pub fn abandon_sync_setup(&mut self) -> Result<bool> {
        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let Some(state) = read_sync_state(&tx)? else {
            return Ok(false);
        };
        if state.pulled_seq != 0 || state.head_hash != [0u8; 32] {
            return Ok(false);
        }
        tx.execute("DELETE FROM sync_state", [])?;
        tx.commit()?;
        Ok(true)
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

    pub fn write_canonical_state<W: Write>(&self, writer: &mut W) -> Result<()> {
        write_bytes(writer, &[CANONICAL_STATE_VERSION])?;

        let mut pages = Vec::new();
        {
            let mut stmt = self.conn.prepare(
                "SELECT id, title, journal_day, document_mode, favorite, tracked, default_tag,
                        show_linked_refs, show_unlinked_refs, deleted_at
                 FROM pages
                 ORDER BY id ASC",
            )?;
            let rows = stmt.query_map([], |r| {
                Ok((
                    r.get::<_, Vec<u8>>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, Option<i32>>(2)?,
                    r.get::<_, i64>(3)?,
                    r.get::<_, i64>(4)?,
                    r.get::<_, i64>(5)?,
                    r.get::<_, i64>(6)?,
                    r.get::<_, i64>(7)?,
                    r.get::<_, i64>(8)?,
                    r.get::<_, Option<i64>>(9)?,
                ))
            })?;
            for row in rows {
                pages.push(row?);
            }
        }
        write_bytes(writer, &(pages.len() as u64).to_le_bytes())?;
        for (
            id_bytes,
            title,
            journal_day,
            doc_mode,
            favorite,
            tracked,
            default_tag,
            show_linked_refs,
            show_unlinked_refs,
            deleted_at,
        ) in pages
        {
            let id = Id::from_slice(&id_bytes)
                .ok_or_else(|| Error::InvariantViolation("invalid page id".to_string()))?;
            write_bytes(writer, id.as_bytes())?;
            write_len_prefixed_str(writer, &title)?;
            match journal_day {
                Some(day) => {
                    write_bytes(writer, &[1])?;
                    write_bytes(writer, &day.to_le_bytes())?;
                }
                None => write_bytes(writer, &[0])?,
            }
            write_bytes(
                writer,
                &[
                    u8::from(doc_mode != 0),
                    u8::from(favorite != 0),
                    u8::from(tracked != 0),
                    u8::from(default_tag != 0),
                    u8::from(show_linked_refs != 0),
                    u8::from(show_unlinked_refs != 0),
                    u8::from(deleted_at.is_some()),
                ],
            )?;
        }

        let mut blocks = Vec::new();
        {
            let mut stmt = self.conn.prepare(
                "SELECT id, page_id, parent_id, order_key, content, collapsed, deleted_at
                 FROM blocks
                 ORDER BY id ASC",
            )?;
            let rows = stmt.query_map([], |r| {
                Ok((
                    r.get::<_, Vec<u8>>(0)?,
                    r.get::<_, Vec<u8>>(1)?,
                    r.get::<_, Option<Vec<u8>>>(2)?,
                    r.get::<_, String>(3)?,
                    r.get::<_, String>(4)?,
                    r.get::<_, i64>(5)?,
                    r.get::<_, Option<i64>>(6)?,
                ))
            })?;
            for row in rows {
                blocks.push(row?);
            }
        }
        write_bytes(writer, &(blocks.len() as u64).to_le_bytes())?;
        for (id_bytes, page_bytes, parent_bytes, order_key, content, collapsed, deleted_at) in
            blocks
        {
            let id = Id::from_slice(&id_bytes)
                .ok_or_else(|| Error::InvariantViolation("invalid block id".to_string()))?;
            let page_id = Id::from_slice(&page_bytes)
                .ok_or_else(|| Error::InvariantViolation("invalid block page_id".to_string()))?;
            write_bytes(writer, id.as_bytes())?;
            write_bytes(writer, page_id.as_bytes())?;
            match parent_bytes {
                Some(pb) => {
                    let pid = Id::from_slice(&pb).ok_or_else(|| {
                        Error::InvariantViolation("invalid block parent_id".to_string())
                    })?;
                    write_bytes(writer, &[1])?;
                    write_bytes(writer, pid.as_bytes())?;
                }
                None => write_bytes(writer, &[0])?,
            }
            write_len_prefixed_str(writer, &order_key)?;
            write_len_prefixed_str(writer, &content)?;
            write_bytes(
                writer,
                &[u8::from(collapsed != 0), u8::from(deleted_at.is_some())],
            )?;
        }

        Ok(())
    }

    pub fn canonical_state_bytes(&self) -> Result<Vec<u8>> {
        let mut buf = Vec::new();
        self.write_canonical_state(&mut buf)?;
        Ok(buf)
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

        let mut tx = self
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

        if !has_pending_in_conn(&tx, &state)? {
            let mut batch_derived = BatchDerived::default();
            for ((seq, entry), own) in entries.iter().zip(is_own.iter()) {
                if *own {
                    mark_own_entry_seq(&tx, *seq, entry)?;
                    continue;
                }
                match entry {
                    SyncEntry::Txn(t) => {
                        apply_remote_txn_entry(&tx, *seq, t, None, &mut batch_derived)?
                    }
                    SyncEntry::View(v) => apply_remote_view_entry(&tx, *seq, v)?,
                }
            }
            derive::sync_derived_batch_in_tx(
                &tx,
                &batch_derived.touched,
                &batch_derived.renamed,
                &batch_derived.fresh_blocks,
            )?;
            verify_touched_invariants(&tx, &batch_derived.touched)?;
            tx.prepare_cached("UPDATE sync_state SET pulled_seq = ?1, head_hash = ?2")?
                .execute(params![last_seq, new_head_hash.as_slice()])?;
            tx.commit()?;
            return Ok(ApplyRemoteOutcome::Applied {
                pulled_seq: last_seq,
                rebased: false,
            });
        }

        let pending_txns = load_pending_txns(&tx, &state)?;
        let pending_views = load_pending_views(&tx, &state)?;
        let saved_versions = record_pre_rebase_versions(&tx, &pending_txns)?;

        let mut batch_derived = BatchDerived::default();
        for txn in pending_txns.iter().rev() {
            let meta = TxMeta {
                origin: txn.origin,
                actor: txn.actor.clone(),
                session: txn.session.clone(),
                summary: txn.summary.clone(),
                undo_group: txn.undo_group.clone(),
            };
            for op_rec in txn.ops.iter().rev() {
                match &op_rec.forward {
                    Op::CreatePage { id, .. } => {
                        physically_delete_page(&tx, *id)?;
                    }
                    Op::InsertBlock { id, .. } => {
                        physically_delete_block(&tx, *id)?;
                    }
                    _ => {
                        for inv in &op_rec.inverse {
                            let applied = apply_single_op_with_mode(
                                &tx,
                                &inv.without_expected_version(),
                                &meta,
                                txn.ts,
                                ApplyMode::Remote,
                            )?;
                            if let Op::RenamePage { id, .. } = inv {
                                batch_derived.renamed.insert(*id);
                            }
                            batch_derived
                                .touched
                                .extend(applied.touched.iter().copied());
                        }
                    }
                }
            }
        }

        for txn in &pending_txns {
            let id_bytes = txn.id.as_bytes().as_slice();
            tx.prepare_cached("DELETE FROM ops WHERE txn_id = ?1")?
                .execute(params![id_bytes])?;
            tx.prepare_cached("DELETE FROM txn_blocks WHERE txn_id = ?1")?
                .execute(params![id_bytes])?;
            tx.prepare_cached("DELETE FROM txns WHERE id = ?1")?
                .execute(params![id_bytes])?;
        }
        for view in &pending_views {
            tx.prepare_cached("DELETE FROM view_log WHERE id = ?1")?
                .execute(params![view.id.as_bytes().as_slice()])?;
        }

        let batch_ids: HashSet<Id> = entries.iter().map(|(_, e)| e.id()).collect();
        let mut effects = RemoteEffects::default();

        for (seq, entry) in entries {
            match entry {
                SyncEntry::Txn(t) => {
                    apply_remote_txn_entry(&tx, *seq, t, Some(&mut effects), &mut batch_derived)?
                }
                SyncEntry::View(v) => apply_remote_view_entry(&tx, *seq, v)?,
            }
        }

        let mut rebase_state = RebaseState::default();
        for txn in pending_txns {
            if batch_ids.contains(&txn.id) {
                continue;
            }
            let meta = TxMeta {
                origin: txn.origin,
                actor: txn.actor.clone(),
                session: txn.session.clone(),
                summary: txn.summary.clone(),
                undo_group: txn.undo_group.clone(),
            };
            let mut ctx = RebaseTxnCtx {
                meta: &meta,
                txn_ts: txn.ts,
                effects: &effects,
                rebase_state: &mut rebase_state,
                applied: Vec::new(),
                conflicts: Vec::new(),
            };
            for op_rec in &txn.ops {
                reapply_pending_op(&mut tx, &op_rec.forward, &mut ctx)?;
            }
            let applied_ops = ctx.applied;
            let conflicts = ctx.conflicts;

            for conflict in conflicts {
                tx.prepare_cached(
                    "INSERT INTO sync_conflicts (ts, txn_id, kind, entity_id, copy_id)
                     VALUES (?1, ?2, ?3, ?4, ?5)",
                )?
                .execute(params![
                    txn.ts,
                    txn.id.as_bytes().as_slice(),
                    conflict.kind,
                    conflict.entity_id.as_bytes().as_slice(),
                    conflict.copy_id.as_ref().map(|id| id.as_bytes().as_slice()),
                ])?;
            }

            if applied_ops.is_empty() {
                continue;
            }

            let mut txn_touched = BTreeSet::new();
            for item in &applied_ops {
                match &item.forward {
                    Op::RenamePage { id, .. } | Op::CreatePage { id, .. } => {
                        batch_derived.renamed.insert(*id);
                    }
                    Op::InsertBlock { id, .. } => {
                        batch_derived.fresh_blocks.insert(*id);
                    }
                    _ => {}
                }
                txn_touched.extend(item.touched.iter().copied());
            }
            batch_derived.touched.extend(txn_touched.iter().copied());

            let id_rev = txn.id.reversed_hex();
            tx.prepare_cached(
                "INSERT INTO txns (
                    id, id_rev, ts, origin, actor, session, summary, undoes, undo_group, device_id, server_seq
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, NULL)",
            )?
            .execute(params![
                txn.id.as_bytes().as_slice(),
                id_rev,
                txn.ts,
                txn.origin.as_str(),
                txn.actor,
                txn.session,
                txn.summary,
                txn.undoes.as_ref().map(|id| id.as_bytes().as_slice()),
                txn.undo_group,
                txn.device_id.as_ref().map(|id| id.as_bytes().as_slice()),
            ])?;
            {
                let mut op_stmt = tx.prepare_cached(
                    "INSERT INTO ops (txn_id, seq, forward, inverse) VALUES (?1, ?2, ?3, ?4)",
                )?;
                for (seq, item) in applied_ops.iter().enumerate() {
                    op_stmt.execute(params![
                        txn.id.as_bytes().as_slice(),
                        seq as i64,
                        serde_json::to_string(&item.forward)?,
                        serde_json::to_string(&item.inverse)?,
                    ])?;
                }
            }
            {
                let mut tb_stmt =
                    tx.prepare_cached("INSERT INTO txn_blocks (txn_id, block_id) VALUES (?1, ?2)")?;
                for entity_id in &txn_touched {
                    tb_stmt.execute(params![
                        txn.id.as_bytes().as_slice(),
                        entity_id.as_bytes().as_slice(),
                    ])?;
                }
            }
        }

        for view in pending_views {
            if batch_ids.contains(&view.id) {
                continue;
            }
            let remapped = remap_op(&view.op, &rebase_state.page_remap);
            let target_exists = match &remapped {
                Op::SetCollapsed { id, .. } => fetch_block(&tx, *id)?.is_some(),
                Op::SetPageFavorite { id, .. }
                | Op::SetPageShowLinkedRefs { id, .. }
                | Op::SetPageShowUnlinkedRefs { id, .. } => fetch_page(&tx, *id)?.is_some(),
                _ => false,
            };
            if !target_exists {
                continue;
            }
            let meta = TxMeta::new(Origin::User, &view.actor, "");
            apply_single_op_with_mode(&tx, &remapped, &meta, view.ts, ApplyMode::Remote)?;
            tx.prepare_cached(
                "INSERT INTO view_log (ts, actor, op, id, device_id, server_seq)
                 VALUES (?1, ?2, ?3, ?4, ?5, NULL)",
            )?
            .execute(params![
                view.ts,
                view.actor,
                serde_json::to_string(&remapped)?,
                view.id.as_bytes().as_slice(),
                view.device_id.as_ref().map(|id| id.as_bytes().as_slice()),
            ])?;
        }

        for (id, saved) in saved_versions {
            match saved {
                SavedEntityVersion::Block { version, content } => {
                    if let Some(block) = fetch_block(&tx, id)?
                        && block.content == content
                    {
                        tx.prepare_cached("UPDATE blocks SET version = ?1 WHERE id = ?2")?
                            .execute(params![version, id.as_bytes().as_slice()])?;
                    }
                }
                SavedEntityVersion::Page { version, title } => {
                    if let Some(page) = fetch_page(&tx, id)?
                        && page.title == title
                    {
                        tx.prepare_cached("UPDATE pages SET version = ?1 WHERE id = ?2")?
                            .execute(params![version, id.as_bytes().as_slice()])?;
                    }
                }
            }
        }

        derive::sync_derived_batch_in_tx(
            &tx,
            &batch_derived.touched,
            &batch_derived.renamed,
            &batch_derived.fresh_blocks,
        )?;
        tx.prepare_cached(
            "UPDATE sync_state
             SET pulled_seq = ?1, head_hash = ?2, rebase_epoch = rebase_epoch + 1",
        )?
        .execute(params![last_seq, new_head_hash.as_slice()])?;
        verify_touched_invariants(&tx, &batch_derived.touched)?;
        tx.commit()?;

        Ok(ApplyRemoteOutcome::Applied {
            pulled_seq: last_seq,
            rebased: true,
        })
    }
}
