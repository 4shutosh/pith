use rusqlite::{Connection, TransactionBehavior};

use crate::error::Result;

const CURRENT_SCHEMA_VERSION: i64 = 9;

const MIGRATION_V1: &str = "
CREATE TABLE pages (
    seq INTEGER PRIMARY KEY,
    id BLOB NOT NULL UNIQUE,
    id_rev TEXT NOT NULL,
    title TEXT NOT NULL,
    title_lower TEXT NOT NULL,
    journal_day INTEGER,
    document_mode INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    created_by TEXT NOT NULL,
    updated_by TEXT NOT NULL,
    deleted_at INTEGER,
    version INTEGER NOT NULL DEFAULT 1
);

CREATE INDEX idx_pages_id_rev ON pages(id_rev);

CREATE UNIQUE INDEX idx_pages_title_lower_live
    ON pages(title_lower) WHERE deleted_at IS NULL;

CREATE UNIQUE INDEX idx_pages_journal_day_live
    ON pages(journal_day) WHERE deleted_at IS NULL;

CREATE TABLE blocks (
    seq INTEGER PRIMARY KEY,
    id BLOB NOT NULL UNIQUE,
    id_rev TEXT NOT NULL,
    page_id BLOB NOT NULL,
    parent_id BLOB,
    order_key TEXT NOT NULL,
    content TEXT NOT NULL,
    collapsed INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    created_by TEXT NOT NULL,
    updated_by TEXT NOT NULL,
    deleted_at INTEGER,
    version INTEGER NOT NULL DEFAULT 1
);

CREATE INDEX idx_blocks_id_rev ON blocks(id_rev);

CREATE INDEX idx_blocks_parent_order
    ON blocks(parent_id, order_key, id);

CREATE INDEX idx_blocks_page
    ON blocks(page_id);

CREATE TABLE refs (
    src_block BLOB NOT NULL,
    kind TEXT NOT NULL,
    target BLOB NOT NULL
);

CREATE INDEX idx_refs_target ON refs(target);
CREATE INDEX idx_refs_src ON refs(src_block);

CREATE TABLE props (
    block_id BLOB NOT NULL,
    key TEXT NOT NULL,
    value TEXT NOT NULL,
    value_ref BLOB
);

CREATE INDEX idx_props_key_value ON props(key, value);
CREATE INDEX idx_props_block ON props(block_id);

CREATE TABLE tasks (
    block_id BLOB PRIMARY KEY,
    state TEXT NOT NULL
);

CREATE VIRTUAL TABLE blocks_fts USING fts5(
    text,
    tokenize='trigram'
);

CREATE VIRTUAL TABLE pages_fts USING fts5(
    title,
    tokenize='trigram'
);

CREATE TABLE txns (
    seq INTEGER PRIMARY KEY,
    id BLOB NOT NULL UNIQUE,
    id_rev TEXT NOT NULL,
    ts INTEGER NOT NULL,
    origin TEXT NOT NULL,
    actor TEXT NOT NULL,
    session TEXT,
    summary TEXT NOT NULL,
    undoes BLOB
);

CREATE INDEX idx_txns_id_rev ON txns(id_rev);
CREATE INDEX idx_txns_undoes ON txns(undoes);

CREATE TABLE ops (
    txn_id BLOB NOT NULL,
    seq INTEGER NOT NULL,
    forward TEXT NOT NULL,
    inverse TEXT NOT NULL,
    PRIMARY KEY (txn_id, seq)
);

CREATE TABLE txn_blocks (
    txn_id BLOB NOT NULL,
    block_id BLOB NOT NULL,
    PRIMARY KEY (txn_id, block_id)
);

CREATE INDEX idx_txn_blocks_entity ON txn_blocks(block_id, txn_id);
";

const MIGRATION_V2: &str = "
ALTER TABLE txns ADD COLUMN undo_group TEXT;
CREATE INDEX idx_txns_actor_undo_group ON txns(actor, undo_group);
";

const MIGRATION_V3: &str = "
ALTER TABLE pages ADD COLUMN favorite INTEGER NOT NULL DEFAULT 0;
";

const MIGRATION_V4: &str = "
CREATE TABLE view_log (
    seq INTEGER PRIMARY KEY,
    ts INTEGER NOT NULL,
    actor TEXT NOT NULL,
    op TEXT NOT NULL
);
";

const MIGRATION_V5: &str = "
CREATE INDEX idx_blocks_page_live ON blocks(page_id, deleted_at);
DROP INDEX idx_blocks_page;
CREATE INDEX idx_refs_target_src ON refs(target, src_block);
DROP INDEX idx_refs_target;
";

const MIGRATION_V6: &str = "
ALTER TABLE pages ADD COLUMN tracked INTEGER NOT NULL DEFAULT 0;
ALTER TABLE pages ADD COLUMN default_tag INTEGER NOT NULL DEFAULT 0;
CREATE UNIQUE INDEX idx_pages_one_default_tag ON pages(default_tag) WHERE default_tag = 1;
";

const MIGRATION_V7: &str = "
UPDATE pages SET default_tag = 0 WHERE deleted_at IS NOT NULL OR tracked = 0;
UPDATE pages SET tracked = 0 WHERE journal_day IS NOT NULL;
DROP INDEX idx_pages_one_default_tag;
CREATE UNIQUE INDEX idx_pages_one_default_tag ON pages(default_tag)
    WHERE default_tag = 1 AND deleted_at IS NULL;
";

const MIGRATION_V8: &str = "
ALTER TABLE txns ADD COLUMN device_id BLOB;
ALTER TABLE txns ADD COLUMN server_seq INTEGER;
CREATE UNIQUE INDEX idx_txns_server_seq ON txns(server_seq) WHERE server_seq IS NOT NULL;

ALTER TABLE view_log ADD COLUMN id BLOB;
ALTER TABLE view_log ADD COLUMN device_id BLOB;
ALTER TABLE view_log ADD COLUMN server_seq INTEGER;
CREATE UNIQUE INDEX idx_view_log_id ON view_log(id) WHERE id IS NOT NULL;
CREATE UNIQUE INDEX idx_view_log_server_seq ON view_log(server_seq) WHERE server_seq IS NOT NULL;

CREATE TABLE sync_state (
    graph_id BLOB NOT NULL,
    device_id BLOB NOT NULL,
    pulled_seq INTEGER NOT NULL,
    head_hash BLOB NOT NULL,
    snapshot_seq INTEGER NOT NULL,
    txn_floor INTEGER NOT NULL,
    view_floor INTEGER NOT NULL,
    rebase_epoch INTEGER NOT NULL
);

CREATE TABLE sync_conflicts (
    seq INTEGER PRIMARY KEY,
    ts INTEGER NOT NULL,
    txn_id BLOB NOT NULL,
    kind TEXT NOT NULL,
    entity_id BLOB NOT NULL,
    copy_id BLOB
);
";

const MIGRATION_V9: &str = "
ALTER TABLE pages ADD COLUMN show_linked_refs INTEGER NOT NULL DEFAULT 1;
ALTER TABLE pages ADD COLUMN show_unlinked_refs INTEGER NOT NULL DEFAULT 1;
";

pub fn configure_and_migrate(conn: &mut Connection) -> Result<()> {
    conn.execute_batch(
        "PRAGMA journal_mode = WAL;
         PRAGMA foreign_keys = ON;",
    )?;
    conn.busy_handler(Some(|attempts| {
        if attempts >= 5_000 {
            return false;
        }
        std::thread::sleep(std::time::Duration::from_millis(1));
        true
    }))?;

    let version: i64 = conn.query_row("PRAGMA user_version", [], |row| row.get(0))?;
    if version < CURRENT_SCHEMA_VERSION {
        let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
        if version < 1 {
            tx.execute_batch(MIGRATION_V1)?;
            tx.pragma_update(None, "user_version", 1)?;
        }
        if version < 2 {
            tx.execute_batch(MIGRATION_V2)?;
            tx.pragma_update(None, "user_version", 2)?;
        }
        if version < 3 {
            tx.execute_batch(MIGRATION_V3)?;
            tx.pragma_update(None, "user_version", 3)?;
        }
        if version < 4 {
            tx.execute_batch(MIGRATION_V4)?;
            tx.pragma_update(None, "user_version", 4)?;
        }
        if version < 5 {
            tx.execute_batch(MIGRATION_V5)?;
            tx.pragma_update(None, "user_version", 5)?;
        }
        if version < 6 {
            tx.execute_batch(MIGRATION_V6)?;
            tx.pragma_update(None, "user_version", 6)?;
        }
        if version < 7 {
            tx.execute_batch(MIGRATION_V7)?;
            tx.pragma_update(None, "user_version", 7)?;
        }
        if version < 8 {
            tx.execute_batch(MIGRATION_V8)?;
            loop {
                let updated = tx.execute(
                    "UPDATE blocks
                     SET page_id = (SELECT p.page_id FROM blocks p WHERE p.id = blocks.parent_id)
                     WHERE parent_id IS NOT NULL
                       AND page_id != (SELECT p.page_id FROM blocks p WHERE p.id = blocks.parent_id)",
                    [],
                )?;
                if updated == 0 {
                    break;
                }
            }
            tx.pragma_update(None, "user_version", 8)?;
        }
        if version < 9 {
            tx.execute_batch(MIGRATION_V9)?;
            tx.pragma_update(None, "user_version", 9)?;
        }
        tx.commit()?;
    }

    Ok(())
}
