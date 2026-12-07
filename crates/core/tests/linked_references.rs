use anyhow::Result;
use pith_core::{Id, Op, Origin, Store, TxMeta};

fn meta(summary: &str) -> TxMeta {
    TxMeta {
        origin: Origin::User,
        actor: "me".to_string(),
        session: None,
        summary: summary.to_string(),
        undo_group: None,
    }
}

#[test]
fn linked_references_sort_journals_newest_first_then_pages_alphabetically() -> Result<()> {
    let mut store = Store::open_in_memory()?;
    let target = Id::new();
    let j_old = Id::new();
    let j_new = Id::new();
    let p_zeta = Id::new();
    let p_alpha = Id::new();
    let b_old = Id::new();
    let b_new = Id::new();
    let b_zeta = Id::new();
    let b_alpha = Id::new();

    store.apply_ops(
        &[
            Op::CreatePage {
                id: target,
                title: "runable".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::CreatePage {
                id: j_old,
                title: "2026-06-30".to_string(),
                journal_day: Some(20260630),
                document_mode: false,
            },
            Op::CreatePage {
                id: j_new,
                title: "2026-11-17".to_string(),
                journal_day: Some(20261117),
                document_mode: false,
            },
            Op::CreatePage {
                id: p_zeta,
                title: "Zeta".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::CreatePage {
                id: p_alpha,
                title: "Alpha".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: b_old,
                page_id: j_old,
                parent_id: None,
                order_key: "a0".to_string(),
                content: format!("Day 1 of [[{target}]]"),
            },
            Op::InsertBlock {
                id: b_new,
                page_id: j_new,
                parent_id: None,
                order_key: "a0".to_string(),
                content: format!("[[{target}]]"),
            },
            Op::InsertBlock {
                id: b_zeta,
                page_id: p_zeta,
                parent_id: None,
                order_key: "a0".to_string(),
                content: format!("See [[{target}]]"),
            },
            Op::InsertBlock {
                id: b_alpha,
                page_id: p_alpha,
                parent_id: None,
                order_key: "a0".to_string(),
                content: format!("Notes on [[{target}]]"),
            },
        ],
        &meta("seed"),
    )?;

    let groups = store.linked_references(target)?;
    let titles: Vec<&str> = groups.iter().map(|g| g.page_title.as_str()).collect();
    assert_eq!(titles, vec!["2026-11-17", "2026-06-30", "Alpha", "Zeta"]);
    let journal_days: Vec<Option<i32>> = groups.iter().map(|g| g.journal_day).collect();
    assert_eq!(
        journal_days,
        vec![Some(20261117), Some(20260630), None, None]
    );
    Ok(())
}

#[test]
fn linked_references_include_visible_subtree_and_respect_collapsed_nodes() -> Result<()> {
    let mut store = Store::open_in_memory()?;
    let target = Id::new();
    let journal = Id::new();
    let root = Id::new();
    let child_a = Id::new();
    let grandchild_hidden = Id::new();
    let child_b = Id::new();
    let grandchild_visible = Id::new();

    store.apply_ops(
        &[
            Op::CreatePage {
                id: target,
                title: "runable".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::CreatePage {
                id: journal,
                title: "2026-11-17".to_string(),
                journal_day: Some(20261117),
                document_mode: false,
            },
            Op::InsertBlock {
                id: root,
                page_id: journal,
                parent_id: None,
                order_key: "a0".to_string(),
                content: format!("[[{target}]]"),
            },
            Op::InsertBlock {
                id: child_a,
                page_id: journal,
                parent_id: Some(root),
                order_key: "a0".to_string(),
                content: "Aryan".to_string(),
            },
            Op::InsertBlock {
                id: grandchild_hidden,
                page_id: journal,
                parent_id: Some(child_a),
                order_key: "a0".to_string(),
                content: "Hidden detail".to_string(),
            },
            Op::SetCollapsed {
                id: child_a,
                collapsed: true,
            },
            Op::InsertBlock {
                id: child_b,
                page_id: journal,
                parent_id: Some(root),
                order_key: "a1".to_string(),
                content: "TODO V3 mobile app".to_string(),
            },
            Op::InsertBlock {
                id: grandchild_visible,
                page_id: journal,
                parent_id: Some(child_b),
                order_key: "a0".to_string(),
                content: "Visible detail".to_string(),
            },
        ],
        &meta("seed subtree"),
    )?;

    let groups = store.linked_references(target)?;
    assert_eq!(groups.len(), 1);
    assert_eq!(groups[0].items.len(), 1);
    let item = &groups[0].items[0];
    assert_eq!(item.block_id, root);
    assert!(item.ancestors.is_empty());

    let ids_and_depths: Vec<(Id, u32, bool, bool)> = item
        .rows
        .iter()
        .map(|r| (r.id, r.depth, r.has_children, r.collapsed))
        .collect();
    assert_eq!(
        ids_and_depths,
        vec![
            (root, 0, true, false),
            (child_a, 1, true, true),
            (child_b, 1, true, false),
            (grandchild_visible, 2, false, false),
        ]
    );
    Ok(())
}

#[test]
fn linked_references_provide_ancestors_even_under_collapsed_parent_and_deduplicate_nested_matches()
-> Result<()> {
    let mut store = Store::open_in_memory()?;
    let target = Id::new();
    let page = Id::new();
    let outer = Id::new();
    let inner = Id::new();
    let matched = Id::new();
    let nested_match = Id::new();
    let sibling_match = Id::new();

    store.apply_ops(
        &[
            Op::CreatePage {
                id: target,
                title: "runable".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::CreatePage {
                id: page,
                title: "Meetings".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: outer,
                page_id: page,
                parent_id: None,
                order_key: "a0".to_string(),
                content: "Weekly sync".to_string(),
            },
            Op::SetCollapsed {
                id: outer,
                collapsed: true,
            },
            Op::InsertBlock {
                id: inner,
                page_id: page,
                parent_id: Some(outer),
                order_key: "a0".to_string(),
                content: "Product updates".to_string(),
            },
            Op::InsertBlock {
                id: matched,
                page_id: page,
                parent_id: Some(inner),
                order_key: "a0".to_string(),
                content: format!("[[{target}]] launch"),
            },
            Op::InsertBlock {
                id: nested_match,
                page_id: page,
                parent_id: Some(matched),
                order_key: "a0".to_string(),
                content: format!("Follow-up on [[{target}]]"),
            },
            Op::InsertBlock {
                id: sibling_match,
                page_id: page,
                parent_id: None,
                order_key: "a1".to_string(),
                content: format!("[[{target}]] retrospective"),
            },
        ],
        &meta("seed nested"),
    )?;

    let groups = store.linked_references(target)?;
    assert_eq!(groups.len(), 1);
    let items = &groups[0].items;
    assert_eq!(items.len(), 2);

    assert_eq!(items[0].block_id, matched);
    let crumb_labels: Vec<&str> = items[0]
        .ancestors
        .iter()
        .map(|c| c.label.as_str())
        .collect();
    assert_eq!(crumb_labels, vec!["Weekly sync", "Product updates"]);
    let crumb_ids: Vec<Option<Id>> = items[0].ancestors.iter().map(|c| c.block_id).collect();
    assert_eq!(crumb_ids, vec![Some(outer), Some(inner)]);
    let first_row_ids: Vec<Id> = items[0].rows.iter().map(|r| r.id).collect();
    assert_eq!(first_row_ids, vec![matched, nested_match]);

    assert_eq!(items[1].block_id, sibling_match);
    assert!(items[1].ancestors.is_empty());
    let second_row_ids: Vec<Id> = items[1].rows.iter().map(|r| r.id).collect();
    assert_eq!(second_row_ids, vec![sibling_match]);
    Ok(())
}

#[test]
fn page_reference_visibility_view_ops_persist_per_page_emit_changes_and_roundtrip_snapshot()
-> Result<()> {
    let mut store = Store::open_in_memory()?;
    let page_a = Id::new();
    let page_b = Id::new();
    store.apply_ops(
        &[
            Op::CreatePage {
                id: page_a,
                title: "Page A".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::CreatePage {
                id: page_b,
                title: "Page B".to_string(),
                journal_day: None,
                document_mode: false,
            },
        ],
        &meta("seed"),
    )?;

    let initial_a = store.get_page(page_a)?.expect("page a");
    assert!(initial_a.show_linked_refs);
    assert!(initial_a.show_unlinked_refs);
    let cursor = store.change_cursor()?;

    store.apply_ops(
        &[
            Op::SetPageShowLinkedRefs {
                id: page_a,
                show: false,
            },
            Op::SetPageShowUnlinkedRefs {
                id: page_a,
                show: false,
            },
        ],
        &meta("hide refs"),
    )?;

    let updated_a = store.get_page(page_a)?.expect("page a");
    let untouched_b = store.get_page(page_b)?.expect("page b");
    assert!(!updated_a.show_linked_refs);
    assert!(!updated_a.show_unlinked_refs);
    assert_eq!(updated_a.version, initial_a.version);
    assert!(untouched_b.show_linked_refs);
    assert!(untouched_b.show_unlinked_refs);

    let changes = store.changes_after(cursor)?;
    assert_eq!(changes.pages, vec![page_a]);

    store.enable_sync(Id::new(), Id::new())?;
    let mut snap = Vec::new();
    store.write_snapshot(&mut snap)?;
    let mut restored = Store::open_in_memory()?;
    restored.load_snapshot(snap.as_slice(), Id::new())?;
    assert_eq!(
        store.canonical_state_bytes()?,
        restored.canonical_state_bytes()?
    );
    let restored_a = restored.get_page(page_a)?.expect("restored page a");
    let restored_b = restored.get_page(page_b)?.expect("restored page b");
    assert!(!restored_a.show_linked_refs);
    assert!(!restored_a.show_unlinked_refs);
    assert!(restored_b.show_linked_refs);
    assert!(restored_b.show_unlinked_refs);

    store.apply_ops(
        &[
            Op::SetPageShowLinkedRefs {
                id: page_a,
                show: true,
            },
            Op::SetPageShowUnlinkedRefs {
                id: page_a,
                show: true,
            },
        ],
        &meta("show refs"),
    )?;
    let shown_a = store.get_page(page_a)?.expect("page a");
    assert!(shown_a.show_linked_refs);
    assert!(shown_a.show_unlinked_refs);
    Ok(())
}
