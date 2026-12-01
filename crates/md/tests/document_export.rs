use std::fs;

use pith_core::{Id, Op, Origin, Store, TxMeta};
use pith_md::export_markdown;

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
