use std::fs;

use pith_core::{Id, Op, Origin, Store, TxMeta};
use pith_md::{MarkdownImportOptions, export_markdown, import_markdown};

#[test]
fn a_document_page_exports_as_its_own_markdown_not_as_bullets() {
    let out = std::env::temp_dir().join(format!("pith-doc-export-{}", Id::new()));
    let mut store = Store::open_in_memory().expect("open");
    let essay = Id::new();
    let other = Id::new();
    let meta = TxMeta::new(Origin::User, "me", "seed");
    store
        .apply_ops(
            &[
                Op::CreatePage {
                    id: other,
                    title: "Reading".to_string(),
                    journal_day: None,
                    document_mode: false,
                },
                Op::CreatePage {
                    id: essay,
                    title: "Essay".to_string(),
                    journal_day: None,
                    document_mode: true,
                },
            ],
            &meta,
        )
        .expect("pages");
    store
        .apply_ops(
            &[Op::InsertBlock {
                id: Id::new(),
                page_id: essay,
                parent_id: None,
                order_key: "a".to_string(),
                content: "pith-source:: essay.md\nstatus:: draft".to_string(),
            }],
            &meta,
        )
        .expect("properties");
    let base = store.read_document(essay).expect("read").base_paragraphs();
    store
        .apply_document_edit(
            essay,
            &base,
            0,
            0,
            "# Essay\n\nSee [[Reading]].\n\n- a\n  - b",
            &meta,
        )
        .expect("write");
    export_markdown(&store, &out).expect("export");
    assert_eq!(
        fs::read_to_string(out.join("pages").join("Essay.md")).expect("essay file"),
        "---\nstatus: draft\n---\n\n# Essay\n\nSee [[Reading]].\n\n- a\n  - b\n"
    );
    fs::remove_dir_all(&out).expect("cleanup");
}

#[test]
fn export_then_import_roundtrips_document_and_outline_pages() {
    let out = std::env::temp_dir().join(format!("pith-md-roundtrip-{}", Id::new()));
    let mut source = Store::open_in_memory().expect("open source");
    let meta = TxMeta::new(Origin::User, "me", "seed");
    let essay = Id::new();
    let notes = Id::new();
    let parent = Id::new();
    let child = Id::new();

    source
        .apply_ops(
            &[
                Op::CreatePage {
                    id: notes,
                    title: "Notes".to_string(),
                    journal_day: None,
                    document_mode: false,
                },
                Op::CreatePage {
                    id: essay,
                    title: "Essay".to_string(),
                    journal_day: None,
                    document_mode: true,
                },
                Op::InsertBlock {
                    id: parent,
                    page_id: notes,
                    parent_id: None,
                    order_key: "a0".to_string(),
                    content: "Top item linking [[Essay]]".to_string(),
                },
                Op::InsertBlock {
                    id: child,
                    page_id: notes,
                    parent_id: Some(parent),
                    order_key: "a0".to_string(),
                    content: "Nested detail".to_string(),
                },
                Op::InsertBlock {
                    id: Id::new(),
                    page_id: essay,
                    parent_id: None,
                    order_key: "a0".to_string(),
                    content: "status:: published".to_string(),
                },
            ],
            &meta,
        )
        .expect("seed");

    let base = source.read_document(essay).expect("read").base_paragraphs();
    source
        .apply_document_edit(
            essay,
            &base,
            0,
            0,
            "# Essay\n\nBack to [[Notes]].\n\n- point one\n  - sub point",
            &meta,
        )
        .expect("doc edit");

    export_markdown(&source, &out).expect("export");

    let mut dest = Store::open_in_memory().expect("open dest");
    let report = import_markdown(
        &mut dest,
        &out.join("pages"),
        &MarkdownImportOptions::default(),
    )
    .expect("import");
    assert_eq!(report.pages_imported, 2);

    let dest_essay = dest
        .get_page_by_title("Essay")
        .expect("get essay")
        .expect("essay exists");
    let dest_notes = dest
        .get_page_by_title("Notes")
        .expect("get notes")
        .expect("notes exists");

    let doc = dest.read_document(dest_essay.id).expect("read dest essay");
    assert_eq!(
        doc.text,
        "# Essay\n\nBack to [[Notes]].\n\n- point one\n  - sub point"
    );
    assert!(
        doc.properties
            .iter()
            .any(|p| p.key == "status" && p.value == "published")
    );

    let essay_backlinks = dest.backlinks(dest_essay.id).expect("essay backlinks");
    assert_eq!(essay_backlinks.len(), 1);
    assert_eq!(essay_backlinks[0].page_id, dest_notes.id);

    let notes_backlinks = dest.backlinks(dest_notes.id).expect("notes backlinks");
    assert_eq!(notes_backlinks.len(), 1);
    assert_eq!(notes_backlinks[0].page_id, dest_essay.id);

    dest.check_invariants().expect("invariants");
    fs::remove_dir_all(&out).expect("cleanup");
}
