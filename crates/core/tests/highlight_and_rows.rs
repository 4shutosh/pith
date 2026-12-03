use anyhow::{Context, Result};
use pith_core::parser::{Highlight, HighlightKind, highlight_ranges};
use pith_core::{Id, Op, Origin, Store, TxMeta, order};

fn h(start: usize, len: usize, kind: HighlightKind) -> Highlight {
    Highlight { start, len, kind }
}

#[test]
fn links_split_into_dim_brackets_and_a_title() {
    assert_eq!(
        highlight_ranges("Read [[Atomic Habits]] now"),
        vec![
            h(5, 2, HighlightKind::Bracket),
            h(7, 13, HighlightKind::Link),
            h(20, 2, HighlightKind::Bracket),
        ]
    );
}

#[test]
fn tags_code_and_block_refs_are_highlighted_with_scalar_offsets() {
    assert_eq!(
        highlight_ranges("👍 #café `x` ((0190a6f0-0000-7000-8000-000000000001))"),
        vec![
            h(2, 5, HighlightKind::Tag),
            h(8, 3, HighlightKind::Code),
            h(12, 40, HighlightKind::BlockRef),
        ]
    );
}

#[test]
fn plain_text_has_no_highlights() {
    assert_eq!(highlight_ranges("just words"), Vec::<Highlight>::new());
}

#[test]
fn block_row_matches_the_row_in_the_page_window() -> Result<()> {
    let mut store = Store::open_in_memory()?;
    let page = Id::new();
    let parent = Id::new();
    let child = Id::new();
    store.apply_ops(
        &[
            Op::CreatePage {
                id: page,
                title: "P".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: parent,
                page_id: page,
                parent_id: None,
                order_key: order::between(None, None)?,
                content: "Parent".to_string(),
            },
            Op::InsertBlock {
                id: child,
                page_id: page,
                parent_id: Some(parent),
                order_key: order::between(None, None)?,
                content: "Child [[Linked]]".to_string(),
            },
        ],
        &TxMeta::new(Origin::User, "me", "seed"),
    )?;

    let window = store.read_page_window(page, 0, 10)?;
    assert_eq!(store.block_row(parent)?.context("parent")?, window.rows[0]);
    assert_eq!(store.block_row(child)?.context("child")?, window.rows[1]);
    assert_eq!(window.rows[1].depth, 1);
    assert!(window.rows[0].has_children);

    store.apply_ops(
        &[Op::DeleteBlock {
            id: child,
            expected_version: None,
        }],
        &TxMeta::new(Origin::User, "me", "delete"),
    )?;
    assert!(store.block_row(child)?.is_none());
    Ok(())
}

#[test]
fn block_rows_from_matches_read_block_window_depths_and_filters_outside_root() -> Result<()> {
    let mut store = Store::open_in_memory()?;
    let page = Id::new();
    let outer = Id::new();
    let zoomed = Id::new();
    let child = Id::new();
    let grandchild = Id::new();
    let outside = Id::new();
    let k1 = order::between(None, None)?;
    let k2 = order::between(Some(&k1), None)?;
    store.apply_ops(
        &[
            Op::CreatePage {
                id: page,
                title: "P".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: outer,
                page_id: page,
                parent_id: None,
                order_key: k1.clone(),
                content: "Outer".to_string(),
            },
            Op::InsertBlock {
                id: outside,
                page_id: page,
                parent_id: None,
                order_key: k2,
                content: "Outside".to_string(),
            },
            Op::InsertBlock {
                id: zoomed,
                page_id: page,
                parent_id: Some(outer),
                order_key: k1.clone(),
                content: "Zoomed".to_string(),
            },
            Op::InsertBlock {
                id: child,
                page_id: page,
                parent_id: Some(zoomed),
                order_key: k1.clone(),
                content: "Child".to_string(),
            },
            Op::InsertBlock {
                id: grandchild,
                page_id: page,
                parent_id: Some(child),
                order_key: k1,
                content: "Grandchild".to_string(),
            },
        ],
        &TxMeta::new(Origin::User, "me", "seed"),
    )?;

    let window = store.read_block_window(zoomed, 0, 10)?;
    let rows = store.block_rows_from(&[zoomed, child, grandchild, outer, outside], Some(zoomed))?;
    assert_eq!(rows, window.rows);
    assert_eq!(
        rows.iter().map(|r| r.depth).collect::<Vec<_>>(),
        vec![0, 1, 2]
    );
    assert!(store.block_row_from(outer, Some(zoomed))?.is_none());
    assert!(store.block_row_from(outside, Some(zoomed))?.is_none());
    Ok(())
}

#[test]
fn zooming_into_a_collapsed_block_shows_its_children_and_keeps_deeper_folds() -> Result<()> {
    let mut store = Store::open_in_memory()?;
    let page = Id::new();
    let root = Id::new();
    let child = Id::new();
    let folded_child = Id::new();
    let hidden = Id::new();
    let k1 = order::between(None, None)?;
    let k2 = order::between(Some(&k1), None)?;
    let insert = |id, parent_id, order_key: &str, content: &str| Op::InsertBlock {
        id,
        page_id: page,
        parent_id,
        order_key: order_key.to_string(),
        content: content.to_string(),
    };
    store.apply_ops(
        &[
            Op::CreatePage {
                id: page,
                title: "P".to_string(),
                journal_day: None,
                document_mode: false,
            },
            insert(root, None, &k1, "Root"),
            insert(child, Some(root), &k1, "Child"),
            insert(folded_child, Some(root), &k2, "Folded"),
            insert(hidden, Some(folded_child), &k1, "Hidden"),
            Op::SetCollapsed {
                id: root,
                collapsed: true,
            },
            Op::SetCollapsed {
                id: folded_child,
                collapsed: true,
            },
        ],
        &TxMeta::new(Origin::User, "me", "seed"),
    )?;

    let page_rows = store.read_page_window(page, 0, 10)?.rows;
    assert_eq!(
        page_rows.iter().map(|r| r.id).collect::<Vec<_>>(),
        vec![root]
    );

    let zoomed = store.read_block_window(root, 0, 10)?;
    assert_eq!(
        zoomed
            .rows
            .iter()
            .map(|r| (r.id, r.depth, r.collapsed))
            .collect::<Vec<_>>(),
        vec![(root, 0, false), (child, 1, false), (folded_child, 1, true)]
    );
    assert_eq!(zoomed.total_visible, 3);

    let patched = store.block_rows_from(&[root, folded_child], Some(root))?;
    assert_eq!(
        patched
            .iter()
            .map(|r| (r.id, r.collapsed))
            .collect::<Vec<_>>(),
        vec![(root, false), (folded_child, true)]
    );
    assert!(store.get_block(root)?.expect("root exists").collapsed);
    Ok(())
}
