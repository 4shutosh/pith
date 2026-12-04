use pith_core::document::{document_gap_insertion, document_newline};
use pith_core::{DocumentView, Id, Op, Origin, Store, TxMeta};

const FLAT_SEEDS: &[&[&str]] = &[
    &["Q?", "Why"],
    &["Q? ", "\nWhy", "Web  vs \n"],
    &["Q?", "", "Why"],
    &["Q?\n", "Why"],
    &["\nIntro", "Few:\n- a\n- b\n"],
    &[""],
    &["A", ""],
    &["", "A"],
];

#[derive(Clone, Copy, Debug)]
enum Key {
    Char(char),
    Return,
    ShiftReturn,
    Backspace,
    ForwardDelete,
    Paste(&'static str),
}

const KEYS: &[Key] = &[
    Key::Char('x'),
    Key::Char('é'),
    Key::Return,
    Key::ShiftReturn,
    Key::Backspace,
    Key::ForwardDelete,
    Key::Paste("one\n\ntwo"),
];

fn seed(blocks: &[(&str, Option<usize>)]) -> (Store, Id) {
    let mut store = Store::open_in_memory().expect("open store");
    let page = Id::new();
    let mut ops = vec![Op::CreatePage {
        id: page,
        title: "Doc".into(),
        journal_day: None,
        document_mode: true,
    }];
    let ids: Vec<Id> = blocks.iter().map(|_| Id::new()).collect();
    let mut last_key: Vec<Option<String>> = vec![None; blocks.len() + 1];
    for (index, (content, parent)) in blocks.iter().enumerate() {
        let slot = parent.unwrap_or(blocks.len());
        let key = pith_core::order::between(last_key[slot].as_deref(), None).expect("order key");
        last_key[slot] = Some(key.clone());
        ops.push(Op::InsertBlock {
            id: ids[index],
            page_id: page,
            parent_id: parent.map(|p| ids[p]),
            order_key: key,
            content: content.to_string(),
        });
    }
    store
        .apply_ops(&ops, &TxMeta::new(Origin::User, "setup", "seed"))
        .expect("seed blocks");
    (store, page)
}

fn flat(blocks: &[&'static str]) -> Vec<(&'static str, Option<usize>)> {
    blocks.iter().map(|content| (*content, None)).collect()
}

fn char_slice(text: &str, start: usize, end: usize) -> String {
    text.chars().skip(start).take(end - start).collect()
}

fn splice(text: &str, start: usize, end: usize, replacement: &str) -> String {
    let count = text.chars().count();
    format!(
        "{}{replacement}{}",
        char_slice(text, 0, start),
        char_slice(text, end, count)
    )
}

fn paragraph_at(doc: &DocumentView, caret: usize) -> Option<(usize, usize)> {
    doc.paragraphs
        .iter()
        .map(|p| (p.start as usize, p.end as usize))
        .find(|(start, end)| *start <= caret && caret <= *end)
}

struct Keystroke {
    start: usize,
    end: usize,
    replacement: String,
    expected_caret: usize,
}

fn route(doc: &DocumentView, caret: usize, key: Key) -> Option<Keystroke> {
    let length = doc.text.chars().count();
    let typed = match key {
        Key::Char(c) => c.to_string(),
        Key::ShiftReturn => "\n".to_string(),
        Key::Paste(text) => text.to_string(),
        Key::Backspace => {
            return (caret > 0).then(|| Keystroke {
                start: caret - 1,
                end: caret,
                replacement: String::new(),
                expected_caret: caret - 1,
            });
        }
        Key::ForwardDelete => {
            return (caret < length).then(|| Keystroke {
                start: caret,
                end: caret + 1,
                replacement: String::new(),
                expected_caret: caret,
            });
        }
        Key::Return => match paragraph_at(doc, caret) {
            Some((start, end)) => {
                let segment = char_slice(&doc.text, start, end);
                document_newline(&segment, (caret - start) as u32)
            }
            None => "\n".to_string(),
        },
    };
    if paragraph_at(doc, caret).is_none() && !doc.paragraphs.is_empty() {
        let body_length = typed.trim_matches('\n').chars().count();
        return Some(Keystroke {
            start: caret,
            end: caret,
            replacement: document_gap_insertion(&typed),
            expected_caret: caret + 1 + body_length,
        });
    }
    let typed_length = typed.chars().count();
    Some(Keystroke {
        start: caret,
        end: caret,
        replacement: typed,
        expected_caret: caret + typed_length,
    })
}

fn apply(
    store: &mut Store,
    page: Id,
    start: usize,
    end: usize,
    replacement: &str,
) -> (String, usize) {
    let doc = store.read_document(page).expect("read document");
    let result = store
        .apply_document_edit(
            page,
            &doc.base_paragraphs(),
            start as u32,
            end as u32,
            replacement,
            &TxMeta::new(Origin::User, "me", "type"),
        )
        .expect("apply edit");
    let after = store.read_document(page).expect("read after edit");
    let caret = result
        .caret
        .and_then(|caret| after.caret_offset(caret))
        .expect("an edit reports where the caret goes") as usize;
    (after.text, caret)
}

fn press_flat(store: &mut Store, page: Id, caret: usize, key: Key) -> Option<(String, usize)> {
    let doc = store.read_document(page).expect("read document");
    let stroke = route(&doc, caret, key)?;
    let expected = splice(&doc.text, stroke.start, stroke.end, &stroke.replacement);
    let (text, caret_after) = apply(store, page, stroke.start, stroke.end, &stroke.replacement);
    assert_eq!(
        text, expected,
        "{key:?} at {caret} in {:?} must leave exactly the typed text",
        doc.text
    );
    assert_eq!(
        caret_after, stroke.expected_caret,
        "{key:?} at {caret} in {:?} must leave the caret after what was typed",
        doc.text
    );
    Some((text, caret_after))
}

#[test]
fn every_keystroke_at_every_caret_position_saves_exactly_the_text_on_screen() {
    for blocks in FLAT_SEEDS {
        let blocks = flat(blocks);
        let (probe, page) = seed(&blocks);
        let length = probe
            .read_document(page)
            .expect("read seed")
            .text
            .chars()
            .count();
        for caret in 0..=length {
            for key in KEYS {
                let (mut store, page) = seed(&blocks);
                let Some((_, caret)) = press_flat(&mut store, page, caret, *key) else {
                    continue;
                };
                let (_, caret) =
                    press_flat(&mut store, page, caret, Key::Char('a')).expect("type a");
                let (text, caret) =
                    press_flat(&mut store, page, caret, Key::Char('b')).expect("type b");
                assert_eq!(
                    char_slice(&text, caret - 2, caret),
                    "ab",
                    "after {key:?} in {text:?}"
                );
            }
        }
    }
}

#[test]
fn typing_a_word_into_the_gap_between_paragraphs_makes_one_new_paragraph() {
    let (mut store, page) = seed(&[("Q? ", None), ("\nWhy", None)]);
    assert_eq!(
        store.read_document(page).expect("read").text,
        "Q? \n\n\nWhy"
    );
    let mut caret = 4;
    for c in "Mul".chars() {
        let (_, next) = press_flat(&mut store, page, caret, Key::Char(c)).expect("typed");
        caret = next;
    }
    assert_eq!(
        store.read_document(page).expect("read").text,
        "Q? \n\nMul\n\n\nWhy"
    );
    assert_eq!(caret, 8);
    let contents: Vec<String> = store
        .list_children(page, None)
        .expect("children")
        .into_iter()
        .map(|block| block.content)
        .collect();
    assert_eq!(contents, vec!["Q? ", "Mul", "\nWhy"]);
}

#[test]
fn return_in_the_gap_between_paragraphs_adds_one_empty_paragraph_with_the_caret_in_it() {
    let (mut store, page) = seed(&flat(&["Q?", "Why"]));
    let (text, caret) = press_flat(&mut store, page, 3, Key::Return).expect("return");
    assert_eq!(text, "Q?\n\n\n\nWhy");
    assert_eq!(caret, 4);
    let (text, caret) = press_flat(&mut store, page, caret, Key::Char('M')).expect("typed");
    assert_eq!(text, "Q?\n\nM\n\nWhy");
    assert_eq!(caret, 5);
}

#[test]
fn gap_insertion_wraps_typed_text_in_paragraph_breaks() {
    assert_eq!(document_gap_insertion("x"), "\nx\n");
    assert_eq!(document_gap_insertion("\n"), "\n\n");
    assert_eq!(document_gap_insertion("\r\n"), "\n\n");
    assert_eq!(document_gap_insertion("\none\n\ntwo\n"), "\none\n\ntwo\n");
    assert_eq!(document_gap_insertion("é"), "\né\n");
}

fn nested() -> (Store, Id) {
    seed(&[("Parent", None), ("child", Some(0)), ("Next", None)])
}

const NESTED_TEXT: &str = "Parent\n  - child\n\nNext";

fn children_of_first(store: &Store, page: Id) -> (Vec<String>, Vec<String>) {
    let top = store.list_children(page, None).expect("top level");
    let children = store
        .list_children(page, Some(top[0].id))
        .expect("children")
        .into_iter()
        .map(|b| b.content)
        .collect();
    (top.into_iter().map(|b| b.content).collect(), children)
}

#[test]
fn return_at_the_start_of_a_paragraph_keeps_its_children_under_it() {
    let (mut store, page) = nested();
    assert_eq!(store.read_document(page).expect("read").text, NESTED_TEXT);
    let (text, caret) = apply(&mut store, page, 0, 0, "\n\n");
    assert_eq!(text, "\n\nParent\n  - child\n\nNext");
    assert_eq!(caret, 2);
    let top = store.list_children(page, None).expect("top level");
    let contents: Vec<&str> = top.iter().map(|b| b.content.as_str()).collect();
    assert_eq!(contents, vec!["", "Parent", "Next"]);
    let children: Vec<String> = store
        .list_children(page, Some(top[1].id))
        .expect("children of Parent")
        .into_iter()
        .map(|b| b.content)
        .collect();
    assert_eq!(children, vec!["child"]);
}

#[test]
fn return_in_a_nested_paragraph_starts_a_sibling_after_the_caret() {
    let (mut store, page) = nested();
    let newline = document_newline("  - child", 7);
    assert_eq!(newline, "\n  - ");
    let (text, caret) = apply(&mut store, page, 14, 14, &newline);
    assert_eq!(text, "Parent\n  - chi\n  - ld\n\nNext");
    assert_eq!(caret, 19);
    assert_eq!(children_of_first(&store, page).1, vec!["chi", "ld"]);
}

#[test]
fn return_at_the_end_of_a_nested_paragraph_opens_an_empty_sibling() {
    let (mut store, page) = nested();
    let (text, caret) = apply(&mut store, page, 16, 16, "\n  - ");
    assert_eq!(text, "Parent\n  - child\n  - \n\nNext");
    assert_eq!(caret, 21);
    assert_eq!(children_of_first(&store, page).1, vec!["child", ""]);
}

#[test]
fn a_soft_line_break_in_a_nested_paragraph_continues_it_on_an_indented_line() {
    let (mut store, page) = nested();
    let (text, caret) = apply(&mut store, page, 14, 14, "\n");
    assert_eq!(text, "Parent\n  - chi\n    ld\n\nNext");
    assert_eq!(caret, 19);
    assert_eq!(children_of_first(&store, page).1, vec!["chi\nld"]);
}

#[test]
fn backspace_at_the_start_of_a_nested_paragraph_joins_it_to_the_line_above() {
    let (mut store, page) = nested();
    let (text, caret) = apply(&mut store, page, 10, 11, "");
    assert_eq!(text, "Parentchild\n\nNext");
    assert_eq!(caret, 6);
    assert_eq!(
        children_of_first(&store, page),
        (vec!["Parentchild".to_string(), "Next".to_string()], vec![])
    );
}

#[test]
fn forward_delete_at_the_end_of_a_parent_joins_its_first_child() {
    let (mut store, page) = nested();
    let (text, caret) = apply(&mut store, page, 6, 7, "");
    assert_eq!(text, "Parentchild\n\nNext");
    assert_eq!(caret, 6);
}

#[test]
fn backspace_at_the_start_of_an_indented_line_joins_it_to_the_line_above() {
    let (mut store, page) = seed(&[("Parent", None), ("chi\nld", Some(0))]);
    assert_eq!(
        store.read_document(page).expect("read").text,
        "Parent\n  - chi\n    ld"
    );
    let (text, caret) = apply(&mut store, page, 18, 19, "");
    assert_eq!(text, "Parent\n  - child");
    assert_eq!(caret, 14);
}

#[test]
fn deleting_the_last_letter_of_an_indented_line_leaves_an_empty_line() {
    let (mut store, page) = seed(&[("Parent", None), ("chi\nl", Some(0))]);
    assert_eq!(
        store.read_document(page).expect("read").text,
        "Parent\n  - chi\n    l"
    );
    let (text, caret) = apply(&mut store, page, 19, 20, "");
    assert_eq!(text, "Parent\n  - chi\n");
    assert_eq!(caret, 15);
}

#[test]
fn typing_inside_a_nested_paragraphs_bullet_types_at_the_start_of_its_text() {
    let (mut store, page) = nested();
    let (text, caret) = apply(&mut store, page, 9, 9, "x");
    assert_eq!(text, "Parent\n  - xchild\n\nNext");
    assert_eq!(caret, 12);
}

#[test]
fn backspace_at_a_paragraph_after_a_nested_one_continues_the_nested_paragraph() {
    let (mut store, page) = nested();
    let (text, caret) = apply(&mut store, page, 17, 18, "");
    assert_eq!(text, "Parent\n  - child\n    Next");
    assert_eq!(caret, 21);
}

#[test]
fn a_patch_carries_only_the_paragraphs_an_edit_changed() {
    let (mut store, page) = seed(&flat(&["One", "Two", "Three"]));
    let before = store.read_document(page).expect("read");
    assert_eq!(before.text, "One\n\nTwo\n\nThree");
    apply(&mut store, page, 8, 8, "\n\n");
    let after = store.read_document(page).expect("read after");
    let patch = pith_core::document::document_patch(&before.base_paragraphs(), 15, &after);
    assert_eq!(after.text, "One\n\nTwo\n\n\n\nThree");
    assert_eq!((patch.first, patch.removed), (2, 0));
    assert_eq!(patch.paragraphs.len(), 1);
    assert_eq!(
        (patch.paragraphs[0].start, patch.paragraphs[0].end),
        (10, 10)
    );
    assert_eq!((patch.text_start, patch.text_end), (8, 10));
    assert_eq!(patch.text, "\n\n\n\n");
}

#[test]
fn carriage_return_is_not_treated_as_a_local_edit() {
    assert!(!pith_core::document::document_edit_is_local(
        "Hello", 0, 2, 2, "a\rb"
    ));
    assert!(!pith_core::document::document_edit_is_local(
        "Hello", 0, 2, 2, "\r"
    ));
    assert!(pith_core::document::document_edit_is_local(
        "Hello", 0, 2, 2, "ab"
    ));
}

#[test]
fn formatting_deletion_on_a_stale_nested_block_reports_its_own_version_mismatch() {
    let (mut store, page) = nested();
    let base = store.read_document(page).expect("read").base_paragraphs();
    let child_id = base[1].block_id;
    let child_version = base[1].version;
    store
        .apply_ops(
            &[Op::UpdateBlock {
                id: child_id,
                content: "changed".into(),
                expected_version: Some(child_version),
            }],
            &TxMeta::new(Origin::Agent, "agent", "external"),
        )
        .expect("external edit");
    let err = store
        .apply_document_edit(
            page,
            &base,
            10,
            11,
            "",
            &TxMeta::new(Origin::User, "me", "backspace"),
        )
        .expect_err("stale nested block must fail with version mismatch");
    assert!(matches!(
        err,
        pith_core::Error::VersionMismatch {
            id,
            expected,
            actual,
        } if id == child_id && expected == child_version && actual == child_version + 1
    ));
}

#[test]
fn a_patch_includes_a_paragraph_whose_linked_page_was_renamed_to_the_same_length() {
    let (mut store, page) = seed(&flat(&["See [[Old]]", "Other"]));
    let before = store.read_document(page).expect("read before");
    assert_eq!(before.text, "See [[Old]]\n\nOther");
    let linked = store
        .get_page_by_title("Old")
        .expect("lookup Old")
        .expect("Old exists");
    store
        .apply_ops(
            &[Op::RenamePage {
                id: linked.id,
                title: "New".into(),
                expected_version: Some(linked.version),
            }],
            &TxMeta::new(Origin::Agent, "agent", "rename"),
        )
        .expect("rename");
    let after = store.read_document(page).expect("read after");
    assert_eq!(after.text, "See [[New]]\n\nOther");
    assert_eq!(before.paragraphs[0].version, after.paragraphs[0].version);
    let patch = pith_core::document::document_patch(
        &before.base_paragraphs(),
        before.text.chars().count() as u32,
        &after,
    );
    assert_eq!(patch.first, 0);
    assert_eq!(patch.removed, 1);
    assert_eq!(patch.paragraphs.len(), 1);
    assert_eq!(patch.text, "See [[New]]\n\n");
}

#[test]
fn before_block_caret_at_position_zero_returns_none_instead_of_guessing() {
    let (store, page) = seed(&flat(&["First", "Second"]));
    let doc = store.read_document(page).expect("read");
    assert_eq!(
        doc.caret_offset(pith_core::DocumentCaret::BeforeBlock {
            block_id: doc.paragraphs[0].block_id,
        }),
        None
    );
    assert_eq!(
        doc.caret_offset(pith_core::DocumentCaret::BeforeBlock {
            block_id: doc.paragraphs[1].block_id,
        }),
        Some(6)
    );
}
