use rusqlite::{Connection, OptionalExtension, TransactionBehavior, params};

use crate::error::{Error, Result};
use crate::id::Id;
use crate::store::Store;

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
}
