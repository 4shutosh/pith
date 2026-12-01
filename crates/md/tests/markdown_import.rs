use std::fs;
use std::path::{Path, PathBuf};

use pith_core::{Id, Store};
use pith_md::{Error, MarkdownImportOptions, import_markdown, import_markdown_with_progress};

struct TempDir(PathBuf);

impl TempDir {
    fn new() -> Self {
        let path = std::env::temp_dir().join(format!("pith-md-test-{}", Id::new()));
        fs::create_dir_all(&path).expect("create temp dir");
        Self(path)
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn imports_obsidian_folder_as_document_pages_with_dry_run_idempotency_and_frontmatter() {
    let dir = TempDir::new();
    let root = dir.path();

    fs::create_dir_all(root.join(".obsidian")).expect("mkdir .obsidian");
    fs::write(root.join(".obsidian").join("config.md"), "ignored").expect("write hidden");
    fs::write(root.join("image.png"), b"not markdown").expect("write png");

    fs::write(
        root.join("Welcome.md"),
        "---\nauthor: Alice\nstatus: draft\n---\n\n# Welcome\n\nSee [[Projects/Roadmap|our roadmap]] and [[Notes]].\n\n```rust\nfn hi() {\n\n    println!(\"ok\");\n}\n```\n",
    )
    .expect("write Welcome");

    fs::create_dir_all(root.join("Projects")).expect("mkdir Projects");
    fs::write(
        root.join("Projects").join("Roadmap.md"),
        "First milestone.\n\nSecond milestone.\n",
    )
    .expect("write Roadmap");

    let mut store = Store::open_in_memory().expect("open");

    let dry_opts = MarkdownImportOptions {
        dry_run: true,
        actor: "import".to_string(),
        session: None,
    };
    let dry_report = import_markdown(&mut store, root, &dry_opts).expect("dry run");
    assert!(dry_report.dry_run);
    assert_eq!(dry_report.files_scanned, 2);
    assert_eq!(dry_report.pages_imported, 2);
    assert_eq!(dry_report.blocks_imported, 7);
    assert_eq!(dry_report.skipped_files, 1);
    assert_eq!(dry_report.txns_written, 0);
    assert!(store.list_live_pages().expect("pages").is_empty());

    let live_opts = MarkdownImportOptions::default();
    let report = import_markdown(&mut store, root, &live_opts).expect("import");
    assert!(!report.dry_run);
    assert_eq!(report.files_scanned, 2);
    assert_eq!(report.pages_imported, 2);
    assert_eq!(report.pages_already_present, 0);
    assert_eq!(report.blocks_imported, 7);
    assert!(report.txns_written >= 2);

    let welcome = store
        .get_page_by_title("Welcome")
        .expect("get")
        .expect("welcome exists");
    assert!(welcome.document_mode);
    let doc = store.read_document(welcome.id).expect("read doc");
    assert_eq!(doc.paragraphs.len(), 3);
    assert_eq!(
        doc.properties
            .iter()
            .map(|p| (p.key.as_str(), p.value.as_str()))
            .collect::<Vec<_>>(),
        vec![
            ("pith-source", "Welcome.md"),
            ("author", "Alice"),
            ("status", "draft")
        ]
    );
    assert_eq!(
        doc.text,
        "# Welcome\n\nSee [[Roadmap]] and [[Notes]].\n\n```rust\nfn hi() {\n\n    println!(\"ok\");\n}\n```"
    );

    let roadmap = store
        .get_page_by_title("Roadmap")
        .expect("get")
        .expect("roadmap exists");
    assert!(roadmap.document_mode);
    assert_eq!(store.backlinks(roadmap.id).expect("backlinks").len(), 1);

    let second = import_markdown(&mut store, root, &live_opts).expect("re-import");
    assert_eq!(second.pages_imported, 0);
    assert_eq!(second.pages_already_present, 2);
    assert_eq!(second.txns_written, 0);
}

#[test]
fn imports_single_markdown_file_and_supports_cancellation() {
    let dir = TempDir::new();
    let file = dir.path().join("Single.md");
    fs::write(&file, "Para 1\n\nPara 2").expect("write");

    let mut store = Store::open_in_memory().expect("open");
    let err = import_markdown_with_progress(
        &mut store,
        &file,
        &MarkdownImportOptions::default(),
        |_, _| false,
    )
    .expect_err("should cancel");
    assert!(matches!(err, Error::Cancelled));
    assert!(store.list_live_pages().expect("pages").is_empty());

    let report =
        import_markdown(&mut store, &file, &MarkdownImportOptions::default()).expect("import");
    assert_eq!(report.files_scanned, 1);
    assert_eq!(report.pages_imported, 1);
    assert_eq!(report.blocks_imported, 3);
    let page = store
        .get_page_by_title("Single")
        .expect("get")
        .expect("exists");
    assert!(page.document_mode);
    assert_eq!(
        store.read_document(page.id).expect("read").text,
        "Para 1\n\nPara 2"
    );
}

#[test]
fn a_markdown_list_imports_as_one_block_and_the_body_round_trips_exactly() {
    let dir = TempDir::new();
    let body = "# Title\n\n- a\n  - b\n- c\n\n> quote 日本 🙂\n\n```\nx\n\ny\n```";
    fs::write(dir.path().join("List.md"), format!("\u{feff}{body}\n")).expect("write");
    let mut store = Store::open_in_memory().expect("open");
    import_markdown(&mut store, dir.path(), &MarkdownImportOptions::default()).expect("import");
    let page = store
        .get_page_by_title("List")
        .expect("get")
        .expect("exists");
    let doc = store.read_document(page.id).expect("read");
    assert_eq!(doc.paragraphs.len(), 4);
    assert_eq!(doc.text, body);
    assert!(doc.paragraphs.iter().all(|p| p.depth == 0));
}

#[test]
fn an_unrelated_page_with_the_same_title_is_reported_not_treated_as_imported() {
    let dir = TempDir::new();
    fs::write(dir.path().join("Plans.md"), "From disk").expect("write");
    let mut store = Store::open_in_memory().expect("open");
    store
        .apply_ops(
            &[pith_core::Op::CreatePage {
                id: Id::new(),
                title: "Plans".to_string(),
                journal_day: None,
                document_mode: false,
            }],
            &pith_core::TxMeta::new(pith_core::Origin::User, "me", "create"),
        )
        .expect("create");
    let report =
        import_markdown(&mut store, dir.path(), &MarkdownImportOptions::default()).expect("import");
    assert_eq!(report.pages_imported, 1);
    assert_eq!(report.pages_already_present, 0);
    assert_eq!(
        report.title_collisions,
        vec!["Plans.md: Plans -> Plans (2)".to_string()]
    );
}

#[test]
fn yaml_list_frontmatter_becomes_a_property() {
    let dir = TempDir::new();
    fs::write(
        dir.path().join("Tagged.md"),
        "---\ntitle: Tagged\ntags:\n  - a\n  - b\n---\nBody",
    )
    .expect("write");
    let mut store = Store::open_in_memory().expect("open");
    let report =
        import_markdown(&mut store, dir.path(), &MarkdownImportOptions::default()).expect("import");
    assert!(report.frontmatter_warnings.is_empty());
    let page = store
        .get_page_by_title("Tagged")
        .expect("get")
        .expect("exists");
    assert_eq!(store.read_document(page.id).expect("read").text, "Body");

    fs::write(
        dir.path().join("Nested.md"),
        "---\nmeta:\n  owner: me\n---\nBody",
    )
    .expect("write");
    let nested =
        import_markdown(&mut store, dir.path(), &MarkdownImportOptions::default()).expect("import");
    assert_eq!(nested.pages_imported, 1);
    assert_eq!(nested.frontmatter_warnings.len(), 1);
    assert!(nested.frontmatter_warnings[0].starts_with("Nested.md: "));
}

#[test]
fn obsidian_links_are_rewritten_and_reported_but_code_is_left_alone() {
    let dir = TempDir::new();
    fs::write(
        dir.path().join("Links.md"),
        "See [[Folder/Plan|the plan]] and [[Notes]].\n\n```\n[[Folder/Raw|kept]]\n```\n\nInline `[[A|b]]` too.",
    )
    .expect("write");
    let mut store = Store::open_in_memory().expect("open");
    let report =
        import_markdown(&mut store, dir.path(), &MarkdownImportOptions::default()).expect("import");
    assert_eq!(report.txns_written, 1);
    assert_eq!(
        report.rewritten_links,
        vec!["Links.md: [[Folder/Plan|the plan]] -> [[Plan]]".to_string()]
    );
    let page = store
        .get_page_by_title("Links")
        .expect("get")
        .expect("exists");
    assert_eq!(
        store.read_document(page.id).expect("read").text,
        "See [[Plan]] and [[Notes]].\n\n```\n[[Folder/Raw|kept]]\n```\n\nInline `[[A|b]]` too."
    );
}
