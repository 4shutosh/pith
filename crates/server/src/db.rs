use std::collections::HashSet;
use std::path::Path;
use std::sync::{Arc, Mutex};

use rusqlite::{Connection, OptionalExtension, TransactionBehavior, params};
use thiserror::Error;

use crate::protocol::WireCheckpoint;

#[derive(Debug, Error)]
pub enum DbError {
    #[error("sqlite error: {0}")]
    Sqlite(#[from] rusqlite::Error),
    #[error("lock poisoned")]
    LockPoisoned,
}

pub enum AppendResult {
    Appended { head: i64 },
    HeadMoved { head: i64 },
    DuplicateEntry { id: String },
}

pub struct StoredEntry {
    pub seq: i64,
    pub id: String,
    pub body: Vec<u8>,
}

pub struct PullPage {
    pub entries: Vec<StoredEntry>,
    pub head: i64,
    pub snapshot_seq: i64,
}

pub enum PutSnapshotResult {
    Stored { snapshot_seq: i64 },
    AlreadyNewer { snapshot_seq: i64 },
}

pub struct StoredSnapshot {
    pub seq: i64,
    pub body: Vec<u8>,
}

const SCHEMA: &str = "
CREATE TABLE IF NOT EXISTS entries (
    graph TEXT NOT NULL,
    seq INTEGER NOT NULL,
    id TEXT NOT NULL,
    body BLOB NOT NULL,
    PRIMARY KEY (graph, seq),
    UNIQUE (graph, id)
);

CREATE TABLE IF NOT EXISTS snapshots (
    graph TEXT PRIMARY KEY,
    seq INTEGER NOT NULL,
    body BLOB NOT NULL
);

CREATE TABLE IF NOT EXISTS checkpoints (
    graph TEXT NOT NULL,
    seq INTEGER NOT NULL,
    device TEXT NOT NULL,
    mac TEXT NOT NULL,
    PRIMARY KEY (graph, seq, device)
);
";

#[derive(Clone)]
pub struct ServerDb {
    conn: Arc<Mutex<Connection>>,
}

impl ServerDb {
    pub fn open(path: impl AsRef<Path>) -> Result<Self, DbError> {
        let conn = Connection::open(path)?;
        configure(&conn)?;
        Ok(Self {
            conn: Arc::new(Mutex::new(conn)),
        })
    }

    pub fn open_in_memory() -> Result<Self, DbError> {
        let conn = Connection::open_in_memory()?;
        configure(&conn)?;
        Ok(Self {
            conn: Arc::new(Mutex::new(conn)),
        })
    }

    pub fn append_entries(
        &self,
        graph: &str,
        after: i64,
        entries: &[(String, Vec<u8>)],
    ) -> Result<AppendResult, DbError> {
        let mut conn = self.conn.lock().map_err(|_| DbError::LockPoisoned)?;
        let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let head: i64 = tx.query_row(
            "SELECT COALESCE(MAX(seq), 0) FROM entries WHERE graph = ?1",
            params![graph],
            |r| r.get(0),
        )?;
        if head != after {
            return Ok(AppendResult::HeadMoved { head });
        }

        let mut seen = HashSet::with_capacity(entries.len());
        for (id, _) in entries {
            if !seen.insert(id.as_str()) {
                return Ok(AppendResult::DuplicateEntry { id: id.clone() });
            }
            let exists: Option<i64> = tx
                .query_row(
                    "SELECT 1 FROM entries WHERE graph = ?1 AND id = ?2 LIMIT 1",
                    params![graph, id],
                    |r| r.get(0),
                )
                .optional()?;
            if exists.is_some() {
                return Ok(AppendResult::DuplicateEntry { id: id.clone() });
            }
        }

        let mut next_seq = head;
        {
            let mut stmt =
                tx.prepare("INSERT INTO entries (graph, seq, id, body) VALUES (?1, ?2, ?3, ?4)")?;
            for (id, body) in entries {
                next_seq += 1;
                stmt.execute(params![graph, next_seq, id, body.as_slice()])?;
            }
        }

        tx.commit()?;
        Ok(AppendResult::Appended { head: next_seq })
    }

    pub fn get_entries(&self, graph: &str, after: i64, limit: usize) -> Result<PullPage, DbError> {
        let conn = self.conn.lock().map_err(|_| DbError::LockPoisoned)?;
        let head: i64 = conn.query_row(
            "SELECT COALESCE(MAX(seq), 0) FROM entries WHERE graph = ?1",
            params![graph],
            |r| r.get(0),
        )?;
        let snapshot_seq: i64 = conn
            .query_row(
                "SELECT seq FROM snapshots WHERE graph = ?1",
                params![graph],
                |r| r.get(0),
            )
            .optional()?
            .unwrap_or(0);

        let mut stmt = conn.prepare(
            "SELECT seq, id, body
             FROM entries
             WHERE graph = ?1 AND seq > ?2
             ORDER BY seq ASC
             LIMIT ?3",
        )?;
        let rows = stmt.query_map(params![graph, after, limit as i64], |r| {
            Ok(StoredEntry {
                seq: r.get(0)?,
                id: r.get(1)?,
                body: r.get(2)?,
            })
        })?;
        let mut entries = Vec::new();
        for row in rows {
            entries.push(row?);
        }

        Ok(PullPage {
            entries,
            head,
            snapshot_seq,
        })
    }

    pub fn put_snapshot(
        &self,
        graph: &str,
        seq: i64,
        body: &[u8],
    ) -> Result<PutSnapshotResult, DbError> {
        let mut conn = self.conn.lock().map_err(|_| DbError::LockPoisoned)?;
        let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let existing: Option<i64> = tx
            .query_row(
                "SELECT seq FROM snapshots WHERE graph = ?1",
                params![graph],
                |r| r.get(0),
            )
            .optional()?;
        if let Some(existing_seq) = existing
            && existing_seq >= seq
        {
            return Ok(PutSnapshotResult::AlreadyNewer {
                snapshot_seq: existing_seq,
            });
        }
        tx.execute(
            "INSERT INTO snapshots (graph, seq, body) VALUES (?1, ?2, ?3)
             ON CONFLICT(graph) DO UPDATE SET seq = excluded.seq, body = excluded.body",
            params![graph, seq, body],
        )?;
        tx.commit()?;
        Ok(PutSnapshotResult::Stored { snapshot_seq: seq })
    }

    pub fn get_snapshot(&self, graph: &str) -> Result<Option<StoredSnapshot>, DbError> {
        let conn = self.conn.lock().map_err(|_| DbError::LockPoisoned)?;
        conn.query_row(
            "SELECT seq, body FROM snapshots WHERE graph = ?1",
            params![graph],
            |r| {
                Ok(StoredSnapshot {
                    seq: r.get(0)?,
                    body: r.get(1)?,
                })
            },
        )
        .optional()
        .map_err(DbError::from)
    }

    pub fn put_checkpoint(
        &self,
        graph: &str,
        seq: i64,
        device: &str,
        mac: &str,
    ) -> Result<(), DbError> {
        let conn = self.conn.lock().map_err(|_| DbError::LockPoisoned)?;
        conn.execute(
            "INSERT INTO checkpoints (graph, seq, device, mac) VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT(graph, seq, device) DO UPDATE SET mac = excluded.mac",
            params![graph, seq, device, mac],
        )?;
        Ok(())
    }

    pub fn get_checkpoints(&self, graph: &str, seq: i64) -> Result<Vec<WireCheckpoint>, DbError> {
        let conn = self.conn.lock().map_err(|_| DbError::LockPoisoned)?;
        let mut stmt = conn.prepare(
            "SELECT seq, device, mac
             FROM checkpoints
             WHERE graph = ?1 AND seq = ?2
             ORDER BY device ASC",
        )?;
        let rows = stmt.query_map(params![graph, seq], |r| {
            Ok(WireCheckpoint {
                seq: r.get(0)?,
                device: r.get(1)?,
                mac: r.get(2)?,
            })
        })?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }
}

fn configure(conn: &Connection) -> Result<(), DbError> {
    conn.execute_batch(
        "PRAGMA journal_mode = WAL;
         PRAGMA busy_timeout = 5000;",
    )?;
    conn.execute_batch(SCHEMA)?;
    Ok(())
}
