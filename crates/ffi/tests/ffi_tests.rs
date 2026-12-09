use anyhow::Result;
use pith_ffi::{
    FfiOp, FfiSearchHit, FfiSpan, FfiTxMeta, FfiWriter, PithGraph, new_id, order_key_between,
};

fn user_meta(summary: &str) -> FfiTxMeta {
    FfiTxMeta {
        writer: FfiWriter::User,
        actor: "me".to_string(),
        session: None,
        summary: summary.to_string(),
        undo_group: None,
    }
}

#[test]
fn ffi_graph_round_trip_window_search_undo_redo_and_feed() -> Result<()> {
    let graph = PithGraph::open_in_memory()?;
    assert!(
        graph
            .journal_page(Some("2026-11-25".to_string()))?
            .is_none()
    );
    graph.start_journal(Some("2026-11-25".to_string()), user_meta("start journal"))?;
    let journal = graph
        .journal_page(Some("2026-11-25".to_string()))?
        .expect("journal created on first write");
    assert_eq!(journal.title, "2026-11-25");
    let first = graph.read_page_window(journal.id.clone(), 0, 50)?.rows[0].clone();

    let b1 = new_id();
    let b2 = new_id();
    let k1 = order_key_between(Some(first.order_key.clone()), None)?;
    let k2 = order_key_between(None, None)?;

    graph.apply_ops(
        vec![
            FfiOp::InsertBlock {
                id: b1.clone(),
                page_id: journal.id.clone(),
                parent_id: None,
                order_key: k1.clone(),
                content: "Ship [[Bridge]] #macos".to_string(),
            },
            FfiOp::InsertBlock {
                id: b2.clone(),
                page_id: journal.id.clone(),
                parent_id: Some(b1.clone()),
                order_key: k2,
                content: "Verify SwiftUI".to_string(),
            },
        ],
        user_meta("insert blocks"),
    )?;

    let window = graph.read_page_window(journal.id.clone(), 0, 50)?;
    assert_eq!(window.total_visible, 3);
    assert_eq!(window.rows[1].rendered_content, "Ship [[Bridge]] #macos");
    assert!(
        window.rows[1].spans.iter().any(
            |s| matches!(s, FfiSpan::PageLink { title, page_id: Some(_), source, deleted: false } if title == "Bridge" && source == "[[Bridge]]")
        )
    );
    assert_eq!(window.rows[2].depth, 1);

    let hits = graph.search("Bridge".to_string(), 10)?;
    assert!(
        hits.iter()
            .any(|h| matches!(h, FfiSearchHit::Page { title, .. } if title == "Bridge"))
    );

    let bridge_page = graph
        .get_page_by_title("Bridge".to_string())?
        .expect("auto-created Bridge page");
    assert_eq!(graph.backlinks(bridge_page.id)?.len(), 1);

    let feed = graph.changes_since(0, 50)?;
    assert_eq!(feed.entries.len(), 2);

    assert!(graph.undo_last("me".to_string(), false)?.is_some());
    assert_eq!(
        graph
            .read_page_window(journal.id.clone(), 0, 50)?
            .total_visible,
        1
    );

    assert!(graph.redo_last("me".to_string(), false)?.is_some());
    assert_eq!(graph.read_page_window(journal.id, 0, 50)?.total_visible, 3);
    Ok(())
}

#[test]
fn ffi_editor_commands_split_indent_and_merge() -> Result<()> {
    let graph = PithGraph::open_in_memory()?;
    let started = graph.start_journal(Some("2026-11-25".to_string()), user_meta("start"))?;
    let page = graph
        .journal_page(Some("2026-11-25".to_string()))?
        .expect("journal");

    let split = graph.split_block(
        started.focus_block_id.clone(),
        1,
        "Hello".to_string(),
        "world".to_string(),
        user_meta("split"),
    )?;
    let rows = graph.read_page_window(page.id.clone(), 0, 10)?.rows;
    assert_eq!(rows.len(), 2);
    assert_eq!(rows[1].id, split.focus_block_id);

    graph
        .indent_block(rows[1].id.clone(), rows[1].version, user_meta("indent"))?
        .expect("indent applies");
    let rows = graph.read_page_window(page.id.clone(), 0, 10)?.rows;
    assert_eq!(rows[1].depth, 1);

    let merged = graph
        .merge_into_previous(
            rows[1].id.clone(),
            rows[1].version,
            " world".to_string(),
            user_meta("merge"),
        )?
        .expect("merge applies");
    assert_eq!(merged.cursor, Some(5));
    let rows = graph.read_page_window(page.id, 0, 10)?.rows;
    assert_eq!(rows.len(), 1);
    assert_eq!(rows[0].rendered_content, "Hello world");
    Ok(())
}

#[test]
fn ffi_document_mode_read_edit_find_and_convert() -> Result<()> {
    let graph = PithGraph::open_in_memory()?;
    let started = graph.start_page("Essay".to_string(), user_meta("start"))?;
    let page = graph
        .get_page_by_title("Essay".to_string())?
        .expect("page exists");
    assert!(!page.document_mode);

    graph.set_page_document_mode(page.id.clone(), true, user_meta("to doc"))?;
    let empty = graph.read_document(page.id.clone())?;
    graph.apply_document_edit(
        page.id.clone(),
        empty.paragraphs,
        pith_ffi::FfiDocumentEdit {
            start: 0,
            end: 0,
            replacement: "# Intro\n\nHello **world**".to_string(),
        },
        user_meta("write"),
        false,
    )?;

    let doc = graph.read_document(page.id.clone())?;
    assert!(doc.page.document_mode);
    assert_eq!(doc.text, "# Intro\n\nHello **world**");
    assert_eq!(doc.paragraphs.len(), 2);
    assert_eq!(doc.paragraphs[0].block_id, started.focus_block_id);

    let noop = graph.apply_document_edit(
        page.id.clone(),
        doc.paragraphs.clone(),
        pith_ffi::FfiDocumentEdit {
            start: 0,
            end: 0,
            replacement: String::new(),
        },
        user_meta("noop"),
        true,
    )?;
    assert_eq!(noop.applied.txn_id, None);
    assert_eq!(noop.patch, None);
    assert_eq!(noop.caret_offset, Some(0));

    let matches = graph.find_in_document(page.id.clone(), "world".to_string())?;
    assert_eq!(matches.len(), 1);
    assert_eq!(matches[0].block_id, doc.paragraphs[1].block_id);
    assert_eq!(matches[0].start, 8);
    assert_eq!(matches[0].len, 5);

    let styled = graph.style_document_paragraph("Hello **world**".to_string(), 0)?;
    assert_eq!(styled.runs.len(), 4);

    graph.set_page_document_mode(page.id.clone(), false, user_meta("to outline"))?;
    let page_after = graph.get_page(page.id)?.expect("page");
    assert!(!page_after.document_mode);
    Ok(())
}

#[test]
fn ffi_sync_key_validation_and_initial_status() -> Result<()> {
    let key = pith_ffi::sync_generate_key();
    assert!(pith_ffi::sync_validate_key(key.clone()));
    assert!(!pith_ffi::sync_validate_key("not-a-valid-key".to_string()));

    let graph = PithGraph::open_in_memory()?;
    let status = graph.sync_status()?;
    assert!(!status.enabled);
    assert_eq!(status.graph_id, None);
    assert_eq!(status.pending_count, 0);
    assert_eq!(status.conflict_count, 0);
    assert!(graph.sync_conflicts()?.is_empty());
    Ok(())
}

#[test]
fn ffi_views_a_markdown_file_with_a_table_and_finds_text_in_it() -> Result<()> {
    let graph = PithGraph::open_in_memory()?;
    let dir = std::env::temp_dir().join(format!("pith-ffi-view-{}", new_id()));
    std::fs::create_dir_all(&dir)?;
    let path = dir.join("table.md");
    std::fs::write(
        &path,
        "---\nstatus: draft\n---\n## Data\n\n| a | b |\n|---|:-:|\n| 1 | 2 |\n",
    )?;
    let file = graph.read_markdown_file(path.to_string_lossy().into_owned())?;
    std::fs::remove_dir_all(&dir)?;
    assert_eq!(file.text, "## Data\n\n| a | b |\n|---|:-:|\n| 1 | 2 |");
    assert_eq!(file.properties.len(), 1);
    assert_eq!(file.properties[0].key, "status");
    assert_eq!(file.properties[0].value, "draft");
    assert_eq!(file.headings.len(), 1);
    assert_eq!(file.headings[0].slug, "data");
    assert_eq!(file.headings[0].offset, 0);
    assert_eq!((file.paragraphs[1].start, file.paragraphs[1].end), (9, 38));
    assert_eq!(
        file.paragraphs[1].style.tables[0].rows,
        vec![
            vec!["a".to_string(), "b".to_string()],
            vec!["1".to_string(), "2".to_string()]
        ]
    );
    let matches = pith_ffi::find_in_markdown(file.text, "DATA".to_string());
    assert_eq!(matches, vec![pith_ffi::FfiTextMatch { start: 3, len: 4 }]);
    Ok(())
}
