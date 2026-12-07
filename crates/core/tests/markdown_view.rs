use pith_core::document::{
    DocumentDiagram, MarkdownHeading, find_in_markdown, heading_slug, markdown_paragraphs,
};
use pith_core::{BlockKind, Op, Origin, Store, TxMeta};

fn heading(level: u8, title: &str, slug: &str, offset: u32) -> MarkdownHeading {
    MarkdownHeading {
        level,
        title: title.to_string(),
        slug: slug.to_string(),
        offset,
    }
}

#[test]
fn a_file_becomes_paragraphs_separated_by_one_blank_line_with_scalar_offsets() {
    let store = Store::open_in_memory().expect("open");
    let view = store
        .render_markdown(
            "\n\n# Title\n\n\n\nBody **bold** é\n\n```mermaid\nsequenceDiagram\n  A->>B: hi\n```\n\n",
        )
        .expect("render");
    assert_eq!(
        view.text,
        "# Title\n\nBody **bold** é\n\n```mermaid\nsequenceDiagram\n  A->>B: hi\n```"
    );
    let bounds: Vec<(u32, u32)> = view.paragraphs.iter().map(|p| (p.start, p.end)).collect();
    assert_eq!(bounds, vec![(0, 7), (9, 24), (26, 68)]);
    assert_eq!(
        view.paragraphs[0].style.kind,
        BlockKind::Heading { level: 1 }
    );
    assert_eq!(view.paragraphs[1].style.kind, BlockKind::Paragraph);
    assert_eq!(
        view.paragraphs[2].style.diagrams,
        vec![DocumentDiagram {
            start: 0,
            len: 42,
            language: "mermaid".to_string(),
            source: "sequenceDiagram\n  A->>B: hi".to_string(),
        }]
    );
}

#[test]
fn blank_lines_inside_a_code_fence_do_not_split_the_paragraph() {
    assert_eq!(
        markdown_paragraphs("one\n\n\n```\na\n\nb\n```\n\n  \n\ntwo\n"),
        vec!["one", "```\na\n\nb\n```", "two"]
    );
    assert_eq!(markdown_paragraphs("\n\n"), Vec::<String>::new());
}

#[test]
fn headings_carry_display_titles_unique_slugs_and_offsets_and_fenced_lines_are_not_headings() {
    let store = Store::open_in_memory().expect("open");
    let view = store
        .render_markdown(
            "# Hello, World!\n\n## API v2.0 `code`\n\nintro\n### Mid **bold**\n\n```\n# not a heading\n```\n\n# Hello, World!",
        )
        .expect("render");
    assert_eq!(
        view.headings,
        vec![
            heading(1, "Hello, World!", "hello-world", 0),
            heading(2, "API v2.0 code", "api-v20-code", 17),
            heading(3, "Mid bold", "mid-bold", 43),
            heading(1, "Hello, World!", "hello-world-1", 86),
        ]
    );
}

#[test]
fn slugs_keep_letters_of_any_script_and_drop_punctuation() {
    assert_eq!(
        heading_slug("  Über uns: 日本語_ok?  "),
        "über-uns-日本語_ok"
    );
    assert_eq!(heading_slug("A  B"), "a--b");
    assert_eq!(heading_slug("!!!"), "");
}

#[test]
fn links_in_a_file_resolve_to_pages_of_the_graph() {
    let mut store = Store::open_in_memory().expect("open");
    let page = pith_core::Id::new();
    store
        .apply_ops(
            &[Op::CreatePage {
                id: page,
                title: "Roadmap".to_string(),
                journal_day: None,
                document_mode: false,
            }],
            &TxMeta::new(Origin::User, "me", "create"),
        )
        .expect("create page");
    let view = store
        .render_markdown("See [[Roadmap]] and [[Missing]]")
        .expect("render");
    let links: Vec<(u32, u32, Option<pith_core::Id>)> = view.paragraphs[0]
        .style
        .runs
        .iter()
        .filter_map(|run| match run.style {
            pith_core::display::RunStyle::Link { page_id, .. } => {
                Some((run.start, run.len, page_id))
            }
            _ => None,
        })
        .collect();
    assert_eq!(links, vec![(6, 7, Some(page)), (22, 7, None)]);
}

#[test]
fn find_matches_any_case_across_the_whole_text_and_ignores_blank_queries() {
    assert_eq!(
        find_in_markdown("Alpha beta\n\nALPHA", " alpha "),
        vec![(0, 5), (12, 5)]
    );
    assert_eq!(find_in_markdown("Alpha", "   "), Vec::<(u32, u32)>::new());
}

#[test]
fn relative_paths_and_anchors_are_links_and_bare_words_are_not() {
    let store = Store::open_in_memory().expect("open");
    let urls = |text: &str| -> Vec<String> {
        store
            .render_markdown(text)
            .expect("render")
            .paragraphs
            .iter()
            .flat_map(|p| p.style.runs.clone())
            .filter_map(|run| match run.style {
                pith_core::display::RunStyle::ExternalLink { url } => Some(url),
                _ => None,
            })
            .collect()
    };
    assert_eq!(
        urls(
            "[a](GUIDE.md#setup) [b](#usage) [c](../docs/) [d](https://x.dev) [e](file:///tmp/a.md)"
        ),
        vec![
            "GUIDE.md#setup",
            "#usage",
            "../docs/",
            "https://x.dev",
            "file:///tmp/a.md"
        ]
    );
    assert_eq!(
        urls(
            "arr[i](x) and [y](#) and [z](two words.md) and [w](ftp://x.y) and [v](javascript:a.b)"
        ),
        Vec::<String>::new()
    );
}

#[test]
fn an_anchor_link_target_is_not_a_tag_but_a_bracketed_tag_still_is() {
    let refs = |text: &str| -> Vec<String> {
        pith_core::parser::parse_content(text)
            .refs
            .into_iter()
            .map(|r| format!("{:?}", r.target))
            .collect()
    };
    assert_eq!(refs("[setup](#setup)"), Vec::<String>::new());
    assert_eq!(refs("(#setup)"), vec!["Title(\"setup\")"]);
}
