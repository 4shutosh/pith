use pith_core::DocumentPatch;
use pith_core::document::{document_gap_insertion, document_newline, document_patch};
use pith_core::{DocumentView, Id, Op, Origin, Store, TxMeta};
use proptest::prelude::*;

#[derive(Clone, Debug)]
struct SeedBlock {
    content: String,
    nested: bool,
}

#[derive(Clone, Copy, Debug)]
enum Key {
    Char(char),
    Return,
    ShiftReturn,
    Backspace,
    ForwardDelete,
    Paste(&'static str),
}

#[derive(Clone, Debug)]
struct Action {
    key: Key,
    anchor: u16,
    extent: u16,
}

fn content_strategy() -> impl Strategy<Value = String> {
    prop::collection::vec(
        prop::sample::select(vec!["a", "b", "é", "😀", " ", "\n", "- ", "# ", "x"]),
        0..6,
    )
    .prop_map(|parts| {
        let joined = parts.concat();
        let mut out = String::new();
        for c in joined.chars() {
            if c == '\n' && out.ends_with('\n') {
                continue;
            }
            out.push(c);
        }
        out
    })
}

fn seed_strategy(allow_nested: bool) -> impl Strategy<Value = Vec<SeedBlock>> {
    prop::collection::vec((content_strategy(), any::<bool>()), 1..5).prop_map(move |blocks| {
        blocks
            .into_iter()
            .enumerate()
            .map(|(index, (content, nest))| SeedBlock {
                content,
                nested: allow_nested && nest && index > 0,
            })
            .collect()
    })
}

fn key_strategy() -> impl Strategy<Value = Key> {
    prop_oneof![
        4 => prop::sample::select(vec!['a', 'b', 'é', '😀', ' ', '-', '#']).prop_map(Key::Char),
        2 => Just(Key::Return),
        1 => Just(Key::ShiftReturn),
        2 => Just(Key::Backspace),
        1 => Just(Key::ForwardDelete),
        1 => prop::sample::select(vec!["one\n\ntwo", "pasted", "\nline\n", "- item"]).prop_map(Key::Paste),
    ]
}

fn action_strategy() -> impl Strategy<Value = Action> {
    (
        key_strategy(),
        any::<u16>(),
        prop_oneof![3 => Just(0u16), 1 => any::<u16>()],
    )
        .prop_map(|(key, anchor, extent)| Action {
            key,
            anchor,
            extent,
        })
}

fn seed(blocks: &[SeedBlock]) -> (Store, Id) {
    let mut store = Store::open_in_memory().expect("open store");
    let page = Id::new();
    let mut ops = vec![Op::CreatePage {
        id: page,
        title: "Doc".into(),
        journal_day: None,
        document_mode: true,
    }];
    let mut top_key: Option<String> = None;
    let mut top_id: Option<Id> = None;
    let mut child_key: Option<String> = None;
    for block in blocks {
        let id = Id::new();
        let (parent, key) = match (block.nested, top_id) {
            (true, Some(parent)) => {
                let key = pith_core::order::between(child_key.as_deref(), None).expect("child key");
                child_key = Some(key.clone());
                (Some(parent), key)
            }
            _ => {
                let key = pith_core::order::between(top_key.as_deref(), None).expect("top key");
                top_key = Some(key.clone());
                top_id = Some(id);
                child_key = None;
                (None, key)
            }
        };
        ops.push(Op::InsertBlock {
            id,
            page_id: page,
            parent_id: parent,
            order_key: key,
            content: block.content.clone(),
        });
    }
    store
        .apply_ops(&ops, &TxMeta::new(Origin::User, "me", "seed"))
        .expect("seed blocks");
    (store, page)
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

fn touches_a_paragraph(doc: &DocumentView, start: usize, end: usize) -> bool {
    doc.paragraphs
        .iter()
        .any(|p| (p.start as usize) <= end && start <= (p.end as usize))
}

struct Edit {
    start: usize,
    end: usize,
    replacement: String,
    expected_caret: usize,
}

fn scale(value: u16, length: usize) -> usize {
    (value as usize * (length + 1)) / (u16::MAX as usize + 1)
}

fn route(doc: &DocumentView, action: &Action) -> Option<Edit> {
    let length = doc.text.chars().count();
    let anchor = scale(action.anchor, length);
    let end = (anchor + scale(action.extent, length.saturating_sub(anchor))).min(length);
    let (start, end) = (anchor, end);
    let selected = end > start;
    let typed = match action.key {
        Key::Char(c) => c.to_string(),
        Key::ShiftReturn => "\n".to_string(),
        Key::Paste(text) => text.to_string(),
        Key::Backspace | Key::ForwardDelete if selected => String::new(),
        Key::Backspace => {
            return (start > 0).then(|| Edit {
                start: start - 1,
                end: start,
                replacement: String::new(),
                expected_caret: start - 1,
            });
        }
        Key::ForwardDelete => {
            return (start < length).then(|| Edit {
                start,
                end: start + 1,
                replacement: String::new(),
                expected_caret: start,
            });
        }
        Key::Return => match paragraph_at(doc, start) {
            Some((p_start, p_end)) => {
                let segment = char_slice(&doc.text, p_start, p_end);
                document_newline(&segment, (start - p_start) as u32)
            }
            None => "\n".to_string(),
        },
    };
    if !doc.paragraphs.is_empty() && !touches_a_paragraph(doc, start, end) {
        let body_length = typed.trim_matches('\n').chars().count();
        return Some(Edit {
            start,
            end,
            replacement: document_gap_insertion(&typed),
            expected_caret: start + 1 + body_length,
        });
    }
    let typed_len = typed.chars().count();
    Some(Edit {
        start,
        end,
        replacement: typed,
        expected_caret: start + typed_len,
    })
}

type ParagraphShape = (Id, i64, u32, u32, u32);

fn splice_patch(old: &DocumentView, patch: &DocumentPatch) -> (String, Vec<ParagraphShape>) {
    let text = splice(
        &old.text,
        patch.text_start as usize,
        patch.text_end as usize,
        &patch.text,
    );
    let shift = text.chars().count() as i64 - old.text.chars().count() as i64;
    let first = patch.first as usize;
    let after = first + patch.removed as usize;
    let shape = |p: &pith_core::DocumentParagraph, by: i64| {
        (
            p.block_id,
            p.version,
            (i64::from(p.start) + by) as u32,
            (i64::from(p.end) + by) as u32,
            p.depth,
        )
    };
    let mut paragraphs: Vec<_> = old.paragraphs[..first]
        .iter()
        .map(|p| shape(p, 0))
        .collect();
    paragraphs.extend(patch.paragraphs.iter().map(|p| shape(p, 0)));
    paragraphs.extend(old.paragraphs[after..].iter().map(|p| shape(p, shift)));
    (text, paragraphs)
}

fn read(store: &Store, page: Id) -> DocumentView {
    store.read_document(page).expect("read document")
}

#[derive(Clone, Copy)]
enum Expect {
    ExactText,
    SameLettersInOrder,
}

fn letters(text: &str) -> String {
    text.chars()
        .filter(|c| !matches!(c, ' ' | '-' | '\n'))
        .collect()
}

fn check_sequence(
    blocks: &[SeedBlock],
    actions: &[Action],
    expect: Expect,
) -> Result<(), TestCaseError> {
    let (mut store, page) = seed(blocks);
    for (step, action) in actions.iter().enumerate() {
        let doc = read(&store, page);
        let Some(edit) = route(&doc, action) else {
            continue;
        };
        let expected = splice(&doc.text, edit.start, edit.end, &edit.replacement);
        let group = format!("step-{step}");
        let result = store
            .apply_document_edit(
                page,
                &doc.base_paragraphs(),
                edit.start as u32,
                edit.end as u32,
                &edit.replacement,
                &TxMeta::new(Origin::User, "me", "type").with_undo_group(&group),
            )
            .map_err(|e| {
                TestCaseError::fail(format!(
                    "step {step} {action:?} on {:?} failed: {e}",
                    doc.text
                ))
            })?;
        let view = read(&store, page);
        let after = view.text.clone();
        let patch = document_patch(
            &doc.base_paragraphs(),
            doc.text.chars().count() as u32,
            &view,
        );
        let (patched_text, patched_paragraphs) = splice_patch(&doc, &patch);
        prop_assert_eq!(&patched_text, &after, "patch text after step {}", step);
        let fresh: Vec<_> = view
            .paragraphs
            .iter()
            .map(|p| (p.block_id, p.version, p.start, p.end, p.depth))
            .collect();
        prop_assert_eq!(
            patched_paragraphs,
            fresh,
            "patch paragraphs after step {}",
            step
        );
        let caret = result
            .caret
            .and_then(|caret| view.caret_offset(caret))
            .map(|c| c as usize);
        let caret = caret.ok_or_else(|| {
            TestCaseError::fail(format!("step {step} {action:?} reported no caret"))
        })?;
        prop_assert!(caret <= after.chars().count());
        match expect {
            Expect::ExactText => {
                prop_assert_eq!(
                    &after,
                    &expected,
                    "step {} {:?} on {:?}",
                    step,
                    action,
                    doc.text
                );
                prop_assert_eq!(
                    caret,
                    edit.expected_caret,
                    "caret after step {} {:?} on {:?}",
                    step,
                    action,
                    doc.text
                );
            }
            Expect::SameLettersInOrder => {
                prop_assert_eq!(
                    letters(&after),
                    letters(&expected),
                    "step {} {:?} on {:?} gave {:?}",
                    step,
                    action,
                    doc.text,
                    after
                );
                if let Key::Char(typed) = action.key {
                    prop_assert!(
                        caret > 0,
                        "step {} typed {:?} but the caret is at the start",
                        step,
                        typed
                    );
                    prop_assert_eq!(
                        char_slice(&after, caret - 1, caret),
                        typed.to_string(),
                        "step {} {:?} on {:?} gave {:?} caret {}",
                        step,
                        action,
                        doc.text,
                        after,
                        caret
                    );
                }
            }
        }
        store
            .check_invariants()
            .map_err(|e| TestCaseError::fail(format!("step {step}: {e}")))?;
        if after == doc.text {
            continue;
        }

        let meta = TxMeta::new(Origin::User, "me", "undo");
        store
            .undo_last(&meta, false)
            .map_err(|e| TestCaseError::fail(format!("undo {step}: {e}")))?;
        prop_assert_eq!(
            read(&store, page).text,
            doc.text.clone(),
            "undo of step {} {:?}",
            step,
            action
        );
        store
            .redo_last(&meta, false)
            .map_err(|e| TestCaseError::fail(format!("redo {step}: {e}")))?;
        prop_assert_eq!(
            read(&store, page).text,
            after,
            "redo of step {} {:?}",
            step,
            action
        );
        store
            .check_invariants()
            .map_err(|e| TestCaseError::fail(format!("after redo {step}: {e}")))?;
    }
    Ok(())
}

proptest! {
    #![proptest_config(ProptestConfig::with_cases(256))]

    #[test]
    fn any_keystroke_sequence_on_a_flat_document_saves_exactly_the_text_on_screen(
        blocks in seed_strategy(false),
        actions in prop::collection::vec(action_strategy(), 1..12),
    ) {
        check_sequence(&blocks, &actions, Expect::ExactText)?;
    }

    #[test]
    fn any_keystroke_sequence_on_a_nested_document_keeps_every_letter_and_puts_the_caret_after_what_was_typed(
        blocks in seed_strategy(true),
        actions in prop::collection::vec(action_strategy(), 1..12),
    ) {
        check_sequence(&blocks, &actions, Expect::SameLettersInOrder)?;
    }
}
