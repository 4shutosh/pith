use anyhow::Result;
use pith_core::{Error, Id, Op, Origin, Store, SyncEntry, TxMeta};
use rusqlite::{Connection, params};

fn user_meta(summary: &str) -> TxMeta {
    TxMeta::new(Origin::User, "me", summary)
}

fn temp_db_path(label: &str) -> std::path::PathBuf {
    std::env::temp_dir().join(format!("pith-sync-v8-{label}-{}.db", Id::new()))
}

fn cleanup_db(path: &std::path::Path) {
    for suffix in ["", "-wal", "-shm"] {
        let _ = std::fs::remove_file(format!("{}{suffix}", path.display()));
    }
}

fn sync_from_a_to_b(a: &mut Store, b: &mut Store, seq: &mut i64) -> Result<()> {
    let pending = a.pending_entries(1000)?;
    if pending.is_empty() {
        return Ok(());
    }
    let start = *seq;
    let numbered: Vec<(i64, SyncEntry)> = pending
        .into_iter()
        .enumerate()
        .map(|(i, e)| (start + (i as i64) + 1, e))
        .collect();
    *seq = numbered.last().expect("non-empty").0;
    let hash = [*seq as u8; 32];
    a.apply_remote(start, &numbered, hash)?;
    b.apply_remote(start, &numbered, hash)?;
    Ok(())
}

#[test]
fn v7_database_migrates_with_data_intact_and_repairs_tombstone_page_id() -> Result<()> {
    let path = temp_db_path("migrate");
    let outcome = (|| -> Result<()> {
        let p1 = Id::new();
        let p2 = Id::new();
        let parent = Id::new();
        let child = Id::new();
        let grandchild = Id::new();

        let raw = Connection::open(&path)?;
        raw.execute_batch(
            "CREATE TABLE pages (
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
                version INTEGER NOT NULL DEFAULT 1,
                favorite INTEGER NOT NULL DEFAULT 0,
                tracked INTEGER NOT NULL DEFAULT 0,
                default_tag INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX idx_pages_id_rev ON pages(id_rev);
            CREATE UNIQUE INDEX idx_pages_title_lower_live ON pages(title_lower) WHERE deleted_at IS NULL;
            CREATE UNIQUE INDEX idx_pages_journal_day_live ON pages(journal_day) WHERE deleted_at IS NULL;
            CREATE UNIQUE INDEX idx_pages_one_default_tag ON pages(default_tag)
                WHERE default_tag = 1 AND deleted_at IS NULL;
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
            CREATE INDEX idx_blocks_parent_order ON blocks(parent_id, order_key, id);
            CREATE INDEX idx_blocks_page_live ON blocks(page_id, deleted_at);
            CREATE TABLE refs (src_block BLOB NOT NULL, kind TEXT NOT NULL, target BLOB NOT NULL);
            CREATE INDEX idx_refs_target_src ON refs(target, src_block);
            CREATE INDEX idx_refs_src ON refs(src_block);
            CREATE TABLE props (block_id BLOB NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL, value_ref BLOB);
            CREATE INDEX idx_props_key_value ON props(key, value);
            CREATE INDEX idx_props_block ON props(block_id);
            CREATE TABLE tasks (block_id BLOB PRIMARY KEY, state TEXT NOT NULL);
            CREATE VIRTUAL TABLE blocks_fts USING fts5(text, tokenize='trigram');
            CREATE VIRTUAL TABLE pages_fts USING fts5(title, tokenize='trigram');
            CREATE TABLE txns (
                seq INTEGER PRIMARY KEY,
                id BLOB NOT NULL UNIQUE,
                id_rev TEXT NOT NULL,
                ts INTEGER NOT NULL,
                origin TEXT NOT NULL,
                actor TEXT NOT NULL,
                session TEXT,
                summary TEXT NOT NULL,
                undoes BLOB,
                undo_group TEXT
            );
            CREATE INDEX idx_txns_id_rev ON txns(id_rev);
            CREATE INDEX idx_txns_undoes ON txns(undoes);
            CREATE INDEX idx_txns_actor_undo_group ON txns(actor, undo_group);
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
            CREATE TABLE view_log (
                seq INTEGER PRIMARY KEY,
                ts INTEGER NOT NULL,
                actor TEXT NOT NULL,
                op TEXT NOT NULL
            );
            PRAGMA user_version = 7;",
        )?;

        for (seq, id, title) in [(1_i64, p1, "Origin"), (2_i64, p2, "Dest")] {
            raw.execute(
                "INSERT INTO pages (seq, id, id_rev, title, title_lower, created_at, updated_at, created_by, updated_by)
                 VALUES (?1, ?2, ?3, ?4, ?5, 1000, 1000, 'me', 'me')",
                params![seq, id.as_bytes().as_slice(), id.reversed_hex(), title, title.to_lowercase()],
            )?;
            raw.execute(
                "INSERT INTO pages_fts (rowid, title) VALUES (?1, ?2)",
                params![seq, title],
            )?;
        }
        raw.execute(
            "INSERT INTO blocks (seq, id, id_rev, page_id, parent_id, order_key, content, created_at, updated_at, created_by, updated_by, deleted_at)
             VALUES (1, ?1, ?2, ?3, NULL, 'a0', 'parent text', 1000, 1000, 'me', 'me', NULL)",
            params![parent.as_bytes().as_slice(), parent.reversed_hex(), p2.as_bytes().as_slice()],
        )?;
        raw.execute(
            "INSERT INTO blocks_fts (rowid, text) VALUES (1, 'parent text')",
            [],
        )?;
        raw.execute(
            "INSERT INTO blocks (seq, id, id_rev, page_id, parent_id, order_key, content, created_at, updated_at, created_by, updated_by, deleted_at)
             VALUES (2, ?1, ?2, ?3, ?4, 'a0', 'child text', 1000, 1000, 'me', 'me', 2000)",
            params![
                child.as_bytes().as_slice(),
                child.reversed_hex(),
                p1.as_bytes().as_slice(),
                parent.as_bytes().as_slice(),
            ],
        )?;
        raw.execute(
            "INSERT INTO blocks (seq, id, id_rev, page_id, parent_id, order_key, content, created_at, updated_at, created_by, updated_by, deleted_at)
             VALUES (3, ?1, ?2, ?3, ?4, 'a0', 'grandchild text', 1000, 1000, 'me', 'me', 2000)",
            params![
                grandchild.as_bytes().as_slice(),
                grandchild.reversed_hex(),
                p1.as_bytes().as_slice(),
                child.as_bytes().as_slice(),
            ],
        )?;
        drop(raw);

        let reopened = Store::open(&path)?;
        let version: i64 =
            Connection::open(&path)?.query_row("PRAGMA user_version", [], |r| r.get(0))?;
        assert!(version >= 8);

        let parent_row = reopened.get_block(parent)?.expect("parent exists");
        assert_eq!(parent_row.page_id, p2);
        assert_eq!(parent_row.content, "parent text");

        let child_row = reopened.get_block(child)?.expect("child exists");
        assert_eq!(child_row.page_id, p2);
        assert!(child_row.deleted_at.is_some());

        let grandchild_row = reopened.get_block(grandchild)?.expect("grandchild exists");
        assert_eq!(grandchild_row.page_id, p2);
        assert!(grandchild_row.deleted_at.is_some());

        reopened.check_invariants()?;
        Ok(())
    })();
    cleanup_db(&path);
    outcome
}

#[test]
fn move_block_carries_tombstoned_descendants_and_inverse_restores_old_page() -> Result<()> {
    let mut store = Store::open_in_memory()?;
    let p1 = Id::new();
    let p2 = Id::new();
    let parent = Id::new();
    let child = Id::new();
    store.apply_ops(
        &[
            Op::CreatePage {
                id: p1,
                title: "Page One".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::CreatePage {
                id: p2,
                title: "Page Two".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: parent,
                page_id: p1,
                parent_id: None,
                order_key: "a0".to_string(),
                content: "parent".to_string(),
            },
            Op::InsertBlock {
                id: child,
                page_id: p1,
                parent_id: Some(parent),
                order_key: "a0".to_string(),
                content: "child".to_string(),
            },
        ],
        &user_meta("init"),
    )?;

    store.apply_ops(
        &[Op::DeleteBlock {
            id: child,
            expected_version: None,
        }],
        &user_meta("delete child"),
    )?;

    let moved = store.apply_ops(
        &[Op::MoveBlock {
            id: parent,
            page_id: p2,
            parent_id: None,
            order_key: "a0".to_string(),
            expected_version: None,
        }],
        &user_meta("move parent to p2"),
    )?;
    store.check_invariants()?;

    let child_tombstone = store.get_block(child)?.expect("child exists");
    assert_eq!(child_tombstone.page_id, p2);
    assert!(child_tombstone.deleted_at.is_some());

    store.apply_ops(
        &[Op::RestoreBlock { id: child }],
        &user_meta("restore child"),
    )?;
    let child_live = store.get_block(child)?.expect("child exists");
    assert_eq!(child_live.page_id, p2);
    assert!(child_live.deleted_at.is_none());
    store.check_invariants()?;

    store.apply_ops(&moved.inverse_ops, &user_meta("apply move inverse"))?;
    let parent_back = store.get_block(parent)?.expect("parent exists");
    let child_back = store.get_block(child)?.expect("child exists");
    assert_eq!(parent_back.page_id, p1);
    assert_eq!(child_back.page_id, p1);
    store.check_invariants()?;
    Ok(())
}

#[test]
fn undo_last_skips_other_devices_and_conflicts_on_same_actor_other_device() -> Result<()> {
    let mut store_a = Store::open_in_memory()?;
    let mut store_b = Store::open_in_memory()?;
    let graph_id = Id::new();
    let dev_a = Id::new();
    let dev_b = Id::new();
    let state = store_a.enable_sync(graph_id, dev_a)?;
    assert_eq!(state.graph_id, graph_id);
    assert_eq!(state.device_id, dev_a);
    assert_eq!(state.pulled_seq, 0);
    assert_eq!(state.head_hash, [0u8; 32]);
    assert!(matches!(
        store_a.enable_sync(graph_id, dev_a),
        Err(Error::SyncAlreadyEnabled)
    ));
    store_b.enable_sync(graph_id, dev_b)?;

    let mut seq = 0;
    let page = Id::new();
    let b1 = Id::new();
    let b2 = Id::new();
    store_a.apply_ops(
        &[
            Op::CreatePage {
                id: page,
                title: "Notes".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: b1,
                page_id: page,
                parent_id: None,
                order_key: "a0".to_string(),
                content: "from A".to_string(),
            },
            Op::InsertBlock {
                id: b2,
                page_id: page,
                parent_id: None,
                order_key: "a1".to_string(),
                content: "second".to_string(),
            },
        ],
        &user_meta("setup on A"),
    )?;
    store_a.apply_ops(
        &[Op::UpdateBlock {
            id: b1,
            content: "edited on A".to_string(),
            expected_version: None,
        }],
        &user_meta("edit b1 on A"),
    )?;
    sync_from_a_to_b(&mut store_a, &mut store_b, &mut seq)?;

    store_b.apply_ops(
        &[Op::UpdateBlock {
            id: b2,
            content: "edited on B".to_string(),
            expected_version: None,
        }],
        &user_meta("edit b2 on B"),
    )?;
    sync_from_a_to_b(&mut store_b, &mut store_a, &mut seq)?;

    let undone = store_a
        .undo_last(&user_meta("undo on A"), false)?
        .expect("should undo A's edit");
    assert!(undone.txn_id.is_some());
    assert_eq!(store_a.get_block(b1)?.expect("b1").content, "from A");
    assert_eq!(store_a.get_block(b2)?.expect("b2").content, "edited on B");
    sync_from_a_to_b(&mut store_a, &mut store_b, &mut seq)?;

    let edit_a2 = store_a.apply_ops(
        &[Op::UpdateBlock {
            id: b1,
            content: "A edit 2".to_string(),
            expected_version: None,
        }],
        &user_meta("A edit 2"),
    )?;
    let edit_a2_txn = edit_a2.txn_id.expect("txn id");
    sync_from_a_to_b(&mut store_a, &mut store_b, &mut seq)?;

    store_b.apply_ops(
        &[Op::UpdateBlock {
            id: b1,
            content: "B edit on b1".to_string(),
            expected_version: None,
        }],
        &user_meta("B edit on b1"),
    )?;
    sync_from_a_to_b(&mut store_b, &mut store_a, &mut seq)?;

    let conflict = store_a.undo(edit_a2_txn, &user_meta("undo A edit 2"), false);
    assert!(matches!(conflict, Err(Error::UndoConflict { .. })));
    assert_eq!(store_a.get_block(b1)?.expect("b1").content, "B edit on b1");

    let undo_last_conflict = store_a.undo_last(&user_meta("undo_last on A"), false);
    assert!(matches!(
        undo_last_conflict,
        Err(Error::UndoConflict { .. })
    ));
    assert_eq!(store_a.get_block(b1)?.expect("b1").content, "B edit on b1");

    Ok(())
}

#[test]
fn pending_entries_stamp_device_and_view_id_and_real_rebase_triggers_reload_all() -> Result<()> {
    let mut store_a = Store::open_in_memory()?;
    let mut store_b = Store::open_in_memory()?;
    let graph_id = Id::new();
    let dev_a = Id::new();
    let dev_b = Id::new();
    store_a.enable_sync(graph_id, dev_a)?;
    store_b.enable_sync(graph_id, dev_b)?;

    let page = Id::new();
    let block = Id::new();
    store_a.apply_ops(
        &[
            Op::CreatePage {
                id: page,
                title: "Cursor Page".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: block,
                page_id: page,
                parent_id: None,
                order_key: "a0".to_string(),
                content: "hello".to_string(),
            },
        ],
        &user_meta("create"),
    )?;
    store_a.apply_ops(
        &[Op::SetCollapsed {
            id: block,
            collapsed: true,
        }],
        &user_meta("collapse"),
    )?;

    let pending = store_a.pending_entries(10)?;
    assert_eq!(pending.len(), 2);
    assert!(matches!(&pending[0], SyncEntry::Txn(t) if t.device_id == dev_a));
    assert!(matches!(&pending[1], SyncEntry::View(v) if v.device_id == dev_a));

    let mut seq = 0;
    sync_from_a_to_b(&mut store_a, &mut store_b, &mut seq)?;

    store_a.apply_ops(
        &[Op::UpdateBlock {
            id: block,
            content: "local edit".to_string(),
            expected_version: None,
        }],
        &user_meta("local"),
    )?;
    store_b.apply_ops(
        &[Op::UpdateBlock {
            id: block,
            content: "remote edit".to_string(),
            expected_version: None,
        }],
        &user_meta("remote"),
    )?;

    let cursor_before = store_a.change_cursor()?;
    assert_eq!(cursor_before.rebase_epoch, 0);

    let b_pending = store_b.pending_entries(10)?;
    let numbered: Vec<(i64, SyncEntry)> = b_pending
        .into_iter()
        .enumerate()
        .map(|(i, e)| (seq + (i as i64) + 1, e))
        .collect();
    let hash = [9u8; 32];
    store_a.apply_remote(seq, &numbered, hash)?;

    let changes = store_a.changes_after(cursor_before)?;
    assert!(changes.reload_all);
    assert_eq!(changes.cursor.rebase_epoch, 1);

    let steady = store_a.changes_after(changes.cursor)?;
    assert!(!steady.reload_all);
    assert!(steady.is_empty());
    Ok(())
}

#[test]
fn an_unpublished_sync_setup_can_be_abandoned_and_enabled_again() -> Result<()> {
    let mut store = Store::open_in_memory()?;
    assert!(!store.abandon_sync_setup()?);

    let first = Id::new();
    let second = Id::new();
    let device = Id::new();
    store.enable_sync(first, device)?;
    assert!(store.abandon_sync_setup()?);
    assert_eq!(store.sync_state()?, None);

    let state = store.enable_sync(second, device)?;
    assert_eq!(state.graph_id, second);
    assert_eq!(store.sync_state()?.map(|s| s.graph_id), Some(second));
    Ok(())
}
