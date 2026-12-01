use anyhow::Result;
use pith_core::{ApplyRemoteOutcome, Id, Op, Origin, Store, SyncEntry, TxMeta};
use rusqlite::{Connection, params};

fn meta(actor: &str, summary: &str) -> TxMeta {
    TxMeta::new(Origin::User, actor, summary)
}

fn new_pair() -> Result<(Store, Store)> {
    let graph_id = Id::new();
    let mut a = Store::open_in_memory()?;
    let mut b = Store::open_in_memory()?;
    a.enable_sync(graph_id, Id::new())?;
    b.enable_sync(graph_id, Id::new())?;
    Ok((a, b))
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

fn push_and_rebase(
    winner: &mut Store,
    rebaser: &mut Store,
    seq: &mut i64,
) -> Result<ApplyRemoteOutcome> {
    let win_pending = winner.pending_entries(1000)?;
    let start = *seq;
    let win_numbered: Vec<(i64, SyncEntry)> = win_pending
        .into_iter()
        .enumerate()
        .map(|(i, e)| (start + (i as i64) + 1, e))
        .collect();
    *seq = win_numbered.last().expect("winner pending").0;
    let hash1 = [*seq as u8; 32];
    winner.apply_remote(start, &win_numbered, hash1)?;
    let outcome = rebaser.apply_remote(start, &win_numbered, hash1)?;

    let reb_pending = rebaser.pending_entries(1000)?;
    if !reb_pending.is_empty() {
        let start2 = *seq;
        let reb_numbered: Vec<(i64, SyncEntry)> = reb_pending
            .into_iter()
            .enumerate()
            .map(|(i, e)| (start2 + (i as i64) + 1, e))
            .collect();
        *seq = reb_numbered.last().expect("rebased pending").0;
        let hash2 = [*seq as u8; 32];
        rebaser.apply_remote(start2, &reb_numbered, hash2)?;
        winner.apply_remote(start2, &reb_numbered, hash2)?;
    }

    assert_eq!(
        winner.canonical_state_bytes()?,
        rebaser.canonical_state_bytes()?
    );
    winner.check_invariants()?;
    rebaser.check_invariants()?;
    Ok(outcome)
}

#[test]
fn edit_edit_conflict_and_typing_burst_produce_one_conflict_copy() -> Result<()> {
    let (mut a, mut b) = new_pair()?;
    let mut seq = 0;
    let p = Id::new();
    let blk = Id::new();
    a.apply_ops(
        &[
            Op::CreatePage {
                id: p,
                title: "Doc".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: blk,
                page_id: p,
                parent_id: None,
                order_key: "a0".to_string(),
                content: "initial".to_string(),
            },
        ],
        &meta("me", "init"),
    )?;
    sync_from_a_to_b(&mut a, &mut b, &mut seq)?;

    a.apply_ops(
        &[Op::UpdateBlock {
            id: blk,
            content: "remote text".to_string(),
            expected_version: None,
        }],
        &meta("me", "remote edit"),
    )?;

    for i in 1..=8 {
        b.apply_ops(
            &[Op::UpdateBlock {
                id: blk,
                content: format!("local burst {i}"),
                expected_version: None,
            }],
            &meta("me", &format!("local {i}")),
        )?;
    }

    let outcome = push_and_rebase(&mut a, &mut b, &mut seq)?;
    assert!(matches!(
        outcome,
        ApplyRemoteOutcome::Applied { rebased: true, .. }
    ));

    assert_eq!(b.get_block(blk)?.expect("blk").content, "remote text");
    let conflicts = b.sync_conflicts()?;
    assert_eq!(conflicts.len(), 1);
    assert_eq!(conflicts[0].kind, "edit_edit");
    assert_eq!(conflicts[0].entity_id, blk);
    let copy_id = conflicts[0].copy_id.expect("copy_id");
    assert_eq!(
        b.get_block(copy_id)?.expect("copy").content,
        format!("local burst 8\nconflict-of:: (({blk}))")
    );
    assert_eq!(
        a.get_block(copy_id)?.expect("copy on a").content,
        format!("local burst 8\nconflict-of:: (({blk}))")
    );
    Ok(())
}

#[test]
fn edit_delete_and_edit_then_delete_compose_cleanly() -> Result<()> {
    let (mut a, mut b) = new_pair()?;
    let mut seq = 0;
    let p = Id::new();
    let parent = Id::new();
    let child = Id::new();
    a.apply_ops(
        &[
            Op::CreatePage {
                id: p,
                title: "Notes".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: parent,
                page_id: p,
                parent_id: None,
                order_key: "a0".to_string(),
                content: "parent".to_string(),
            },
            Op::InsertBlock {
                id: child,
                page_id: p,
                parent_id: Some(parent),
                order_key: "a0".to_string(),
                content: "child".to_string(),
            },
        ],
        &meta("me", "init"),
    )?;
    sync_from_a_to_b(&mut a, &mut b, &mut seq)?;

    a.apply_ops(
        &[
            Op::UpdateBlock {
                id: child,
                content: "remote edited child".to_string(),
                expected_version: None,
            },
            Op::DeleteBlock {
                id: parent,
                expected_version: None,
            },
        ],
        &meta("me", "edit then delete parent"),
    )?;

    b.apply_ops(
        &[Op::UpdateBlock {
            id: child,
            content: "local edited child".to_string(),
            expected_version: None,
        }],
        &meta("me", "local edit"),
    )?;

    push_and_rebase(&mut a, &mut b, &mut seq)?;

    assert!(b.get_block(parent)?.expect("parent").deleted_at.is_none());
    let restored_child = b.get_block(child)?.expect("child");
    assert!(restored_child.deleted_at.is_none());
    assert_eq!(restored_child.content, "remote edited child");

    let conflicts = b.sync_conflicts()?;
    assert_eq!(conflicts.len(), 2);
    assert_eq!(conflicts[0].kind, "edit_delete");
    assert_eq!(conflicts[1].kind, "edit_edit");
    let copy_id = conflicts[1].copy_id.expect("copy");
    assert_eq!(
        b.get_block(copy_id)?.expect("copy").content,
        format!("local edited child\nconflict-of:: (({child}))")
    );
    Ok(())
}

#[test]
fn move_cycle_rolls_back_tentative_source_restore() -> Result<()> {
    let (mut a, mut b) = new_pair()?;
    let mut seq = 0;
    let p = Id::new();
    let x = Id::new();
    let y = Id::new();
    a.apply_ops(
        &[
            Op::CreatePage {
                id: p,
                title: "Tree".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: x,
                page_id: p,
                parent_id: None,
                order_key: "a0".to_string(),
                content: "X".to_string(),
            },
            Op::InsertBlock {
                id: y,
                page_id: p,
                parent_id: None,
                order_key: "a1".to_string(),
                content: "Y".to_string(),
            },
        ],
        &meta("me", "init"),
    )?;
    sync_from_a_to_b(&mut a, &mut b, &mut seq)?;

    a.apply_ops(
        &[
            Op::MoveBlock {
                id: y,
                page_id: p,
                parent_id: Some(x),
                order_key: "a0".to_string(),
                expected_version: None,
            },
            Op::DeleteBlock {
                id: x,
                expected_version: None,
            },
        ],
        &meta("me", "nest y under x then delete x"),
    )?;

    b.apply_ops(
        &[Op::MoveBlock {
            id: x,
            page_id: p,
            parent_id: Some(y),
            order_key: "a0".to_string(),
            expected_version: None,
        }],
        &meta("me", "move x under y"),
    )?;

    push_and_rebase(&mut a, &mut b, &mut seq)?;

    assert!(b.get_block(x)?.expect("x").deleted_at.is_some());
    assert!(b.get_block(y)?.expect("y").deleted_at.is_some());
    let conflicts = b.sync_conflicts()?;
    assert_eq!(conflicts.len(), 1);
    assert_eq!(conflicts[0].kind, "move_cycle");
    assert_eq!(conflicts[0].entity_id, x);
    Ok(())
}

#[test]
fn pending_create_page_and_insert_block_rebase_cleanly_without_tombstones() -> Result<()> {
    let (mut a, mut b) = new_pair()?;
    let mut seq = 0;
    let existing = Id::new();
    a.apply_ops(
        &[Op::CreatePage {
            id: existing,
            title: "Existing".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &meta("me", "init"),
    )?;
    sync_from_a_to_b(&mut a, &mut b, &mut seq)?;

    let remote_blk = Id::new();
    a.apply_ops(
        &[Op::InsertBlock {
            id: remote_blk,
            page_id: existing,
            parent_id: None,
            order_key: "a0".to_string(),
            content: "remote".to_string(),
        }],
        &meta("me", "remote"),
    )?;

    let local_page = Id::new();
    let local_blk = Id::new();
    let cursor_before = b.change_cursor()?;
    b.apply_ops(
        &[
            Op::CreatePage {
                id: local_page,
                title: "Local Page".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: local_blk,
                page_id: local_page,
                parent_id: None,
                order_key: "a0".to_string(),
                content: "local text".to_string(),
            },
        ],
        &meta("me", "local create"),
    )?;
    let version_before = b.get_block(local_blk)?.expect("blk").version;

    push_and_rebase(&mut a, &mut b, &mut seq)?;

    let p_row = b.get_page(local_page)?.expect("local page");
    assert!(p_row.deleted_at.is_none());
    let b_row = b.get_block(local_blk)?.expect("local blk");
    assert!(b_row.deleted_at.is_none());
    assert_eq!(b_row.version, version_before);

    let changes = b.changes_after(cursor_before)?;
    assert!(changes.reload_all);
    assert_eq!(changes.cursor.rebase_epoch, 1);
    Ok(())
}

#[test]
fn colliding_create_page_remaps_later_rename_favorite_and_insert() -> Result<()> {
    let (mut a, mut b) = new_pair()?;
    let mut seq = 0;

    let remote_page = Id::new();
    a.apply_ops(
        &[Op::CreatePage {
            id: remote_page,
            title: "Roadmap".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &meta("me", "remote create"),
    )?;

    let local_page = Id::new();
    let local_blk = Id::new();
    b.apply_ops(
        &[
            Op::CreatePage {
                id: local_page,
                title: "Roadmap".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: local_blk,
                page_id: local_page,
                parent_id: None,
                order_key: "a0".to_string(),
                content: format!("Link [[{local_page}]]"),
            },
        ],
        &meta("me", "local create"),
    )?;
    b.apply_ops(
        &[
            Op::RenamePage {
                id: local_page,
                title: "Roadmap Q4".to_string(),
                expected_version: None,
            },
            Op::SetPageFavorite {
                id: local_page,
                favorite: true,
            },
        ],
        &meta("me", "rename and fav"),
    )?;

    push_and_rebase(&mut a, &mut b, &mut seq)?;

    assert!(b.get_page(local_page)?.is_none());
    let rp = b.get_page(remote_page)?.expect("remote page");
    assert_eq!(rp.title, "Roadmap Q4");
    assert!(rp.favorite);
    let blk = b.get_block(local_blk)?.expect("blk");
    assert_eq!(blk.page_id, remote_page);
    assert_eq!(blk.content, format!("Link [[{remote_page}]]"));
    Ok(())
}

#[test]
fn view_log_survives_rebase_and_mixed_pull_with_own_view_commits() -> Result<()> {
    let (mut a, mut b) = new_pair()?;
    let mut seq = 0;
    let p = Id::new();
    let blk = Id::new();
    a.apply_ops(
        &[
            Op::CreatePage {
                id: p,
                title: "ViewPage".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: blk,
                page_id: p,
                parent_id: None,
                order_key: "a0".to_string(),
                content: "hi".to_string(),
            },
        ],
        &meta("me", "init"),
    )?;
    sync_from_a_to_b(&mut a, &mut b, &mut seq)?;

    b.apply_ops(
        &[Op::SetCollapsed {
            id: blk,
            collapsed: true,
        }],
        &meta("me", "collapse"),
    )?;
    let view_entry = b.pending_entries(10)?;
    assert_eq!(view_entry.len(), 1);
    let view_id = view_entry[0].id();

    let foreign_blk = Id::new();
    a.apply_ops(
        &[Op::InsertBlock {
            id: foreign_blk,
            page_id: p,
            parent_id: None,
            order_key: "a1".to_string(),
            content: "foreign".to_string(),
        }],
        &meta("me", "foreign"),
    )?;
    let foreign_entry = a.pending_entries(10)?;

    let mixed_batch = vec![
        (seq + 1, view_entry[0].clone()),
        (seq + 2, foreign_entry[0].clone()),
    ];
    let res = b.apply_remote(seq, &mixed_batch, [9u8; 32])?;
    assert!(matches!(
        res,
        ApplyRemoteOutcome::Applied {
            pulled_seq: 3,
            rebased: true
        }
    ));
    assert!(!b.has_pending_entries()?);
    assert!(b.get_block(blk)?.expect("blk").collapsed);
    assert_eq!(b.get_block(foreign_blk)?.expect("fb").content, "foreign");

    b.apply_ops(
        &[Op::SetCollapsed {
            id: foreign_blk,
            collapsed: true,
        }],
        &meta("me", "collapse 2"),
    )?;
    let pending_v2_id = b.pending_entries(10)?[0].id();
    assert_ne!(pending_v2_id, view_id);

    a.apply_remote(seq, &mixed_batch, [9u8; 32])?;
    seq += 2;
    let foreign_blk2 = Id::new();
    a.apply_ops(
        &[Op::InsertBlock {
            id: foreign_blk2,
            page_id: p,
            parent_id: None,
            order_key: "a2".to_string(),
            content: "foreign 2".to_string(),
        }],
        &meta("me", "foreign 2"),
    )?;
    let f2 = a.pending_entries(10)?;
    b.apply_remote(seq, &[(seq + 1, f2[0].clone())], [10u8; 32])?;
    let still_pending = b.pending_entries(10)?;
    assert_eq!(still_pending.len(), 1);
    assert_eq!(still_pending[0].id(), pending_v2_id);
    b.check_invariants()?;
    Ok(())
}

#[test]
fn rehomed_edit_coalesces_and_falls_back_to_journal_page() -> Result<()> {
    let (mut a, mut b) = new_pair()?;
    let mut seq = 0;
    let p = Id::new();
    let blk = Id::new();
    a.apply_ops(
        &[
            Op::CreatePage {
                id: p,
                title: "Blocked".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: blk,
                page_id: p,
                parent_id: None,
                order_key: "a0".to_string(),
                content: "orig".to_string(),
            },
        ],
        &meta("me", "init"),
    )?;
    sync_from_a_to_b(&mut a, &mut b, &mut seq)?;

    let replacement = Id::new();
    a.apply_ops(
        &[
            Op::DeletePage {
                id: p,
                expected_version: None,
            },
            Op::CreatePage {
                id: replacement,
                title: "Blocked".to_string(),
                journal_day: None,
                document_mode: false,
            },
        ],
        &meta("me", "delete and recreate"),
    )?;

    b.apply_ops(
        &[Op::UpdateBlock {
            id: blk,
            content: "first local".to_string(),
            expected_version: None,
        }],
        &meta("me", "local 1"),
    )?;
    b.apply_ops(
        &[Op::UpdateBlock {
            id: blk,
            content: "second local".to_string(),
            expected_version: None,
        }],
        &meta("me", "local 2"),
    )?;

    push_and_rebase(&mut a, &mut b, &mut seq)?;

    let conflicts = b.sync_conflicts()?;
    assert_eq!(conflicts.len(), 1);
    assert_eq!(conflicts[0].kind, "rehomed");
    let copy_id = conflicts[0].copy_id.expect("copy_id");
    let copy = b.get_block(copy_id)?.expect("rehomed block");
    assert_eq!(copy.page_id, replacement);
    assert_eq!(
        copy.content,
        format!("second local\nconflict-of:: (({blk}))")
    );

    let ghost_page = Id::new();
    let rehomed_id = Id::new();
    let path = std::env::temp_dir().join(format!("pith-rehome-journal-{}.db", Id::new()));
    let res = (|| -> Result<()> {
        let mut g = Store::open(&path)?;
        let mut h = Store::open_in_memory()?;
        let gid = Id::new();
        g.enable_sync(gid, Id::new())?;
        h.enable_sync(gid, Id::new())?;
        let mut s = 0;
        let p0 = Id::new();
        h.apply_ops(
            &[Op::CreatePage {
                id: p0,
                title: "Start".to_string(),
                journal_day: None,
                document_mode: false,
            }],
            &meta("me", "start"),
        )?;
        sync_from_a_to_b(&mut h, &mut g, &mut s)?;
        h.apply_ops(
            &[Op::RenamePage {
                id: p0,
                title: "Start 2".to_string(),
                expected_version: None,
            }],
            &meta("me", "rename"),
        )?;
        g.apply_ops(
            &[Op::InsertBlock {
                id: rehomed_id,
                page_id: p0,
                parent_id: None,
                order_key: "a0".to_string(),
                content: "rescued into journal".to_string(),
            }],
            &meta("me", "pending"),
        )?;
        let raw = Connection::open(&path)?;
        let bogus_insert = serde_json::to_string(&Op::InsertBlock {
            id: rehomed_id,
            page_id: ghost_page,
            parent_id: None,
            order_key: "a0".to_string(),
            content: "rescued into journal".to_string(),
        })?;
        raw.execute(
            "UPDATE ops SET forward = ?1 WHERE txn_id = (SELECT id FROM txns ORDER BY seq DESC LIMIT 1)",
            params![bogus_insert],
        )?;
        raw.execute(
            "UPDATE txns SET ts = 1764547200000 WHERE seq = (SELECT MAX(seq) FROM txns)",
            [],
        )?;
        drop(raw);

        push_and_rebase(&mut h, &mut g, &mut s)?;
        let rescued = g.get_block(rehomed_id)?.expect("rescued block");
        assert_eq!(rescued.content, "rescued into journal");
        let journal = g.get_page(rescued.page_id)?.expect("journal page");
        assert_eq!(journal.title, "2025-12-01");
        assert_eq!(journal.journal_day, Some(20251201));
        assert_eq!(
            h.get_block(rehomed_id)?.expect("rescued on h").content,
            "rescued into journal"
        );
        Ok(())
    })();
    for suffix in ["", "-wal", "-shm"] {
        let _ = std::fs::remove_file(format!("{}{suffix}", path.display()));
    }
    res
}

#[test]
fn remaining_rule_table_rows_converge_with_expected_conflicts() -> Result<()> {
    let (mut a, mut b) = new_pair()?;
    let mut seq = 0;
    let p1 = Id::new();
    let p2 = Id::new();
    let p3 = Id::new();
    let parent = Id::new();
    let child = Id::new();
    let moved_blk = Id::new();
    a.apply_ops(
        &[
            Op::CreatePage {
                id: p1,
                title: "One".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::CreatePage {
                id: p2,
                title: "Two".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::CreatePage {
                id: p3,
                title: "Three".to_string(),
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
            Op::InsertBlock {
                id: moved_blk,
                page_id: p1,
                parent_id: None,
                order_key: "a1".to_string(),
                content: "mover".to_string(),
            },
        ],
        &meta("me", "init"),
    )?;
    sync_from_a_to_b(&mut a, &mut b, &mut seq)?;

    a.apply_ops(
        &[
            Op::MoveBlock {
                id: parent,
                page_id: p2,
                parent_id: None,
                order_key: "a0".to_string(),
                expected_version: None,
            },
            Op::UpdateBlock {
                id: child,
                content: "child edited remotely".to_string(),
                expected_version: None,
            },
            Op::RenamePage {
                id: p3,
                title: "Taken".to_string(),
                expected_version: None,
            },
        ],
        &meta("me", "remote changes"),
    )?;

    let new_under_moved_parent = Id::new();
    b.apply_ops(
        &[
            Op::InsertBlock {
                id: new_under_moved_parent,
                page_id: p1,
                parent_id: Some(parent),
                order_key: "a1".to_string(),
                content: "follows moved parent".to_string(),
            },
            Op::DeleteBlock {
                id: parent,
                expected_version: None,
            },
            Op::DeletePage {
                id: p2,
                expected_version: None,
            },
            Op::RenamePage {
                id: p1,
                title: "Taken".to_string(),
                expected_version: None,
            },
            Op::MoveBlock {
                id: moved_blk,
                page_id: p1,
                parent_id: None,
                order_key: "a5".to_string(),
                expected_version: None,
            },
        ],
        &meta("me", "local ops"),
    )?;

    push_and_rebase(&mut a, &mut b, &mut seq)?;

    assert_eq!(
        b.get_block(new_under_moved_parent)?.expect("new").page_id,
        p2
    );
    assert!(b.get_block(parent)?.expect("parent").deleted_at.is_none());
    assert!(b.get_page(p2)?.expect("p2").deleted_at.is_none());
    assert_eq!(b.get_page(p1)?.expect("p1").title, "Taken (2)");

    let kinds: Vec<String> = b.sync_conflicts()?.into_iter().map(|c| c.kind).collect();
    assert_eq!(kinds, vec!["delete_edit", "delete_edit", "title_taken"]);
    Ok(())
}

#[test]
fn internal_error_mid_rebase_rolls_back_entire_transaction() -> Result<()> {
    let path = std::env::temp_dir().join(format!("pith-rebase-rollback-{}.db", Id::new()));
    let res = (|| -> Result<()> {
        let mut a = Store::open_in_memory()?;
        let mut b = Store::open(&path)?;
        let gid = Id::new();
        a.enable_sync(gid, Id::new())?;
        b.enable_sync(gid, Id::new())?;
        let mut seq = 0;

        let p = Id::new();
        let blk = Id::new();
        a.apply_ops(
            &[
                Op::CreatePage {
                    id: p,
                    title: "Rollback".to_string(),
                    journal_day: None,
                    document_mode: false,
                },
                Op::InsertBlock {
                    id: blk,
                    page_id: p,
                    parent_id: None,
                    order_key: "a0".to_string(),
                    content: "v1".to_string(),
                },
            ],
            &meta("me", "init"),
        )?;
        sync_from_a_to_b(&mut a, &mut b, &mut seq)?;

        a.apply_ops(
            &[Op::UpdateBlock {
                id: blk,
                content: "remote v2".to_string(),
                expected_version: None,
            }],
            &meta("me", "remote"),
        )?;
        b.apply_ops(
            &[Op::UpdateBlock {
                id: blk,
                content: "local v2".to_string(),
                expected_version: None,
            }],
            &meta("me", "local"),
        )?;

        let before_canonical = b.canonical_state_bytes()?;
        let before_state = b.sync_state()?.expect("state");

        let raw = Connection::open(&path)?;
        raw.execute_batch(
            "CREATE TRIGGER fail_rebase_insert
             BEFORE INSERT ON sync_conflicts
             BEGIN
                 SELECT RAISE(ABORT, 'injected sqlite error');
             END;",
        )?;
        drop(raw);

        let remote_pending = a.pending_entries(10)?;
        let err = b.apply_remote(seq, &[(seq + 1, remote_pending[0].clone())], [55u8; 32]);
        assert!(err.is_err());

        assert_eq!(b.canonical_state_bytes()?, before_canonical);
        assert_eq!(b.sync_state()?.expect("state"), before_state);
        assert_eq!(b.get_block(blk)?.expect("blk").content, "local v2");
        assert_eq!(b.pending_entries(10)?.len(), 1);
        Ok(())
    })();
    for suffix in ["", "-wal", "-shm"] {
        let _ = std::fs::remove_file(format!("{}{suffix}", path.display()));
    }
    res
}
