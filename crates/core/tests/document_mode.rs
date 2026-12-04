use pith_core::display::RunStyle;
use pith_core::document::{
    DocumentDiagram, DocumentLine, DocumentRun, DocumentTable, LineKind, document_list_indent,
    document_newline, document_table_insertion, split_markdown_blocks,
};
use pith_core::parser::ColumnAlign;
use pith_core::{BlockKind, Error, Id, Op, Origin, Store, TxMeta};

fn meta(summary: &str) -> TxMeta {
    TxMeta::new(Origin::User, "me", summary)
}

fn meta_group(summary: &str, group: &str) -> TxMeta {
    TxMeta::new(Origin::User, "me", summary).with_undo_group(group)
}

fn create_doc_page(store: &mut Store, title: &str) -> Id {
    let id = Id::new();
    store
        .apply_ops(
            &[Op::CreatePage {
                id,
                title: title.to_string(),
                journal_day: None,
                document_mode: true,
            }],
            &meta("create doc"),
        )
        .expect("create doc page");
    id
}

fn create_outline_page(store: &mut Store, title: &str) -> Id {
    let id = Id::new();
    store
        .apply_ops(
            &[Op::CreatePage {
                id,
                title: title.to_string(),
                journal_day: None,
                document_mode: false,
            }],
            &meta("create outline"),
        )
        .expect("create outline page");
    id
}

#[test]
fn set_page_document_mode_apply_and_inverse_restores_state() {
    let mut store = Store::open_in_memory().expect("open");
    let page_id = create_outline_page(&mut store, "Notes");
    let before = store.live_snapshot().expect("before");
    let cursor = store.change_cursor().expect("cursor");

    let res = store
        .apply_ops(
            &[Op::SetPageDocumentMode {
                id: page_id,
                document_mode: true,
            }],
            &meta("convert to document"),
        )
        .expect("apply");
    assert!(
        store
            .get_page(page_id)
            .expect("get")
            .expect("some")
            .document_mode
    );
    assert_eq!(
        res.inverse_ops,
        vec![Op::SetPageDocumentMode {
            id: page_id,
            document_mode: false,
        }]
    );

    let changes = store.changes_after(cursor).expect("changes");
    assert_eq!(changes.pages, vec![page_id]);
    assert_eq!(changes.restructured_pages, vec![page_id]);

    store
        .apply_ops(&res.inverse_ops, &meta("invert"))
        .expect("apply inverse");
    let after = store.live_snapshot().expect("after");
    assert_eq!(before, after);
}

#[test]
fn journal_cannot_be_created_or_converted_to_document() {
    let mut store = Store::open_in_memory().expect("open");
    let bad_id = Id::new();
    let err = store
        .apply_ops(
            &[Op::CreatePage {
                id: bad_id,
                title: "2026-11-30".to_string(),
                journal_day: Some(20261130),
                document_mode: true,
            }],
            &meta("bad journal"),
        )
        .expect_err("must reject journal document");
    assert!(matches!(err, Error::JournalCannotBeDocument(id) if id == bad_id));

    let journal_id = Id::new();
    store
        .apply_ops(
            &[Op::CreatePage {
                id: journal_id,
                title: "2026-11-30".to_string(),
                journal_day: Some(20261130),
                document_mode: false,
            }],
            &meta("create journal"),
        )
        .expect("create journal");

    let err = store
        .set_page_document_mode(journal_id, true, &meta("convert journal"))
        .expect_err("must reject converting journal");
    assert!(matches!(err, Error::JournalCannotBeDocument(id) if id == journal_id));

    let op_err = store
        .apply_ops(
            &[Op::SetPageDocumentMode {
                id: journal_id,
                document_mode: true,
            }],
            &meta("raw op convert journal"),
        )
        .expect_err("raw op must reject converting journal");
    assert!(matches!(op_err, Error::JournalCannotBeDocument(id) if id == journal_id));
}

#[test]
fn editing_one_block_never_mangles_unrelated_blocks_and_emits_single_update_op() {
    let mut store = Store::open_in_memory().expect("open");
    let page_id = create_outline_page(&mut store, "EdgeCases");

    let b_blank = Id::new();
    let b_blank_child = Id::new();
    let b_indented_dash = Id::new();
    let b_parent = Id::new();
    let b_child_dash = Id::new();
    let b_child_blank = Id::new();
    let b_trailing_nl = Id::new();
    let b_trailing_nl_child = Id::new();
    let b_target = Id::new();

    store
        .apply_ops(
            &[
                Op::InsertBlock {
                    id: b_blank,
                    page_id,
                    parent_id: None,
                    order_key: "a".to_string(),
                    content: "para one\n\npara two".to_string(),
                },
                Op::InsertBlock {
                    id: b_blank_child,
                    page_id,
                    parent_id: Some(b_blank),
                    order_key: "a".to_string(),
                    content: "stays child".to_string(),
                },
                Op::InsertBlock {
                    id: b_indented_dash,
                    page_id,
                    parent_id: None,
                    order_key: "b".to_string(),
                    content: "intro\n  - nested".to_string(),
                },
                Op::InsertBlock {
                    id: b_parent,
                    page_id,
                    parent_id: None,
                    order_key: "c".to_string(),
                    content: "parent".to_string(),
                },
                Op::InsertBlock {
                    id: b_child_dash,
                    page_id,
                    parent_id: Some(b_parent),
                    order_key: "a".to_string(),
                    content: "line1\n- item".to_string(),
                },
                Op::InsertBlock {
                    id: b_child_blank,
                    page_id,
                    parent_id: Some(b_parent),
                    order_key: "b".to_string(),
                    content: "x\n\ny".to_string(),
                },
                Op::InsertBlock {
                    id: b_trailing_nl,
                    page_id,
                    parent_id: None,
                    order_key: "d".to_string(),
                    content: "P\n".to_string(),
                },
                Op::InsertBlock {
                    id: b_trailing_nl_child,
                    page_id,
                    parent_id: Some(b_trailing_nl),
                    order_key: "a".to_string(),
                    content: "c".to_string(),
                },
                Op::InsertBlock {
                    id: b_target,
                    page_id,
                    parent_id: None,
                    order_key: "e".to_string(),
                    content: "target".to_string(),
                },
            ],
            &meta("seed edge cases"),
        )
        .expect("seed");

    store
        .set_page_document_mode(page_id, true, &meta("to doc"))
        .expect("to doc");

    let doc = store.read_document(page_id).expect("read doc");
    let target_para = doc
        .paragraphs
        .iter()
        .find(|p| p.block_id == b_target)
        .expect("target para");
    let base = doc.base_paragraphs();

    let res = store
        .apply_document_edit(
            page_id,
            &base,
            target_para.end,
            target_para.end,
            "!",
            &meta("type bang"),
        )
        .expect("edit");

    assert_eq!(res.applied.applied_ops.len(), 1);
    assert_eq!(
        res.applied.applied_ops[0],
        Op::UpdateBlock {
            id: b_target,
            content: "target!".to_string(),
            expected_version: Some(1),
        }
    );

    store
        .set_page_document_mode(page_id, false, &meta("to outline"))
        .expect("to outline");

    assert_eq!(
        store.get_block(b_blank).expect("g").expect("s").content,
        "para one\n\npara two"
    );
    assert_eq!(
        store
            .get_block(b_blank_child)
            .expect("g")
            .expect("s")
            .parent_id,
        Some(b_blank)
    );
    assert_eq!(
        store
            .get_block(b_indented_dash)
            .expect("g")
            .expect("s")
            .content,
        "intro\n  - nested"
    );
    assert_eq!(
        store
            .get_block(b_child_dash)
            .expect("g")
            .expect("s")
            .content,
        "line1\n- item"
    );
    assert_eq!(
        store
            .get_block(b_child_dash)
            .expect("g")
            .expect("s")
            .parent_id,
        Some(b_parent)
    );
    assert_eq!(
        store
            .get_block(b_child_blank)
            .expect("g")
            .expect("s")
            .content,
        "x\n\ny"
    );
    assert_eq!(
        store
            .get_block(b_child_blank)
            .expect("g")
            .expect("s")
            .parent_id,
        Some(b_parent)
    );
    assert_eq!(
        store
            .get_block(b_trailing_nl)
            .expect("g")
            .expect("s")
            .content,
        "P\n"
    );
    assert_eq!(
        store
            .get_block(b_trailing_nl_child)
            .expect("g")
            .expect("s")
            .parent_id,
        Some(b_trailing_nl)
    );
    assert_eq!(
        store.get_block(b_target).expect("g").expect("s").content,
        "target!"
    );
    assert_eq!(store.list_live_blocks(page_id).expect("live").len(), 9);
}

#[test]
fn unclosed_fence_in_one_paragraph_never_swallows_following_blocks() {
    let mut store = Store::open_in_memory().expect("open");
    let page_id = create_doc_page(&mut store, "Fence");
    let other_id = create_outline_page(&mut store, "Refs");
    let a = Id::new();
    let b = Id::new();
    let c = Id::new();
    let d = Id::new();
    let r = Id::new();

    store
        .apply_ops(
            &[
                Op::InsertBlock {
                    id: a,
                    page_id,
                    parent_id: None,
                    order_key: "a".to_string(),
                    content: "A".to_string(),
                },
                Op::InsertBlock {
                    id: b,
                    page_id,
                    parent_id: None,
                    order_key: "b".to_string(),
                    content: "B".to_string(),
                },
                Op::InsertBlock {
                    id: c,
                    page_id,
                    parent_id: None,
                    order_key: "c".to_string(),
                    content: "C".to_string(),
                },
                Op::InsertBlock {
                    id: d,
                    page_id,
                    parent_id: None,
                    order_key: "d".to_string(),
                    content: "D".to_string(),
                },
                Op::InsertBlock {
                    id: r,
                    page_id: other_id,
                    parent_id: None,
                    order_key: "a".to_string(),
                    content: format!("Ref (({c}))"),
                },
            ],
            &meta("seed"),
        )
        .expect("seed");

    let doc = store.read_document(page_id).expect("read");
    let base = doc.base_paragraphs();
    let b_start = doc.paragraphs[1].start;

    let res = store
        .apply_document_edit(page_id, &base, b_start, b_start, "```", &meta("open fence"))
        .expect("edit");
    assert_eq!(res.applied.applied_ops.len(), 1);

    let after = store.read_document(page_id).expect("after");
    assert_eq!(after.paragraphs.len(), 4);
    assert_eq!(after.paragraphs[0].block_id, a);
    assert_eq!(after.paragraphs[1].block_id, b);
    assert_eq!(after.paragraphs[2].block_id, c);
    assert_eq!(after.paragraphs[3].block_id, d);
    assert_eq!(store.get_block(b).expect("b").expect("s").content, "```B");
    assert_eq!(store.get_block(c).expect("c").expect("s").content, "C");
    assert_eq!(store.get_block(d).expect("d").expect("s").content, "D");
    assert_eq!(store.backlinks(c).expect("backlinks").len(), 1);
}

#[test]
fn concurrent_edit_rejects_stale_same_paragraph_and_allows_disjoint_paragraph() {
    let mut store = Store::open_in_memory().expect("open");
    let page_id = create_doc_page(&mut store, "Concurrent");
    let p1 = Id::new();
    let p2 = Id::new();

    store
        .apply_ops(
            &[
                Op::InsertBlock {
                    id: p1,
                    page_id,
                    parent_id: None,
                    order_key: "a".to_string(),
                    content: "First".to_string(),
                },
                Op::InsertBlock {
                    id: p2,
                    page_id,
                    parent_id: None,
                    order_key: "b".to_string(),
                    content: "Second".to_string(),
                },
            ],
            &meta("seed"),
        )
        .expect("seed");

    let doc = store.read_document(page_id).expect("read");
    let stale_base = doc.base_paragraphs();

    store
        .apply_ops(
            &[Op::UpdateBlock {
                id: p2,
                content: "Second (agent)".to_string(),
                expected_version: Some(1),
            }],
            &TxMeta::new(Origin::Agent, "agent:claude", "agent edit"),
        )
        .expect("agent edit p2");

    store
        .apply_document_edit(
            page_id,
            &stale_base,
            stale_base[0].end,
            stale_base[0].end,
            " (user)",
            &meta("user edit p1"),
        )
        .expect("disjoint edit p1 succeeds");

    assert_eq!(
        store.get_block(p1).expect("p1").expect("s").content,
        "First (user)"
    );
    assert_eq!(
        store.get_block(p2).expect("p2").expect("s").content,
        "Second (agent)"
    );

    let err = store
        .apply_document_edit(
            page_id,
            &stale_base,
            stale_base[1].end,
            stale_base[1].end,
            " (stale)",
            &meta("stale edit p2"),
        )
        .expect_err("stale edit to p2 must fail");
    assert!(matches!(
        err,
        Error::VersionMismatch {
            id,
            expected: 1,
            actual: 2
        } if id == p2
    ));
    assert_eq!(
        store.get_block(p2).expect("p2").expect("s").content,
        "Second (agent)"
    );
}

#[test]
fn typing_split_typing_and_undo_three_times_restores_each_step() {
    let mut store = Store::open_in_memory().expect("open");
    let page_id = create_doc_page(&mut store, "UndoFlow");
    let p1 = Id::new();
    store
        .apply_ops(
            &[Op::InsertBlock {
                id: p1,
                page_id,
                parent_id: None,
                order_key: "a".to_string(),
                content: "Start".to_string(),
            }],
            &TxMeta::new(Origin::Agent, "setup", "seed"),
        )
        .expect("seed");

    let doc0 = store.read_document(page_id).expect("d0");
    store
        .apply_document_edit(
            page_id,
            &doc0.base_paragraphs(),
            5,
            5,
            " one",
            &meta_group("type", "g1"),
        )
        .expect("type 1a");
    let doc1a = store.read_document(page_id).expect("d1a");
    store
        .apply_document_edit(
            page_id,
            &doc1a.base_paragraphs(),
            9,
            9,
            " two",
            &meta_group("type", "g1"),
        )
        .expect("type 1b");

    let doc1 = store.read_document(page_id).expect("d1");
    assert_eq!(doc1.text, "Start one two");

    store
        .apply_document_edit(
            page_id,
            &doc1.base_paragraphs(),
            9,
            10,
            "\n\n",
            &meta_group("split", "g2"),
        )
        .expect("split");

    let doc2 = store.read_document(page_id).expect("d2");
    assert_eq!(doc2.text, "Start one\n\ntwo");
    assert_eq!(doc2.paragraphs.len(), 2);
    assert_eq!(doc2.paragraphs[0].block_id, p1);
    let p2 = doc2.paragraphs[1].block_id;

    store
        .apply_document_edit(
            page_id,
            &doc2.base_paragraphs(),
            doc2.paragraphs[1].end,
            doc2.paragraphs[1].end,
            " three",
            &meta_group("type", "g3"),
        )
        .expect("type 2");
    assert_eq!(
        store.read_document(page_id).expect("d3").text,
        "Start one\n\ntwo three"
    );

    store.undo_last(&meta("undo"), false).expect("undo 1");
    let u1 = store.read_document(page_id).expect("u1");
    assert_eq!(u1.text, "Start one\n\ntwo");
    assert_eq!(u1.paragraphs.len(), 2);
    assert_eq!(u1.paragraphs[0].block_id, p1);
    assert_eq!(u1.paragraphs[1].block_id, p2);

    store.undo_last(&meta("undo"), false).expect("undo 2");
    let u2 = store.read_document(page_id).expect("u2");
    assert_eq!(u2.text, "Start one two");
    assert_eq!(u2.paragraphs.len(), 1);
    assert_eq!(u2.paragraphs[0].block_id, p1);

    store.undo_last(&meta("undo"), false).expect("undo 3");
    let u3 = store.read_document(page_id).expect("u3");
    assert_eq!(u3.text, "Start");
    assert_eq!(u3.paragraphs.len(), 1);
    assert_eq!(u3.paragraphs[0].block_id, p1);
}

#[test]
fn outline_to_document_and_back_is_lossless_for_tree_collapsed_tasks_props_and_refs() {
    let mut store = Store::open_in_memory().expect("open");
    let page_id = create_outline_page(&mut store, "Spec");
    let target_id = create_outline_page(&mut store, "Roadmap");

    let b1 = Id::new();
    let b2 = Id::new();
    let b2a = Id::new();
    let b2b = Id::new();
    let b2b1 = Id::new();
    let b3 = Id::new();

    store
        .apply_ops(
            &[
                Op::InsertBlock {
                    id: b1,
                    page_id,
                    parent_id: None,
                    order_key: "a".to_string(),
                    content: "# Heading".to_string(),
                },
                Op::InsertBlock {
                    id: b2,
                    page_id,
                    parent_id: None,
                    order_key: "b".to_string(),
                    content: format!("Plan for [[{target_id}]]"),
                },
                Op::InsertBlock {
                    id: b2a,
                    page_id,
                    parent_id: Some(b2),
                    order_key: "a".to_string(),
                    content: "TODO Write core #work".to_string(),
                },
                Op::InsertBlock {
                    id: b2b,
                    page_id,
                    parent_id: Some(b2),
                    order_key: "b".to_string(),
                    content: "DONE Design\nstatus:: shipped".to_string(),
                },
                Op::InsertBlock {
                    id: b2b1,
                    page_id,
                    parent_id: Some(b2b),
                    order_key: "a".to_string(),
                    content: format!("See (({b1}))"),
                },
                Op::InsertBlock {
                    id: b3,
                    page_id,
                    parent_id: None,
                    order_key: "c".to_string(),
                    content: "Closing note".to_string(),
                },
                Op::SetCollapsed {
                    id: b2,
                    collapsed: true,
                },
            ],
            &meta("seed outline"),
        )
        .expect("seed");

    let snapshot_before = store.live_snapshot().expect("before");

    store
        .set_page_document_mode(page_id, true, &meta("to doc"))
        .expect("to doc");
    let doc = store.read_document(page_id).expect("read doc");
    let expected_text = format!(
        "# Heading\n\nPlan for [[Roadmap]]\n  - TODO Write core #work\n  - DONE Design\n    status:: shipped\n    - See (({b1}))\n\nClosing note"
    );
    assert_eq!(doc.text, expected_text);
    assert_eq!(doc.paragraphs.len(), 6);
    assert_eq!(doc.paragraphs[0].block_id, b1);
    assert_eq!(doc.paragraphs[1].block_id, b2);
    assert_eq!(doc.paragraphs[2].block_id, b2a);
    assert_eq!(doc.paragraphs[2].depth, 1);
    assert_eq!(doc.paragraphs[3].block_id, b2b);
    assert_eq!(doc.paragraphs[4].block_id, b2b1);
    assert_eq!(doc.paragraphs[4].depth, 2);
    assert_eq!(doc.paragraphs[5].block_id, b3);

    store
        .set_page_document_mode(page_id, false, &meta("to outline"))
        .expect("to outline");
    let snapshot_after = store.live_snapshot().expect("after");
    assert_eq!(snapshot_before, snapshot_after);
    assert!(store.get_block(b2).expect("b2").expect("some").collapsed);
}

#[test]
fn split_mid_paragraph_preserves_first_id_and_backlinks_and_normalizes_crlf() {
    let mut store = Store::open_in_memory().expect("open");
    let page_id = create_doc_page(&mut store, "Essay");
    let other_id = create_outline_page(&mut store, "Other");
    let p1 = Id::new();
    let ref_block = Id::new();

    store
        .apply_ops(
            &[
                Op::InsertBlock {
                    id: p1,
                    page_id,
                    parent_id: None,
                    order_key: "a".to_string(),
                    content: "Hello world".to_string(),
                },
                Op::InsertBlock {
                    id: ref_block,
                    page_id: other_id,
                    parent_id: None,
                    order_key: "a".to_string(),
                    content: format!("Ref to (({p1}))"),
                },
            ],
            &meta("seed"),
        )
        .expect("seed");

    let base = store
        .read_document(page_id)
        .expect("read")
        .base_paragraphs();
    let split_res = store
        .apply_document_edit(page_id, &base, 5, 6, "\r\n\r\n", &meta("split"))
        .expect("split");
    let doc = store.read_document(page_id).expect("read");
    assert_eq!(doc.text, "Hello\n\nworld");
    assert_eq!(doc.paragraphs.len(), 2);
    assert_eq!(doc.paragraphs[0].block_id, p1);
    assert_ne!(doc.paragraphs[1].block_id, p1);
    assert_eq!(store.backlinks(p1).expect("backlinks").len(), 1);

    let txn_id = split_res.applied.txn_id.expect("txn");
    store
        .undo(txn_id, &meta("undo split"), false)
        .expect("undo");
    let restored = store.read_document(page_id).expect("restored");
    assert_eq!(restored.text, "Hello world");
    assert_eq!(restored.paragraphs.len(), 1);
    assert_eq!(restored.paragraphs[0].block_id, p1);
}

#[test]
fn merge_across_blank_line_keeps_first_id_pins_links_and_undoes() {
    let mut store = Store::open_in_memory().expect("open");
    let page_id = create_doc_page(&mut store, "Essay");
    let deleted_target = create_outline_page(&mut store, "Ghost");
    let p1 = Id::new();
    let p2 = Id::new();

    store
        .apply_ops(
            &[
                Op::InsertBlock {
                    id: p1,
                    page_id,
                    parent_id: None,
                    order_key: "a".to_string(),
                    content: "Alpha".to_string(),
                },
                Op::InsertBlock {
                    id: p2,
                    page_id,
                    parent_id: None,
                    order_key: "b".to_string(),
                    content: format!("links [[{deleted_target}]]"),
                },
                Op::DeletePage {
                    id: deleted_target,
                    expected_version: None,
                },
            ],
            &meta("seed"),
        )
        .expect("seed");

    let base = store
        .read_document(page_id)
        .expect("read")
        .base_paragraphs();
    let merge_res = store
        .apply_document_edit(page_id, &base, 5, 7, " ", &meta("merge"))
        .expect("merge");
    let doc = store.read_document(page_id).expect("doc");
    assert_eq!(doc.text, "Alpha links [[Ghost]]");
    assert_eq!(doc.paragraphs.len(), 1);
    assert_eq!(doc.paragraphs[0].block_id, p1);
    assert_eq!(
        store.get_block(p1).expect("p1").expect("some").content,
        format!("Alpha links [[{deleted_target}]]")
    );
    assert!(
        store
            .get_block(p2)
            .expect("p2")
            .expect("some")
            .deleted_at
            .is_some()
    );

    let txn_id = merge_res.applied.txn_id.expect("txn");
    store
        .undo(txn_id, &meta("undo merge"), false)
        .expect("undo");
    let restored = store.read_document(page_id).expect("restored");
    assert_eq!(restored.text, "Alpha\n\nlinks [[Ghost]]");
    assert_eq!(restored.paragraphs.len(), 2);
    assert_eq!(restored.paragraphs[0].block_id, p1);
    assert_eq!(restored.paragraphs[1].block_id, p2);
}

#[test]
fn multi_paragraph_paste_preserves_prefix_and_suffix_ids() {
    let mut store = Store::open_in_memory().expect("open");
    let page_id = create_doc_page(&mut store, "Article");
    let p1 = Id::new();
    let p2 = Id::new();
    let p3 = Id::new();

    store
        .apply_ops(
            &[
                Op::InsertBlock {
                    id: p1,
                    page_id,
                    parent_id: None,
                    order_key: "a".to_string(),
                    content: "First".to_string(),
                },
                Op::InsertBlock {
                    id: p2,
                    page_id,
                    parent_id: None,
                    order_key: "b".to_string(),
                    content: "Middle".to_string(),
                },
                Op::InsertBlock {
                    id: p3,
                    page_id,
                    parent_id: None,
                    order_key: "c".to_string(),
                    content: "Last".to_string(),
                },
            ],
            &meta("seed"),
        )
        .expect("seed");

    let base = store
        .read_document(page_id)
        .expect("read")
        .base_paragraphs();
    let res = store
        .apply_document_edit(page_id, &base, 7, 13, "One\n\nTwo\n\nThree", &meta("paste"))
        .expect("paste");

    let doc = store.read_document(page_id).expect("doc");
    assert_eq!(doc.text, "First\n\nOne\n\nTwo\n\nThree\n\nLast");
    assert_eq!(doc.paragraphs.len(), 5);
    assert_eq!(doc.paragraphs[0].block_id, p1);
    assert_eq!(doc.paragraphs[1].block_id, p2);
    assert_eq!(doc.paragraphs[4].block_id, p3);
    assert_eq!(store.get_block(p1).expect("p1").expect("some").version, 1);
    assert_eq!(store.get_block(p3).expect("p3").expect("some").version, 1);
    assert_eq!(res.applied.applied_ops.len(), 3);
}

#[test]
fn round_trip_code_fences_with_blank_lines_unicode_emoji_cjk_and_edge_empty_paragraphs() {
    let mut store = Store::open_in_memory().expect("open");
    let page_id = create_doc_page(&mut store, "Unicode");
    let doc_text = [
        "",
        "# 日本語 🚀 見出し",
        "```rust\nfn main() {\n\n    println!(\"🎉\");\n}\n```",
        "> Quote with **bold** and café",
        "~~~\nline one\n\nline two\n~~~",
        "- List A\n  - Nested B\n- List C",
        "---",
        "",
    ]
    .join("\n\n");

    store
        .apply_document_edit(page_id, &[], 0, 0, &doc_text, &meta("write unicode doc"))
        .expect("apply");
    let view = store.read_document(page_id).expect("read");
    assert_eq!(view.text, doc_text);
    assert_eq!(view.paragraphs.len(), 8);
    assert_eq!(view.paragraphs[0].start, 0);
    assert_eq!(view.paragraphs[0].end, 0);
    assert_eq!(view.paragraphs[1].kind, BlockKind::Heading { level: 1 });
    assert!(matches!(
        view.paragraphs[2].kind,
        BlockKind::CodeBlock { .. }
    ));
    assert_eq!(view.paragraphs[3].kind, BlockKind::Quote);
    assert!(matches!(
        view.paragraphs[4].kind,
        BlockKind::CodeBlock { .. }
    ));
    assert_eq!(view.paragraphs[5].kind, BlockKind::Paragraph);
    assert_eq!(view.paragraphs[6].kind, BlockKind::Divider);
    assert_eq!(view.paragraphs[7].start, view.paragraphs[7].end);

    let matches = store.find_in_document(page_id, "日本語").expect("find");
    assert_eq!(matches.len(), 1);
    assert_eq!(matches[0].block_id, view.paragraphs[1].block_id);
    assert_eq!(matches[0].start, 2);
    assert_eq!(matches[0].len, 3);
}

#[test]
fn split_markdown_blocks_handles_all_edge_blank_lines_and_keeps_lists_together() {
    assert_eq!(split_markdown_blocks(""), Vec::<String>::new());
    assert_eq!(
        split_markdown_blocks("Hello\n"),
        vec!["Hello\n".to_string()]
    );
    assert_eq!(
        split_markdown_blocks("Hello\n\n"),
        vec!["Hello".to_string(), String::new()]
    );
    assert_eq!(
        split_markdown_blocks("\n\nHello"),
        vec![String::new(), "Hello".to_string()]
    );
    assert_eq!(
        split_markdown_blocks("- a\n  - b\n- c"),
        vec!["- a\n  - b\n- c".to_string()]
    );
}

#[test]
fn document_display_runs_cover_exact_source_and_mark_hidden_markers() {
    let mut store = Store::open_in_memory().expect("open");
    let page_id = create_doc_page(&mut store, "Runs");
    let linked_id = create_outline_page(&mut store, "Home");
    let text = "## Title **bold** `code` [[Home]] [site](https://example.com)";
    store
        .apply_document_edit(page_id, &[], 0, 0, text, &meta("write"))
        .expect("write");

    let doc = store.read_document(page_id).expect("read");
    let p = &doc.paragraphs[0];
    assert_eq!(p.kind, BlockKind::Heading { level: 2 });

    let expected = vec![
        DocumentRun {
            start: 0,
            len: 3,
            style: RunStyle::Marker,
            hidden_when_inactive: true,
        },
        DocumentRun {
            start: 3,
            len: 6,
            style: RunStyle::Plain,
            hidden_when_inactive: false,
        },
        DocumentRun {
            start: 9,
            len: 2,
            style: RunStyle::Marker,
            hidden_when_inactive: true,
        },
        DocumentRun {
            start: 11,
            len: 4,
            style: RunStyle::Bold,
            hidden_when_inactive: false,
        },
        DocumentRun {
            start: 15,
            len: 2,
            style: RunStyle::Marker,
            hidden_when_inactive: true,
        },
        DocumentRun {
            start: 17,
            len: 1,
            style: RunStyle::Plain,
            hidden_when_inactive: false,
        },
        DocumentRun {
            start: 18,
            len: 1,
            style: RunStyle::Marker,
            hidden_when_inactive: true,
        },
        DocumentRun {
            start: 19,
            len: 4,
            style: RunStyle::Code,
            hidden_when_inactive: false,
        },
        DocumentRun {
            start: 23,
            len: 1,
            style: RunStyle::Marker,
            hidden_when_inactive: true,
        },
        DocumentRun {
            start: 24,
            len: 1,
            style: RunStyle::Plain,
            hidden_when_inactive: false,
        },
        DocumentRun {
            start: 25,
            len: 2,
            style: RunStyle::Marker,
            hidden_when_inactive: false,
        },
        DocumentRun {
            start: 27,
            len: 4,
            style: RunStyle::Link {
                page_id: Some(linked_id),
                deleted: false,
            },
            hidden_when_inactive: false,
        },
        DocumentRun {
            start: 31,
            len: 2,
            style: RunStyle::Marker,
            hidden_when_inactive: false,
        },
        DocumentRun {
            start: 33,
            len: 1,
            style: RunStyle::Plain,
            hidden_when_inactive: false,
        },
        DocumentRun {
            start: 34,
            len: 1,
            style: RunStyle::Marker,
            hidden_when_inactive: true,
        },
        DocumentRun {
            start: 35,
            len: 4,
            style: RunStyle::ExternalLink {
                url: "https://example.com".to_string(),
            },
            hidden_when_inactive: false,
        },
        DocumentRun {
            start: 39,
            len: 22,
            style: RunStyle::Marker,
            hidden_when_inactive: true,
        },
    ];
    assert_eq!(p.runs, expected);

    let live = store.style_document_paragraph(text, 0).expect("live style");
    assert_eq!(live.kind, BlockKind::Heading { level: 2 });
    assert_eq!(live.runs, expected);
}

fn seed_mixed_document(store: &mut Store) -> (Id, Vec<Id>) {
    let page_id = create_doc_page(store, "Sweep");
    let ids: Vec<Id> = (0..5).map(|_| Id::new()).collect();
    store
        .apply_ops(
            &[
                Op::InsertBlock {
                    id: ids[0],
                    page_id,
                    parent_id: None,
                    order_key: "a".to_string(),
                    content: "Héllo 🙂".to_string(),
                },
                Op::InsertBlock {
                    id: ids[1],
                    page_id,
                    parent_id: Some(ids[0]),
                    order_key: "a".to_string(),
                    content: "kid\nline".to_string(),
                },
                Op::InsertBlock {
                    id: ids[2],
                    page_id,
                    parent_id: None,
                    order_key: "b".to_string(),
                    content: "```\nx\n\ny\n```".to_string(),
                },
                Op::InsertBlock {
                    id: ids[3],
                    page_id,
                    parent_id: None,
                    order_key: "c".to_string(),
                    content: "日本".to_string(),
                },
                Op::InsertBlock {
                    id: ids[4],
                    page_id,
                    parent_id: None,
                    order_key: "d".to_string(),
                    content: String::new(),
                },
            ],
            &meta("seed sweep"),
        )
        .expect("seed sweep");
    (page_id, ids)
}

const SWEEP_TEXT: &str = "Héllo 🙂\n  - kid\n    line\n\n```\nx\n\ny\n```\n\n日本\n\n";
const SWEEP_PREFIXES: [(usize, usize); 2] = [(8, 12), (16, 20)];
const SWEEP_GAPS: [usize; 3] = [25, 39, 43];
const SWEEP_MERGES_INTO_CHILD: [usize; 2] = [24, 25];
const SWEEP_FORMATTING_JOINS: [usize; 2] = [7, 15];

fn chars(text: &str) -> Vec<char> {
    text.chars().collect()
}

fn in_prefix(pos: usize) -> bool {
    SWEEP_PREFIXES.iter().any(|&(s, e)| pos >= s && pos < e)
}

#[test]
fn typing_anywhere_keeps_the_stored_document_equal_to_the_editor_text() {
    let mut probe = Store::open_in_memory().expect("open");
    let (probe_page, _) = seed_mixed_document(&mut probe);
    assert_eq!(
        probe.read_document(probe_page).expect("read").text,
        SWEEP_TEXT
    );

    let total = chars(SWEEP_TEXT).len();
    for pos in 0..=total {
        if in_prefix(pos) {
            continue;
        }
        let mut store = Store::open_in_memory().expect("open");
        let (page_id, ids) = seed_mixed_document(&mut store);
        let base = store
            .read_document(page_id)
            .expect("read")
            .base_paragraphs();
        store
            .apply_document_edit(page_id, &base, pos as u32, pos as u32, "x", &meta("type"))
            .unwrap_or_else(|e| panic!("insert at {pos}: {e}"));
        let mut text = chars(SWEEP_TEXT);
        let expected: String = if SWEEP_GAPS.contains(&pos) {
            let (head, tail) = text.split_at(pos);
            format!(
                "{}\nx\n{}",
                head.iter().collect::<String>(),
                tail.iter().collect::<String>()
            )
        } else {
            text.insert(pos, 'x');
            text.into_iter().collect()
        };
        assert_eq!(
            store.read_document(page_id).expect("read").text,
            expected,
            "insert at {pos}"
        );
        for id in &ids {
            assert!(
                store
                    .get_block(*id)
                    .expect("get")
                    .expect("exists")
                    .deleted_at
                    .is_none(),
                "insert at {pos} deleted a block"
            );
        }
    }
}

#[test]
fn deleting_any_character_keeps_the_stored_document_equal_to_the_editor_text() {
    let total = chars(SWEEP_TEXT).len();
    for pos in 0..total {
        if in_prefix(pos)
            || SWEEP_MERGES_INTO_CHILD.contains(&pos)
            || SWEEP_FORMATTING_JOINS.contains(&pos)
        {
            continue;
        }
        let mut store = Store::open_in_memory().expect("open");
        let (page_id, _) = seed_mixed_document(&mut store);
        let base = store
            .read_document(page_id)
            .expect("read")
            .base_paragraphs();
        store
            .apply_document_edit(
                page_id,
                &base,
                pos as u32,
                pos as u32 + 1,
                "",
                &meta("delete"),
            )
            .unwrap_or_else(|e| panic!("delete at {pos}: {e}"));
        let mut text = chars(SWEEP_TEXT);
        text.remove(pos);
        let expected: String = text.into_iter().collect();
        assert_eq!(
            store.read_document(page_id).expect("read").text,
            expected,
            "delete at {pos}"
        );
    }
}

#[test]
fn typing_on_the_blank_line_between_paragraphs_adds_a_paragraph_there() {
    let mut store = Store::open_in_memory().expect("open");
    let (page_id, ids) = seed_mixed_document(&mut store);
    let base = store
        .read_document(page_id)
        .expect("read")
        .base_paragraphs();
    let result = store
        .apply_document_edit(page_id, &base, 39, 39, "new", &meta("gap"))
        .expect("gap insert");
    assert_eq!(result.applied.applied_ops.len(), 1);
    let doc = store.read_document(page_id).expect("read");
    assert_eq!(
        doc.text,
        "Héllo 🙂\n  - kid\n    line\n\n```\nx\n\ny\n```\n\nnew\n\n日本\n\n"
    );
    let order: Vec<Id> = doc.paragraphs.iter().map(|p| p.block_id).collect();
    assert_eq!(order[..3], ids[..3]);
    assert_eq!(order[4..], ids[3..]);
    assert_eq!(
        store
            .get_block(order[3])
            .expect("get")
            .expect("new")
            .content,
        "new"
    );
}

#[test]
fn unordered_list_markers_become_bullets_and_other_dashes_do_not() {
    let store = Store::open_in_memory().expect("open");
    let text = "- one\n  * two\n+ three\n-not\n**bold** - mid";
    let style = store.style_document_paragraph(text, 0).expect("style");
    let bullets: Vec<(u32, u32, bool)> = style
        .runs
        .iter()
        .filter(|r| r.style == RunStyle::Bullet)
        .map(|r| (r.start, r.len, r.hidden_when_inactive))
        .collect();
    assert_eq!(bullets, vec![(0, 1, false), (8, 1, false), (14, 1, false)]);
}

#[test]
fn return_starts_a_paragraph_continues_lists_and_stays_inside_fences() {
    assert_eq!(document_newline("Plain text", 10), "\n\n");
    assert_eq!(document_newline("# Title", 7), "\n\n");
    assert_eq!(document_newline("- one", 5), "\n- ");
    assert_eq!(document_newline("- one\n  * two", 13), "\n  * ");
    assert_eq!(document_newline("9. nine", 7), "\n10. ");
    assert_eq!(document_newline("```\nlet a = 1", 13), "\n");
    assert_eq!(document_newline("```\nx\n```", 9), "\n\n");
    assert_eq!(document_newline("-not a list", 11), "\n\n");
}

#[test]
fn headings_up_to_four_and_quotes_are_styled_on_whichever_line_they_start() {
    let store = Store::open_in_memory().expect("open");
    let text = "Intro\n## Two **b**\n> quote\n#### Four\n##### five\n```\n# not\n```";
    let style = store.style_document_paragraph(text, 0).expect("style");
    assert_eq!(
        style.lines,
        vec![
            DocumentLine {
                start: 6,
                len: 12,
                kind: LineKind::Heading { level: 2 }
            },
            DocumentLine {
                start: 19,
                len: 7,
                kind: LineKind::Quote
            },
            DocumentLine {
                start: 27,
                len: 9,
                kind: LineKind::Heading { level: 4 }
            },
        ]
    );
    let hidden: Vec<(u32, u32)> = style
        .runs
        .iter()
        .filter(|r| r.style == RunStyle::Marker && r.hidden_when_inactive)
        .map(|r| (r.start, r.len))
        .collect();
    assert_eq!(
        hidden,
        vec![(6, 3), (13, 2), (16, 2), (19, 2), (27, 5), (48, 3), (58, 3)]
    );
    assert_eq!(
        store
            .style_document_paragraph("#### Four", 0)
            .expect("style")
            .kind,
        BlockKind::Heading { level: 4 }
    );
}

#[test]
fn deleting_the_break_before_a_child_merges_contents_without_its_list_formatting() {
    let mut store = Store::open_in_memory().expect("open");
    let (page_id, ids) = seed_mixed_document(&mut store);
    let base = store
        .read_document(page_id)
        .expect("read")
        .base_paragraphs();
    store
        .apply_document_edit(page_id, &base, 7, 8, "", &meta("join"))
        .expect("join");
    assert_eq!(
        store
            .get_block(ids[0])
            .expect("get")
            .expect("parent")
            .content,
        "Héllo 🙂kid\nline"
    );
    assert!(
        store
            .get_block(ids[1])
            .expect("get")
            .expect("child")
            .deleted_at
            .is_some()
    );
    assert_eq!(
        store.read_document(page_id).expect("read").text,
        "Héllo 🙂kid\nline\n\n```\nx\n\ny\n```\n\n日本\n\n"
    );

    let mut store = Store::open_in_memory().expect("open");
    let (page_id, ids) = seed_mixed_document(&mut store);
    let base = store
        .read_document(page_id)
        .expect("read")
        .base_paragraphs();
    store
        .apply_document_edit(page_id, &base, 15, 16, "", &meta("join lines"))
        .expect("join lines");
    assert_eq!(
        store
            .get_block(ids[1])
            .expect("get")
            .expect("child")
            .content,
        "kidline"
    );
}

#[test]
fn every_markdown_rule_treats_fences_the_same_way() {
    let store = Store::open_in_memory().expect("open");
    let fenced_list = "Intro\n```\n- not a bullet\n# not a heading\n```\n- bullet";
    let style = store
        .style_document_paragraph(fenced_list, 0)
        .expect("style");
    let bullets: Vec<u32> = style
        .runs
        .iter()
        .filter(|r| r.style == RunStyle::Bullet)
        .map(|r| r.start)
        .collect();
    assert_eq!(bullets, vec![45]);
    assert_eq!(
        style
            .lines
            .iter()
            .map(|l| (l.start, l.len, l.kind.clone()))
            .collect::<Vec<_>>(),
        vec![(
            45,
            8,
            LineKind::ListItem {
                level: 0,
                indent: 0,
                marker: 2,
                ordered: false
            }
        )]
    );

    let not_a_fence = "``` a`b\ntext";
    assert_eq!(
        pith_core::parser::classify_block(not_a_fence),
        BlockKind::Paragraph
    );
    assert_eq!(
        split_markdown_blocks("``` a`b\n\ntext"),
        vec!["``` a`b", "text"]
    );

    let (body, props) =
        pith_core::parser::split_body_and_prop_lines("~~~\nkey:: inside\n~~~\nreal:: yes");
    assert_eq!(body, "~~~\nkey:: inside\n~~~");
    assert_eq!(props, vec![("real".to_string(), "yes".to_string())]);
}

#[test]
fn a_code_block_marks_only_its_fence_lines_as_markers() {
    let store = Store::open_in_memory().expect("open");
    let runs = |text: &str| -> Vec<(u32, u32, RunStyle)> {
        store
            .style_document_paragraph(text, 0)
            .expect("style")
            .runs
            .into_iter()
            .map(|r| (r.start, r.len, r.style))
            .collect()
    };
    assert_eq!(
        runs("```rust\nlet a\n```"),
        vec![
            (0, 8, RunStyle::Marker),
            (8, 6, RunStyle::Code),
            (14, 3, RunStyle::Marker)
        ]
    );
    assert_eq!(
        runs("```\nlet a"),
        vec![(0, 4, RunStyle::Marker), (4, 5, RunStyle::Code)]
    );
}

#[test]
fn tables_and_mermaid_fences_are_found_with_their_cells_and_source() {
    let store = Store::open_in_memory().expect("open");
    let text = "Intro\n| Name | Qty |\n| :--- | ---: |\n| **Tea** | 2 |\n| Milk \\| oat | 10 |\nAfter\n```mermaid\ngraph TD\nA-->B\n```\n```\n| a | b |\n| - | - |\n```";
    let style = store.style_document_paragraph(text, 0).expect("style");
    assert_eq!(
        style.tables,
        vec![DocumentTable {
            start: 6,
            len: 67,
            alignments: vec![ColumnAlign::Left, ColumnAlign::Right],
            rows: vec![
                vec!["Name".to_string(), "Qty".to_string()],
                vec!["Tea".to_string(), "2".to_string()],
                vec!["Milk | oat".to_string(), "10".to_string()],
            ],
        }]
    );
    assert_eq!(
        style.diagrams,
        vec![DocumentDiagram {
            start: 80,
            len: 29,
            language: "mermaid".to_string(),
            source: "graph TD\nA-->B".to_string(),
        }]
    );
}

#[test]
fn inserting_a_table_starts_its_own_paragraph_when_text_surrounds_the_caret() {
    let table = "| Column 1 | Column 2 |\n| --- | --- |\n|   |   |\n|   |   |";
    assert_eq!(document_table_insertion("", 0), table);
    assert_eq!(document_table_insertion("Hello", 5), format!("\n\n{table}"));
    assert_eq!(
        document_table_insertion("Hello world", 6),
        format!("\n\n{table}\n\n")
    );
}

#[test]
fn a_leading_property_block_is_page_metadata_that_document_edits_never_touch() {
    let mut store = Store::open_in_memory().expect("open");
    let page_id = create_doc_page(&mut store, "Meta");
    let props = Id::new();
    store
        .apply_ops(
            &[Op::InsertBlock {
                id: props,
                page_id,
                parent_id: None,
                order_key: "a".to_string(),
                content: "pith-source:: notes/meta.md\nstatus:: draft".to_string(),
            }],
            &meta("seed"),
        )
        .expect("seed");

    let empty = store.read_document(page_id).expect("read");
    assert_eq!(empty.text, "");
    assert_eq!(
        empty
            .properties
            .iter()
            .map(|p| (p.key.as_str(), p.value.as_str()))
            .collect::<Vec<_>>(),
        vec![("pith-source", "notes/meta.md"), ("status", "draft")]
    );

    store
        .apply_document_edit(
            page_id,
            &empty.base_paragraphs(),
            0,
            0,
            "Body",
            &meta("first"),
        )
        .expect("first words");
    let doc = store.read_document(page_id).expect("read");
    assert_eq!(doc.text, "Body");
    assert_eq!(doc.properties.len(), 2);

    store
        .apply_document_edit(page_id, &doc.base_paragraphs(), 0, 4, "", &meta("clear"))
        .expect("clear");
    assert_eq!(
        store.get_block(props).expect("get").expect("props").content,
        "pith-source:: notes/meta.md\nstatus:: draft"
    );
    assert_eq!(
        store.read_document(page_id).expect("read").properties.len(),
        2
    );
}

#[test]
fn list_lines_report_their_level_indent_and_kind_up_to_three_levels() {
    let store = Store::open_in_memory().expect("open");
    let text = "- a\n  - b\n    - c\n      - d\n1. one\n   2. two\ntext";
    let style = store.style_document_paragraph(text, 0).expect("style");
    let item = |level, indent, marker, ordered| LineKind::ListItem {
        level,
        indent,
        marker,
        ordered,
    };
    assert_eq!(
        style
            .lines
            .iter()
            .map(|l| (l.start, l.len, l.kind.clone()))
            .collect::<Vec<_>>(),
        vec![
            (0, 3, item(0, 0, 2, false)),
            (4, 5, item(1, 2, 2, false)),
            (10, 7, item(2, 4, 2, false)),
            (18, 9, item(2, 6, 2, false)),
            (28, 6, item(0, 0, 3, true)),
            (35, 9, item(1, 3, 3, true)),
        ]
    );
    let bullets: Vec<u32> = style
        .runs
        .iter()
        .filter(|r| r.style == RunStyle::Bullet)
        .map(|r| r.start)
        .collect();
    assert_eq!(bullets, vec![0, 6, 14, 24]);
}

#[test]
fn a_bullet_shows_the_moment_its_marker_is_typed() {
    let store = Store::open_in_memory().expect("open");
    let style = store.style_document_paragraph("- ", 0).expect("style");
    assert_eq!(
        style
            .runs
            .iter()
            .map(|r| (r.start, r.len, r.style.clone(), r.hidden_when_inactive))
            .collect::<Vec<_>>(),
        vec![
            (0, 1, RunStyle::Bullet, false),
            (1, 1, RunStyle::Plain, false)
        ]
    );
}

#[test]
fn outline_children_in_a_document_are_list_items_at_their_depth() {
    let store = Store::open_in_memory().expect("open");
    let style = store
        .style_document_paragraph("    - child", 2)
        .expect("style");
    assert_eq!(
        style
            .lines
            .iter()
            .map(|l| (l.start, l.len, l.kind.clone()))
            .collect::<Vec<_>>(),
        vec![(
            0,
            11,
            LineKind::ListItem {
                level: 2,
                indent: 4,
                marker: 2,
                ordered: false
            }
        )]
    );
    assert_eq!(
        style
            .runs
            .iter()
            .map(|r| (r.start, r.len, r.style.clone()))
            .collect::<Vec<_>>(),
        vec![
            (0, 4, RunStyle::Marker),
            (4, 1, RunStyle::Bullet),
            (5, 1, RunStyle::Plain),
            (6, 5, RunStyle::Plain),
        ]
    );
}

#[test]
fn tab_indents_and_shift_tab_outdents_list_lines_within_three_levels() {
    assert_eq!(
        document_list_indent("- a", 3, 3, false),
        Some(("  - a".to_string(), 5, 5))
    );
    assert_eq!(
        document_list_indent("    - a", 7, 7, false),
        Some(("    - a".to_string(), 7, 7))
    );
    assert_eq!(
        document_list_indent("    - a", 7, 7, true),
        Some(("  - a".to_string(), 5, 5))
    );
    assert_eq!(
        document_list_indent("- a", 1, 1, true),
        Some(("- a".to_string(), 1, 1))
    );
    assert_eq!(
        document_list_indent("   3. c", 0, 0, false),
        Some(("    3. c".to_string(), 0, 0))
    );
    assert_eq!(
        document_list_indent("  - a\n  - b\nplain\n- c", 2, 14, true),
        Some(("- a\n- b\nplain\n- c".to_string(), 0, 10))
    );
    assert_eq!(
        document_list_indent("- a\n- b", 0, 4, false),
        Some(("  - a\n- b".to_string(), 2, 6))
    );
    assert_eq!(document_list_indent("plain", 2, 2, false), None);
    assert_eq!(document_list_indent("```\n- code\n```", 6, 6, false), None);
}
