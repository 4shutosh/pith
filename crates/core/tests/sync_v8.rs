use anyhow::Result;
use pith_core::{Error, Id, Op, Origin, Store, TxMeta};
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

#[test]
fn v7_database_migrates_with_data_intact_and_repairs_tombstone_page_id() -> Result<()> {
    let path = temp_db_path("migrate");
    let outcome = (|| -> Result<()> {
        let mut store = Store::open(&path)?;
        let p1 = Id::new();
        let p2 = Id::new();
        let parent = Id::new();
        let child = Id::new();
        let grandchild = Id::new();
        store.apply_ops(
            &[
                Op::CreatePage {
                    id: p1,
                    title: "Origin".to_string(),
                    journal_day: None,
                    document_mode: false,
                },
                Op::CreatePage {
                    id: p2,
                    title: "Dest".to_string(),
                    journal_day: None,
                    document_mode: false,
                },
                Op::InsertBlock {
                    id: parent,
                    page_id: p1,
                    parent_id: None,
                    order_key: "a0".to_string(),
                    content: "parent text".to_string(),
                },
                Op::InsertBlock {
                    id: child,
                    page_id: p1,
                    parent_id: Some(parent),
                    order_key: "a0".to_string(),
                    content: "child text".to_string(),
                },
                Op::InsertBlock {
                    id: grandchild,
                    page_id: p1,
                    parent_id: Some(child),
                    order_key: "a0".to_string(),
                    content: "grandchild text".to_string(),
                },
            ],
            &user_meta("setup"),
        )?;
        store.apply_ops(
            &[Op::DeleteBlock {
                id: child,
                expected_version: None,
            }],
            &user_meta("delete child"),
        )?;
        store.apply_ops(
            &[Op::MoveBlock {
                id: parent,
                page_id: p2,
                parent_id: None,
                order_key: "a0".to_string(),
                expected_version: None,
            }],
            &user_meta("move parent"),
        )?;
        drop(store);

        let raw = Connection::open(&path)?;
        raw.execute_batch(
            "DROP INDEX idx_txns_server_seq;
             ALTER TABLE txns DROP COLUMN device_id;
             ALTER TABLE txns DROP COLUMN server_seq;
             DROP INDEX idx_view_log_id;
             DROP INDEX idx_view_log_server_seq;
             ALTER TABLE view_log DROP COLUMN id;
             ALTER TABLE view_log DROP COLUMN device_id;
             ALTER TABLE view_log DROP COLUMN server_seq;
             DROP TABLE sync_state;
             DROP TABLE sync_conflicts;
             PRAGMA user_version = 7;",
        )?;
        raw.execute(
            "UPDATE blocks SET page_id = ?1 WHERE id IN (?2, ?3)",
            params![
                p1.as_bytes().as_slice(),
                child.as_bytes().as_slice(),
                grandchild.as_bytes().as_slice(),
            ],
        )?;
        drop(raw);

        let reopened = Store::open(&path)?;
        let version: i64 =
            Connection::open(&path)?.query_row("PRAGMA user_version", [], |r| r.get(0))?;
        assert_eq!(version, 8);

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
    let path = temp_db_path("undo-device");
    let outcome = (|| -> Result<()> {
        let mut store = Store::open(&path)?;
        let graph_id = Id::new();
        let dev_a = Id::new();
        let dev_b = Id::new();
        let state = store.enable_sync(graph_id, dev_a)?;
        assert_eq!(state.graph_id, graph_id);
        assert_eq!(state.device_id, dev_a);
        assert_eq!(state.pulled_seq, 0);
        assert_eq!(state.head_hash, [0u8; 32]);
        assert!(matches!(
            store.enable_sync(graph_id, dev_a),
            Err(Error::SyncAlreadyEnabled)
        ));

        let page = Id::new();
        let b1 = Id::new();
        let b2 = Id::new();
        store.apply_ops(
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

        store.apply_ops(
            &[Op::UpdateBlock {
                id: b1,
                content: "edited on A".to_string(),
                expected_version: None,
            }],
            &user_meta("edit b1 on A"),
        )?;

        let edit_b_on_b2 = store.apply_ops(
            &[Op::UpdateBlock {
                id: b2,
                content: "edited on B".to_string(),
                expected_version: None,
            }],
            &user_meta("edit b2 on B"),
        )?;
        let edit_b_on_b2_txn = edit_b_on_b2.txn_id.expect("txn id");

        let raw = Connection::open(&path)?;
        raw.execute(
            "UPDATE txns SET device_id = ?1 WHERE id = ?2",
            params![
                dev_b.as_bytes().as_slice(),
                edit_b_on_b2_txn.as_bytes().as_slice(),
            ],
        )?;

        let undone = store
            .undo_last(&user_meta("undo on A"), false)?
            .expect("should undo A's edit");
        assert!(undone.txn_id.is_some());
        assert_eq!(store.get_block(b1)?.expect("b1").content, "from A");
        assert_eq!(store.get_block(b2)?.expect("b2").content, "edited on B");

        let edit_a2 = store.apply_ops(
            &[Op::UpdateBlock {
                id: b1,
                content: "A edit 2".to_string(),
                expected_version: None,
            }],
            &user_meta("A edit 2"),
        )?;
        let edit_a2_txn = edit_a2.txn_id.expect("txn id");

        let edit_b_on_b1 = store.apply_ops(
            &[Op::UpdateBlock {
                id: b1,
                content: "B edit on b1".to_string(),
                expected_version: None,
            }],
            &user_meta("B edit on b1"),
        )?;
        let edit_b_on_b1_txn = edit_b_on_b1.txn_id.expect("txn id");

        raw.execute(
            "UPDATE txns SET device_id = ?1 WHERE id = ?2",
            params![
                dev_b.as_bytes().as_slice(),
                edit_b_on_b1_txn.as_bytes().as_slice(),
            ],
        )?;

        let conflict = store.undo(edit_a2_txn, &user_meta("undo A edit 2"), false);
        assert!(matches!(conflict, Err(Error::UndoConflict { .. })));
        assert_eq!(store.get_block(b1)?.expect("b1").content, "B edit on b1");

        let undo_last_conflict = store.undo_last(&user_meta("undo_last on A"), false);
        assert!(matches!(
            undo_last_conflict,
            Err(Error::UndoConflict { .. })
        ));
        assert_eq!(store.get_block(b1)?.expect("b1").content, "B edit on b1");

        Ok(())
    })();
    cleanup_db(&path);
    outcome
}

#[test]
fn rebase_epoch_change_yields_reload_all_and_stamps_device_and_view_id() -> Result<()> {
    let path = temp_db_path("rebase-epoch");
    let outcome = (|| -> Result<()> {
        let mut store = Store::open(&path)?;
        let graph_id = Id::new();
        let dev_id = Id::new();
        store.enable_sync(graph_id, dev_id)?;

        let page = Id::new();
        let block = Id::new();
        let res = store.apply_ops(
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
        store.apply_ops(
            &[Op::SetCollapsed {
                id: block,
                collapsed: true,
            }],
            &user_meta("collapse"),
        )?;

        let raw = Connection::open(&path)?;
        let txn_id = res.txn_id.expect("txn id");
        let stamped_dev: Vec<u8> = raw.query_row(
            "SELECT device_id FROM txns WHERE id = ?1",
            params![txn_id.as_bytes().as_slice()],
            |r| r.get(0),
        )?;
        assert_eq!(Id::from_slice(&stamped_dev), Some(dev_id));

        let (view_id, view_dev): (Vec<u8>, Vec<u8>) = raw.query_row(
            "SELECT id, device_id FROM view_log ORDER BY seq DESC LIMIT 1",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        assert!(Id::from_slice(&view_id).is_some());
        assert_eq!(Id::from_slice(&view_dev), Some(dev_id));

        let cursor_before = store.change_cursor()?;
        assert_eq!(cursor_before.rebase_epoch, 0);

        raw.execute("UPDATE sync_state SET rebase_epoch = 1", [])?;
        let changes = store.changes_after(cursor_before)?;
        assert!(changes.reload_all);
        assert_eq!(changes.cursor.rebase_epoch, 1);

        let steady = store.changes_after(changes.cursor)?;
        assert!(!steady.reload_all);
        assert!(steady.is_empty());
        Ok(())
    })();
    cleanup_db(&path);
    outcome
}
