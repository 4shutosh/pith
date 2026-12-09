use std::fs;

use pith_core::{Id, Store};
use pith_md::{
    Error, MarkdownSource, load_markdown_source_within, read_markdown_file, view_markdown,
};

#[test]
fn front_matter_becomes_properties_and_the_body_is_normalized() {
    let store = Store::open_in_memory().expect("open");
    let file = view_markdown(
        &store,
        "\u{feff}---\r\ntitle: \"Demo\"\r\ntags: [a, b]\r\n---\r\n\r\n# Hi\r\n\r\nSee [[Folder/Page|Alias]] and `[[Keep|Me]]`\r\n",
    )
    .expect("view");
    let properties: Vec<(&str, &str)> = file
        .properties
        .iter()
        .map(|p| (p.key.as_str(), p.value.as_str()))
        .collect();
    assert_eq!(properties, vec![("title", "Demo"), ("tags", "a, b")]);
    assert_eq!(file.view.text, "# Hi\n\nSee [[Page]] and `[[Keep|Me]]`");
}

#[test]
fn a_file_without_front_matter_has_no_properties() {
    let store = Store::open_in_memory().expect("open");
    let file = view_markdown(&store, "---\n\nnot front matter").expect("view");
    assert!(file.properties.is_empty());
    assert_eq!(file.view.text, "---\n\nnot front matter");
}

#[test]
fn reading_tolerates_invalid_utf8_and_reports_a_missing_file() {
    let store = Store::open_in_memory().expect("open");
    let dir = std::env::temp_dir().join(format!("pith-md-view-{}", Id::new()));
    fs::create_dir_all(&dir).expect("create temp dir");
    let path = dir.join("note.md");
    fs::write(&path, b"ok \xff end").expect("write");
    let file = read_markdown_file(&store, &path).expect("read");
    assert_eq!(file.view.text, "ok \u{fffd} end");
    let missing = read_markdown_file(&store, &dir.join("absent.md"));
    assert!(matches!(missing, Err(Error::Io(_))));
    let _ = fs::remove_dir_all(&dir);
}

#[test]
fn a_file_is_prepared_without_the_store_and_refused_past_the_size_limit() {
    let dir = std::env::temp_dir().join(format!("pith-md-limit-{}", Id::new()));
    fs::create_dir_all(&dir).expect("create temp dir");
    let path = dir.join("note.md");
    fs::write(&path, "---\r\na: b\r\n---\r\nHi [[X|Y]]").expect("write");
    assert_eq!(
        load_markdown_source_within(&path, 26).expect("fits exactly"),
        MarkdownSource {
            property_lines: "a:: b".to_string(),
            body: "Hi [[X]]".to_string(),
        }
    );
    let refused = load_markdown_source_within(&path, 25);
    assert!(matches!(refused, Err(Error::FileTooLarge { limit: 25 })));
    assert_eq!(
        Error::FileTooLarge {
            limit: 20 * 1024 * 1024
        }
        .to_string(),
        "this file is larger than 20 MB, the most Pith shows"
    );
    let _ = fs::remove_dir_all(&dir);
}
