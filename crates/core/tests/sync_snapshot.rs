use anyhow::Result;
use pith_core::{Error, Id, Op, Origin, Store, SyncEntry, SyncTxnEntry, TxMeta};

fn meta(summary: &str) -> TxMeta {
    TxMeta::new(Origin::User, "me", summary)
}

#[test]
fn snapshot_round_trip_rebuilds_search_backlinks_tasks_and_allows_post_snapshot_restore()
-> Result<()> {
    let mut src = Store::open_in_memory()?;
    let graph_id = Id::new();
    let dev_a = Id::new();
    let dev_b = Id::new();

    let p_home = Id::new();
    let p_tag = Id::new();
    let p_target = Id::new();
    let b_task = Id::new();
    let b_tombstone = Id::new();

    src.apply_ops(
        &[
            Op::CreatePage {
                id: p_home,
                title: "Home".to_string(),
                journal_day: None,
                document_mode: true,
            },
            Op::CreatePage {
                id: p_tag,
                title: "Work".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::CreatePage {
                id: p_target,
                title: "Spec".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::SetPageTracked {
                id: p_tag,
                tracked: true,
            },
            Op::SetPageDefaultTag {
                id: p_tag,
                is_default: true,
            },
            Op::SetPageFavorite {
                id: p_home,
                favorite: true,
            },
            Op::InsertBlock {
                id: b_task,
                page_id: p_home,
                parent_id: None,
                order_key: "a0".to_string(),
                content: format!("TODO Ship snapshot for [[{p_target}]] #[[{p_tag}]]"),
            },
            Op::InsertBlock {
                id: b_tombstone,
                page_id: p_home,
                parent_id: None,
                order_key: "a1".to_string(),
                content: "deleted earlier".to_string(),
            },
            Op::SetCollapsed {
                id: b_task,
                collapsed: true,
            },
        ],
        &meta("seed fixture"),
    )?;
    src.apply_ops(
        &[Op::DeleteBlock {
            id: b_tombstone,
            expected_version: None,
        }],
        &meta("delete tombstone"),
    )?;

    src.enable_sync(graph_id, dev_a)?;

    let mut bytes = Vec::new();
    src.write_snapshot(&mut bytes)?;

    let mut dst = Store::open_in_memory()?;
    let loaded_state = dst.load_snapshot(bytes.as_slice(), dev_b)?;
    assert_eq!(loaded_state.graph_id, graph_id);
    assert_eq!(loaded_state.device_id, dev_b);
    assert_eq!(loaded_state.pulled_seq, 0);
    assert_eq!(loaded_state.snapshot_seq, 0);

    assert_eq!(src.canonical_state_bytes()?, dst.canonical_state_bytes()?);
    dst.check_invariants()?;

    let search_hits = dst.search("snapshot", 10)?;
    assert_eq!(search_hits.len(), 1);

    let backlinks = dst.backlinks(p_target)?;
    assert_eq!(backlinks.len(), 1);
    assert_eq!(backlinks[0].block_id, b_task);

    let tasks = dst.list_tasks(Some("TODO"))?;
    assert_eq!(tasks.len(), 1);
    assert_eq!(tasks[0].id, b_task);

    let restore_entry = SyncEntry::Txn(SyncTxnEntry {
        id: Id::new(),
        device_id: dev_a,
        ts: 1764547200000,
        origin: Origin::User,
        actor: "me".to_string(),
        session: None,
        summary: "restore tombstone".to_string(),
        undoes: None,
        undo_group: None,
        ops: vec![Op::RestoreBlock { id: b_tombstone }],
    });
    dst.apply_remote(0, &[(1, restore_entry)], [9u8; 32])?;
    let restored = dst.get_block(b_tombstone)?.expect("restored");
    assert!(restored.deleted_at.is_none());
    assert_eq!(restored.content, "deleted earlier");
    dst.check_invariants()?;
    Ok(())
}

#[test]
fn snapshot_refuses_pending_entries_and_non_empty_target() -> Result<()> {
    let mut src = Store::open_in_memory()?;
    let graph_id = Id::new();
    src.enable_sync(graph_id, Id::new())?;

    let mut clean_snap = Vec::new();
    src.write_snapshot(&mut clean_snap)?;

    let p = Id::new();
    src.apply_ops(
        &[Op::CreatePage {
            id: p,
            title: "Pending".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &meta("pending write"),
    )?;
    let mut blocked = Vec::new();
    assert!(matches!(
        src.write_snapshot(&mut blocked),
        Err(Error::SyncPendingEntries)
    ));

    let mut non_empty = Store::open_in_memory()?;
    non_empty.apply_ops(
        &[Op::CreatePage {
            id: Id::new(),
            title: "Existing".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &meta("existing"),
    )?;
    assert!(matches!(
        non_empty.load_snapshot(clean_snap.as_slice(), Id::new()),
        Err(Error::SyncStoreNotEmpty)
    ));
    Ok(())
}

#[test]
fn snapshot_rejects_future_format_with_unknown_schema() -> Result<()> {
    let mut dst = Store::open_in_memory()?;
    let future_payload = br#"{"format": 99, "future_field": true}"#;
    assert!(matches!(
        dst.load_snapshot(future_payload.as_slice(), Id::new()),
        Err(Error::SyncFormatTooNew(99))
    ));
    Ok(())
}
