use anyhow::Result;
use pith_core::{
    ApplyRemoteOutcome, Error, Id, Op, Origin, Store, SyncEntry, TxMeta, decode_entry, encode_entry,
};

fn actor_meta(actor: &str, summary: &str) -> TxMeta {
    TxMeta::new(Origin::User, actor, summary)
}

#[test]
fn every_op_kind_replicates_with_authored_metadata_and_no_minted_pages() -> Result<()> {
    let graph_id = Id::new();
    let dev_a = Id::new();
    let dev_b = Id::new();

    let mut a = Store::open_in_memory()?;
    let mut b = Store::open_in_memory()?;
    a.enable_sync(graph_id, dev_a)?;
    b.enable_sync(graph_id, dev_b)?;

    let p1 = Id::new();
    let p2 = Id::new();
    let p_tag = Id::new();
    let p_del = Id::new();
    let b1 = Id::new();
    let b2 = Id::new();
    let b3 = Id::new();

    a.apply_ops(
        &[
            Op::CreatePage {
                id: p1,
                title: "Alpha".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::CreatePage {
                id: p2,
                title: "Beta".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::CreatePage {
                id: p_tag,
                title: "Work".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::CreatePage {
                id: p_del,
                title: "Temp".to_string(),
                journal_day: None,
                document_mode: false,
            },
        ],
        &actor_meta("alice", "create pages"),
    )?;

    a.apply_ops(
        &[
            Op::RenamePage {
                id: p2,
                title: "Beta Renamed".to_string(),
                expected_version: Some(1),
            },
            Op::SetPageTracked {
                id: p_tag,
                tracked: true,
            },
            Op::SetPageDefaultTag {
                id: p_tag,
                is_default: true,
            },
            Op::SetPageDocumentMode {
                id: p1,
                document_mode: true,
            },
            Op::SetPageFavorite {
                id: p1,
                favorite: true,
            },
        ],
        &actor_meta("agent:planner", "configure pages"),
    )?;

    a.apply_ops(
        &[
            Op::InsertBlock {
                id: b1,
                page_id: p1,
                parent_id: None,
                order_key: "a0".to_string(),
                content: format!("See [[{}]] and #[[{}]]", p2, p_tag),
            },
            Op::InsertBlock {
                id: b2,
                page_id: p1,
                parent_id: Some(b1),
                order_key: "a0".to_string(),
                content: "child".to_string(),
            },
            Op::InsertBlock {
                id: b3,
                page_id: p1,
                parent_id: None,
                order_key: "a1".to_string(),
                content: "to delete".to_string(),
            },
        ],
        &actor_meta("alice", "insert blocks"),
    )?;

    a.apply_ops(
        &[
            Op::UpdateBlock {
                id: b1,
                content: format!("Updated [[{}]] #[[{}]]", p2, p_tag),
                expected_version: Some(1),
            },
            Op::MoveBlock {
                id: b2,
                page_id: p2,
                parent_id: None,
                order_key: "a0".to_string(),
                expected_version: Some(1),
            },
            Op::SetCollapsed {
                id: b2,
                collapsed: true,
            },
        ],
        &actor_meta("alice", "update move collapse"),
    )?;

    a.apply_ops(
        &[
            Op::DeleteBlock {
                id: b3,
                expected_version: Some(1),
            },
            Op::RestoreBlock { id: b3 },
            Op::DeletePage {
                id: p_del,
                expected_version: Some(1),
            },
            Op::RestorePage { id: p_del },
        ],
        &actor_meta("alice", "delete and restore"),
    )?;

    let pending = a.pending_entries(100)?;
    assert_eq!(pending.len(), 7);

    let mut wire_entries = Vec::new();
    for (idx, entry) in pending.iter().enumerate() {
        let json = encode_entry(entry)?;
        assert!(!json.contains("expected_version"));
        let decoded = decode_entry(&json)?;
        assert_eq!(&decoded, entry);
        wire_entries.push(((idx + 1) as i64, decoded));
    }

    let first_ts = match &wire_entries[0].1 {
        SyncEntry::Txn(t) => t.ts,
        SyncEntry::View(_) => panic!("expected txn first"),
    };
    let head_hash = [7u8; 32];
    let outcome = b.apply_remote(0, &wire_entries, head_hash)?;
    assert_eq!(
        outcome,
        ApplyRemoteOutcome::Applied {
            pulled_seq: 7,
            rebased: false,
        }
    );

    assert_eq!(b.list_live_pages()?.len(), 4);

    let b_p1 = b.get_page(p1)?.expect("p1");
    assert_eq!(b_p1.title, "Alpha");
    assert!(b_p1.document_mode);
    assert!(b_p1.favorite);
    assert_eq!(b_p1.created_by, "alice");
    assert_eq!(b_p1.created_at, first_ts);

    let b_p2 = b.get_page(p2)?.expect("p2");
    assert_eq!(b_p2.title, "Beta Renamed");
    assert_eq!(b_p2.updated_by, "agent:planner");

    let b_tag = b.get_page(p_tag)?.expect("p_tag");
    assert!(b_tag.tracked);
    assert!(b_tag.default_tag);

    let b_del = b.get_page(p_del)?.expect("p_del");
    assert!(b_del.deleted_at.is_none());

    let b_b1 = b.get_block(b1)?.expect("b1");
    assert_eq!(b_b1.content, format!("Updated [[{}]] #[[{}]]", p2, p_tag));
    assert_eq!(b_b1.updated_by, "alice");

    let b_b2 = b.get_block(b2)?.expect("b2");
    assert_eq!(b_b2.page_id, p2);
    assert_eq!(b_b2.parent_id, None);
    assert!(b_b2.collapsed);

    let b_b3 = b.get_block(b3)?.expect("b3");
    assert!(b_b3.deleted_at.is_none());

    b.check_invariants()?;

    let own_outcome = a.apply_remote(0, &wire_entries, head_hash)?;
    assert_eq!(
        own_outcome,
        ApplyRemoteOutcome::Applied {
            pulled_seq: 7,
            rebased: false,
        }
    );
    assert!(!a.has_pending_entries()?);
    assert!(a.pending_entries(100)?.is_empty());
    assert_eq!(a.sync_state()?.expect("state").pulled_seq, 7);
    assert_eq!(a.sync_state()?.expect("state").head_hash, head_hash);
    Ok(())
}

#[test]
fn view_ops_on_tombstoned_rows_commute_across_txns_before_view_log() -> Result<()> {
    let graph_id = Id::new();
    let mut a = Store::open_in_memory()?;
    let mut b = Store::open_in_memory()?;
    a.enable_sync(graph_id, Id::new())?;
    b.enable_sync(graph_id, Id::new())?;

    let page = Id::new();
    let block = Id::new();
    a.apply_ops(
        &[
            Op::CreatePage {
                id: page,
                title: "Commute".to_string(),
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
        &actor_meta("me", "create"),
    )?;
    a.apply_ops(
        &[
            Op::SetCollapsed {
                id: block,
                collapsed: true,
            },
            Op::SetPageFavorite {
                id: page,
                favorite: true,
            },
        ],
        &actor_meta("me", "view flags"),
    )?;
    a.apply_ops(
        &[
            Op::DeleteBlock {
                id: block,
                expected_version: None,
            },
            Op::DeletePage {
                id: page,
                expected_version: None,
            },
        ],
        &actor_meta("me", "delete"),
    )?;

    let pending = a.pending_entries(100)?;
    assert_eq!(pending.len(), 4);
    assert!(matches!(pending[0], SyncEntry::Txn(_)));
    assert!(matches!(pending[1], SyncEntry::Txn(_)));
    assert!(matches!(pending[2], SyncEntry::View(_)));
    assert!(matches!(pending[3], SyncEntry::View(_)));

    let numbered: Vec<(i64, SyncEntry)> = pending
        .into_iter()
        .enumerate()
        .map(|(i, e)| ((i + 1) as i64, e))
        .collect();
    b.apply_remote(0, &numbered, [1u8; 32])?;

    let b_block = b.get_block(block)?.expect("block");
    assert!(b_block.deleted_at.is_some());
    assert!(b_block.collapsed);
    let b_page = b.get_page(page)?.expect("page");
    assert!(b_page.deleted_at.is_some());
    assert!(b_page.favorite);
    b.check_invariants()?;
    Ok(())
}

#[test]
fn apply_remote_guard_and_unknown_format_handling() -> Result<()> {
    let graph_id = Id::new();
    let mut a = Store::open_in_memory()?;
    let mut b = Store::open_in_memory()?;
    a.enable_sync(graph_id, Id::new())?;
    b.enable_sync(graph_id, Id::new())?;

    let p1 = Id::new();
    a.apply_ops(
        &[Op::CreatePage {
            id: p1,
            title: "One".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &actor_meta("me", "p1"),
    )?;
    let p2 = Id::new();
    a.apply_ops(
        &[Op::CreatePage {
            id: p2,
            title: "Two".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &actor_meta("me", "p2"),
    )?;

    let pending = a.pending_entries(100)?;
    let batch1 = vec![(1, pending[0].clone())];
    let batch2 = vec![(2, pending[1].clone())];
    let hash1 = [11u8; 32];
    let hash2 = [22u8; 32];

    let ahead = b.apply_remote(1, &batch2, hash2)?;
    assert_eq!(
        ahead,
        ApplyRemoteOutcome::Stale {
            current_pulled_seq: 0
        }
    );
    assert_eq!(b.sync_state()?.expect("state").pulled_seq, 0);
    assert_eq!(b.sync_state()?.expect("state").head_hash, [0u8; 32]);

    assert_eq!(
        b.apply_remote(0, &batch1, hash1)?,
        ApplyRemoteOutcome::Applied {
            pulled_seq: 1,
            rebased: false
        }
    );
    assert_eq!(
        b.apply_remote(0, &batch1, hash1)?,
        ApplyRemoteOutcome::AlreadyApplied
    );

    let behind = b.apply_remote(
        0,
        &[(1, pending[0].clone()), (2, pending[1].clone())],
        hash2,
    )?;
    assert_eq!(
        behind,
        ApplyRemoteOutcome::Stale {
            current_pulled_seq: 1
        }
    );
    assert_eq!(b.sync_state()?.expect("state").pulled_seq, 1);
    assert_eq!(b.sync_state()?.expect("state").head_hash, hash1);

    let too_new_format = r#"{"format":2,"kind":"txn","id":"0194b4d2-0000-7000-8000-000000000001","device_id":"0194b4d2-0000-7000-8000-000000000002","ts":1,"origin":"user","actor":"me","session":null,"summary":"x","undoes":null,"undo_group":null,"ops":[]}"#;
    assert!(matches!(
        decode_entry(too_new_format),
        Err(Error::SyncFormatTooNew(2))
    ));

    let unknown_op = r#"{"format":1,"kind":"txn","id":"0194b4d2-0000-7000-8000-000000000001","device_id":"0194b4d2-0000-7000-8000-000000000002","ts":1,"origin":"user","actor":"me","session":null,"summary":"x","undoes":null,"undo_group":null,"ops":[{"type":"future_op","id":"0194b4d2-0000-7000-8000-000000000003"}]}"#;
    assert!(matches!(
        decode_entry(unknown_op),
        Err(Error::SyncFormatTooNew(1))
    ));

    assert_eq!(b.list_live_pages()?.len(), 1);
    Ok(())
}
