use std::collections::HashSet;
use std::fs::File;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use rusqlite::{
    Connection, DatabaseName, OptionalExtension, Transaction, TransactionBehavior, params,
};
use thiserror::Error;

use crate::protocol::WireCheckpoint;

#[derive(Debug, Error)]
pub enum DbError {
    #[error("sqlite error: {0}")]
    Sqlite(#[from] rusqlite::Error),
    #[error("snapshot file error: {0}")]
    Io(#[from] std::io::Error),
    #[error("database schema version {found} is newer than this server supports ({supported})")]
    SchemaTooNew { found: i64, supported: i64 },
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
    OutsideLog { head: i64 },
}

pub struct OpenSnapshot {
    pub seq: i64,
    pub len: u64,
    pub file: File,
}

pub struct StagedSnapshot {
    name: String,
    path: PathBuf,
    committed: bool,
}

impl StagedSnapshot {
    fn new(snapshot_dir: &Path) -> Self {
        let name = snapshot_file_name();
        let path = snapshot_dir.join(&name);
        Self {
            name,
            path,
            committed: false,
        }
    }

    pub fn path(&self) -> &Path {
        &self.path
    }
}

impl Drop for StagedSnapshot {
    fn drop(&mut self) {
        if self.committed {
            return;
        }
        if let Err(err) = remove_if_present(&self.path) {
            tracing::warn!(path = %self.path.display(), "remove uncommitted snapshot: {err}");
        }
    }
}

const SNAPSHOT_EXTENSION: &str = "snap";
const SCHEMA_VERSION: i64 = 1;

const SCHEMA: &str = "
CREATE TABLE IF NOT EXISTS entries (
    graph TEXT NOT NULL,
    seq INTEGER NOT NULL,
    id TEXT NOT NULL,
    body BLOB NOT NULL,
    PRIMARY KEY (graph, seq),
    UNIQUE (graph, id)
);

CREATE TABLE IF NOT EXISTS snapshot_files (
    graph TEXT PRIMARY KEY,
    seq INTEGER NOT NULL,
    file TEXT NOT NULL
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
    snapshot_dir: Arc<PathBuf>,
}

impl ServerDb {
    pub fn open(path: impl AsRef<Path>, snapshot_dir: impl AsRef<Path>) -> Result<Self, DbError> {
        Self::with_connection(Connection::open(path)?, snapshot_dir.as_ref())
    }

    pub fn open_in_memory(snapshot_dir: impl AsRef<Path>) -> Result<Self, DbError> {
        Self::with_connection(Connection::open_in_memory()?, snapshot_dir.as_ref())
    }

    fn with_connection(mut conn: Connection, snapshot_dir: &Path) -> Result<Self, DbError> {
        configure(&conn)?;
        std::fs::create_dir_all(snapshot_dir)?;
        migrate(&mut conn, snapshot_dir)?;
        remove_unreferenced_snapshot_files(&conn, snapshot_dir)?;
        Ok(Self {
            conn: Arc::new(Mutex::new(conn)),
            snapshot_dir: Arc::new(snapshot_dir.to_path_buf()),
        })
    }

    pub fn ping(&self) -> Result<(), DbError> {
        let conn = self.conn.lock().map_err(|_| DbError::LockPoisoned)?;
        conn.query_row("SELECT 1", [], |_| Ok(()))?;
        Ok(())
    }

    pub fn append_entries(
        &self,
        graph: &str,
        after: i64,
        entries: &[(String, Vec<u8>)],
    ) -> Result<AppendResult, DbError> {
        let mut conn = self.conn.lock().map_err(|_| DbError::LockPoisoned)?;
        let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let head = head_of(&tx, graph)?;
        if head != after {
            return Ok(AppendResult::HeadMoved { head });
        }

        let mut seen = HashSet::with_capacity(entries.len());
        for (id, _) in entries {
            if !seen.insert(id.as_str()) {
                return Ok(AppendResult::DuplicateEntry { id: id.clone() });
            }
            let exists: Option<i64> = tx
                .prepare_cached("SELECT 1 FROM entries WHERE graph = ?1 AND id = ?2 LIMIT 1")?
                .query_row(params![graph, id], |r| r.get(0))
                .optional()?;
            if exists.is_some() {
                return Ok(AppendResult::DuplicateEntry { id: id.clone() });
            }
        }

        let mut next_seq = head;
        {
            let mut stmt = tx.prepare_cached(
                "INSERT INTO entries (graph, seq, id, body) VALUES (?1, ?2, ?3, ?4)",
            )?;
            for (id, body) in entries {
                next_seq += 1;
                stmt.execute(params![graph, next_seq, id, body.as_slice()])?;
            }
        }

        tx.commit()?;
        Ok(AppendResult::Appended { head: next_seq })
    }

    pub fn get_entries(
        &self,
        graph: &str,
        after: i64,
        limit: usize,
        max_page_bytes: usize,
    ) -> Result<PullPage, DbError> {
        let mut conn = self.conn.lock().map_err(|_| DbError::LockPoisoned)?;
        let tx = conn.transaction()?;
        let head = head_of(&tx, graph)?;
        let snapshot_seq = snapshot_seq_of(&tx, graph)?.unwrap_or(0);

        let mut entries = Vec::new();
        {
            let mut stmt = tx.prepare_cached(
                "SELECT seq, id, body
                 FROM entries
                 WHERE graph = ?1 AND seq > ?2
                 ORDER BY seq ASC
                 LIMIT ?3",
            )?;
            let sql_limit = i64::try_from(limit).unwrap_or(i64::MAX);
            let mut rows = stmt.query(params![graph, after, sql_limit])?;
            let mut page_bytes = 0usize;
            while let Some(row) = rows.next()? {
                let body: Vec<u8> = row.get(2)?;
                let with_body = page_bytes.saturating_add(body.len());
                if !entries.is_empty() && with_body > max_page_bytes {
                    break;
                }
                page_bytes = with_body;
                entries.push(StoredEntry {
                    seq: row.get(0)?,
                    id: row.get(1)?,
                    body,
                });
            }
        }
        tx.commit()?;

        Ok(PullPage {
            entries,
            head,
            snapshot_seq,
        })
    }

    pub fn snapshot_refusal(
        &self,
        graph: &str,
        seq: i64,
    ) -> Result<Option<PutSnapshotResult>, DbError> {
        let mut conn = self.conn.lock().map_err(|_| DbError::LockPoisoned)?;
        let tx = conn.transaction()?;
        let refusal = snapshot_refusal_in(&tx, graph, seq)?;
        tx.commit()?;
        Ok(refusal)
    }

    pub fn stage_snapshot(&self) -> StagedSnapshot {
        StagedSnapshot::new(&self.snapshot_dir)
    }

    pub fn commit_snapshot(
        &self,
        graph: &str,
        seq: i64,
        mut staged: StagedSnapshot,
    ) -> Result<PutSnapshotResult, DbError> {
        sync_dir(&self.snapshot_dir)?;
        let mut conn = self.conn.lock().map_err(|_| DbError::LockPoisoned)?;
        let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
        if let Some(refusal) = snapshot_refusal_in(&tx, graph, seq)? {
            return Ok(refusal);
        }
        let replaced = current_snapshot(&tx, graph)?.map(|(_, file)| file);
        tx.execute(
            "INSERT INTO snapshot_files (graph, seq, file) VALUES (?1, ?2, ?3)
             ON CONFLICT(graph) DO UPDATE SET seq = excluded.seq, file = excluded.file",
            params![graph, seq, staged.name],
        )?;
        tx.commit()?;
        staged.committed = true;
        if let Some(replaced) = replaced {
            let path = self.snapshot_dir.join(replaced);
            if let Err(err) = remove_if_present(&path) {
                tracing::warn!(
                    path = %path.display(),
                    "remove replaced snapshot, left for the next startup sweep: {err}"
                );
            }
        }
        Ok(PutSnapshotResult::Stored { snapshot_seq: seq })
    }

    pub fn open_snapshot(&self, graph: &str) -> Result<Option<OpenSnapshot>, DbError> {
        let conn = self.conn.lock().map_err(|_| DbError::LockPoisoned)?;
        let Some((seq, name)) = current_snapshot(&conn, graph)? else {
            return Ok(None);
        };
        let file = File::open(self.snapshot_dir.join(name))?;
        let len = file.metadata()?.len();
        Ok(Some(OpenSnapshot { seq, len, file }))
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

fn snapshot_file_name() -> String {
    format!("{}.{SNAPSHOT_EXTENSION}", uuid::Uuid::now_v7().simple())
}

fn migrate(conn: &mut Connection, snapshot_dir: &Path) -> Result<(), DbError> {
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let version: i64 = tx.pragma_query_value(None, "user_version", |r| r.get(0))?;
    if version > SCHEMA_VERSION {
        return Err(DbError::SchemaTooNew {
            found: version,
            supported: SCHEMA_VERSION,
        });
    }
    if version == SCHEMA_VERSION {
        return Ok(());
    }
    tx.execute_batch(SCHEMA)?;
    let moved_blobs = move_snapshot_blobs_to_files(&tx, snapshot_dir)?;
    tx.pragma_update(None, "user_version", SCHEMA_VERSION)?;
    tx.commit()?;
    if moved_blobs {
        conn.execute_batch("VACUUM")?;
    }
    Ok(())
}

fn move_snapshot_blobs_to_files(
    tx: &Transaction<'_>,
    snapshot_dir: &Path,
) -> Result<bool, DbError> {
    let has_blob_table: bool = tx.query_row(
        "SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'snapshots')",
        [],
        |r| r.get(0),
    )?;
    if !has_blob_table {
        return Ok(false);
    }
    let rows: Vec<(i64, String, i64)> = tx
        .prepare("SELECT rowid, graph, seq FROM snapshots")?
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
        .collect::<Result<_, _>>()?;
    for (rowid, graph, seq) in rows {
        let name = snapshot_file_name();
        let mut file = File::create(snapshot_dir.join(&name))?;
        let mut blob = tx.blob_open(DatabaseName::Main, "snapshots", "body", rowid, true)?;
        std::io::copy(&mut blob, &mut file)?;
        file.sync_all()?;
        tx.execute(
            "INSERT INTO snapshot_files (graph, seq, file) VALUES (?1, ?2, ?3)",
            params![graph, seq, name],
        )?;
    }
    sync_dir(snapshot_dir)?;
    tx.execute_batch("DROP TABLE snapshots")?;
    Ok(true)
}

fn current_snapshot(conn: &Connection, graph: &str) -> Result<Option<(i64, String)>, DbError> {
    Ok(conn
        .query_row(
            "SELECT seq, file FROM snapshot_files WHERE graph = ?1",
            params![graph],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?)
}

fn snapshot_refusal_in(
    conn: &Connection,
    graph: &str,
    seq: i64,
) -> Result<Option<PutSnapshotResult>, DbError> {
    let head = head_of(conn, graph)?;
    if !(0..=head).contains(&seq) {
        return Ok(Some(PutSnapshotResult::OutsideLog { head }));
    }
    Ok(snapshot_seq_of(conn, graph)?
        .filter(|stored| *stored >= seq)
        .map(|snapshot_seq| PutSnapshotResult::AlreadyNewer { snapshot_seq }))
}

fn remove_unreferenced_snapshot_files(
    conn: &Connection,
    snapshot_dir: &Path,
) -> Result<(), DbError> {
    let referenced = conn
        .prepare("SELECT file FROM snapshot_files")?
        .query_map([], |r| r.get::<_, String>(0))?
        .collect::<Result<HashSet<_>, _>>()?;
    for dir_entry in std::fs::read_dir(snapshot_dir)? {
        let path = dir_entry?.path();
        let is_snapshot = path
            .extension()
            .is_some_and(|ext| ext == SNAPSHOT_EXTENSION);
        let is_referenced = path
            .file_name()
            .and_then(|n| n.to_str())
            .is_some_and(|name| referenced.contains(name));
        if is_snapshot && !is_referenced {
            tracing::info!(path = %path.display(), "removing unreferenced snapshot file");
            remove_if_present(&path)?;
        }
    }
    Ok(())
}

fn head_of(conn: &Connection, graph: &str) -> Result<i64, DbError> {
    Ok(conn.query_row(
        "SELECT COALESCE(MAX(seq), 0) FROM entries WHERE graph = ?1",
        params![graph],
        |r| r.get(0),
    )?)
}

fn snapshot_seq_of(conn: &Connection, graph: &str) -> Result<Option<i64>, DbError> {
    Ok(conn
        .query_row(
            "SELECT seq FROM snapshot_files WHERE graph = ?1",
            params![graph],
            |r| r.get(0),
        )
        .optional()?)
}

fn remove_if_present(path: &Path) -> Result<(), DbError> {
    match std::fs::remove_file(path) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e.into()),
        _ => Ok(()),
    }
}

fn sync_dir(dir: &Path) -> Result<(), DbError> {
    File::open(dir)?.sync_all()?;
    Ok(())
}

fn configure(conn: &Connection) -> Result<(), DbError> {
    conn.execute_batch(
        "PRAGMA journal_mode = WAL;
         PRAGMA synchronous = FULL;
         PRAGMA busy_timeout = 5000;
         PRAGMA journal_size_limit = 33554432;",
    )?;
    Ok(())
}
