use std::collections::HashSet;
use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};

use pith_core::document::{MarkdownView, normalize_line_endings, split_markdown_blocks};
use pith_core::order;
use pith_core::parser::{self, RefTarget, Span};
use pith_core::{BlockProp, Id, Op, Origin, Store, TxMeta};
use serde::Serialize;

use crate::{Error, Result};

pub const SOURCE_PROP_KEY: &str = "pith-source";

#[derive(Debug, Clone)]
pub struct MarkdownImportOptions {
    pub dry_run: bool,
    pub actor: String,
    pub session: Option<String>,
}

impl Default for MarkdownImportOptions {
    fn default() -> Self {
        Self {
            dry_run: false,
            actor: "import".to_string(),
            session: None,
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct MarkdownImportReport {
    pub files_scanned: usize,
    pub pages_imported: usize,
    pub pages_already_present: usize,
    pub blocks_imported: usize,
    pub txns_written: usize,
    pub skipped_files: usize,
    pub title_collisions: Vec<String>,
    pub frontmatter_warnings: Vec<String>,
    pub rewritten_links: Vec<String>,
    pub dry_run: bool,
}

struct PlannedFile {
    title: String,
    page_id: Id,
    blocks: Vec<String>,
}

pub fn import_markdown(
    store: &mut Store,
    path: &Path,
    options: &MarkdownImportOptions,
) -> Result<MarkdownImportReport> {
    import_markdown_with_progress(store, path, options, |_, _| true)
}

pub fn import_markdown_with_progress<F>(
    store: &mut Store,
    path: &Path,
    options: &MarkdownImportOptions,
    mut on_progress: F,
) -> Result<MarkdownImportReport>
where
    F: FnMut(usize, usize) -> bool,
{
    let mut files = Vec::new();
    let mut skipped_files = 0usize;
    let root = if path.is_dir() {
        path
    } else {
        path.parent().unwrap_or(path)
    };
    collect_markdown_files(path, &mut files, &mut skipped_files)?;
    files.sort();

    let total = files.len();
    let mut report = MarkdownImportReport {
        files_scanned: total,
        skipped_files,
        dry_run: options.dry_run,
        ..MarkdownImportReport::default()
    };

    let existing_sources = store.pages_by_prop(SOURCE_PROP_KEY)?;
    let existing_titles: HashSet<String> = store
        .list_live_pages()?
        .into_iter()
        .map(|p| p.title_lower)
        .collect();
    let mut used_titles = existing_titles;
    let mut planned: Vec<PlannedFile> = Vec::new();

    for (idx, file_path) in files.iter().enumerate() {
        if !on_progress(idx, total) {
            return Err(Error::Cancelled);
        }
        let source_key = source_key_for(file_path, root);
        if existing_sources.contains_key(&source_key) {
            report.pages_already_present += 1;
            continue;
        }
        let stem = file_path
            .file_stem()
            .and_then(|s| s.to_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("Untitled");
        let (title, collided) = choose_unique_title(stem, file_path, root, &mut used_titles);
        if collided {
            report
                .title_collisions
                .push(format!("{source_key}: {stem} -> {title}"));
        }

        let raw = fs::read_to_string(file_path)?;
        let stripped = raw.strip_prefix('\u{feff}').unwrap_or(&raw);
        let normalized = normalize_line_endings(stripped);
        let (blocks, warnings) = parse_markdown_file_blocks(&normalized, &source_key);
        let blocks: Vec<String> = blocks
            .into_iter()
            .map(|block| {
                let (content, rewritten) = normalize_wikilinks(&block);
                report.rewritten_links.extend(
                    rewritten
                        .into_iter()
                        .map(|link| format!("{source_key}: {link}")),
                );
                content
            })
            .collect();
        for warning in warnings {
            report
                .frontmatter_warnings
                .push(format!("{source_key}: {warning}"));
        }
        report.pages_imported += 1;
        report.blocks_imported += blocks.len();
        planned.push(PlannedFile {
            title,
            page_id: Id::new(),
            blocks,
        });
    }

    if options.dry_run || planned.is_empty() {
        let _ = on_progress(total, total);
        return Ok(report);
    }

    for (idx, file) in planned.iter().enumerate() {
        if !on_progress(idx, total) {
            return Err(Error::Cancelled);
        }
        let mut ops = Vec::with_capacity(file.blocks.len() + 1);
        let page_id = if let Some(existing) = store.get_page_by_title(&file.title)? {
            if !existing.document_mode {
                ops.push(Op::SetPageDocumentMode {
                    id: existing.id,
                    document_mode: true,
                });
            }
            existing.id
        } else {
            ops.push(Op::CreatePage {
                id: file.page_id,
                title: file.title.clone(),
                journal_day: None,
                document_mode: true,
            });
            file.page_id
        };
        let mut prev_key: Option<String> = None;
        for content in &file.blocks {
            let key = order::between(prev_key.as_deref(), None)?;
            prev_key = Some(key.clone());
            ops.push(Op::InsertBlock {
                id: Id::new(),
                page_id,
                parent_id: None,
                order_key: key,
                content: content.clone(),
            });
        }
        let mut meta = TxMeta::new(
            Origin::Import,
            options.actor.clone(),
            "import markdown file",
        );
        if let Some(session) = &options.session {
            meta = meta.with_session(session.clone());
        }
        if store.apply_ops(&ops, &meta)?.txn_id.is_some() {
            report.txns_written += 1;
        }
    }

    let _ = on_progress(total, total);
    Ok(report)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MarkdownFile {
    pub properties: Vec<BlockProp>,
    pub view: MarkdownView,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MarkdownSource {
    pub property_lines: String,
    pub body: String,
}

pub const MARKDOWN_VIEW_LIMIT_BYTES: u64 = 20 * 1024 * 1024;

pub fn load_markdown_source(path: &Path) -> Result<MarkdownSource> {
    load_markdown_source_within(path, MARKDOWN_VIEW_LIMIT_BYTES)
}

pub fn load_markdown_source_within(path: &Path, limit: u64) -> Result<MarkdownSource> {
    let mut bytes = Vec::new();
    fs::File::open(path)?
        .take(limit.saturating_add(1))
        .read_to_end(&mut bytes)?;
    if bytes.len() as u64 > limit {
        return Err(Error::FileTooLarge { limit });
    }
    Ok(prepare_markdown(&String::from_utf8_lossy(&bytes)))
}

pub fn prepare_markdown(raw: &str) -> MarkdownSource {
    let stripped = raw.strip_prefix('\u{feff}').unwrap_or(raw);
    let normalized = normalize_line_endings(stripped);
    let (property_lines, body, _) = split_yaml_frontmatter(&normalized);
    let (body, _) = normalize_wikilinks(body);
    MarkdownSource {
        property_lines: property_lines.join("\n"),
        body,
    }
}

pub fn view_markdown_source(store: &Store, source: &MarkdownSource) -> Result<MarkdownFile> {
    let properties = store.render_markdown_properties(&source.property_lines)?;
    let view = store.render_markdown(&source.body)?;
    Ok(MarkdownFile { properties, view })
}

pub fn read_markdown_file(store: &Store, path: &Path) -> Result<MarkdownFile> {
    view_markdown_source(store, &load_markdown_source(path)?)
}

pub fn view_markdown(store: &Store, raw: &str) -> Result<MarkdownFile> {
    view_markdown_source(store, &prepare_markdown(raw))
}

fn source_key_for(file_path: &Path, root: &Path) -> String {
    file_path
        .strip_prefix(root)
        .ok()
        .and_then(|p| p.to_str())
        .map(|s| s.replace('\\', "/"))
        .or_else(|| {
            file_path
                .file_name()
                .and_then(|n| n.to_str())
                .map(ToString::to_string)
        })
        .unwrap_or_else(|| file_path.to_string_lossy().into_owned())
}

fn collect_markdown_files(path: &Path, out: &mut Vec<PathBuf>, skipped: &mut usize) -> Result<()> {
    if path.is_file() {
        if is_markdown_file(path) {
            out.push(path.to_path_buf());
        } else {
            *skipped += 1;
        }
        return Ok(());
    }
    if path.is_dir() {
        let mut entries: Vec<PathBuf> = Vec::new();
        for entry in fs::read_dir(path)? {
            let entry = entry?;
            let child = entry.path();
            if is_hidden_name(&child) {
                continue;
            }
            entries.push(child);
        }
        entries.sort();
        for child in entries {
            collect_markdown_files(&child, out, skipped)?;
        }
    }
    Ok(())
}

fn is_hidden_name(path: &Path) -> bool {
    path.file_name()
        .and_then(|n| n.to_str())
        .is_some_and(|n| n.starts_with('.') || n == "node_modules")
}

fn is_markdown_file(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| e.eq_ignore_ascii_case("md") || e.eq_ignore_ascii_case("markdown"))
}

fn choose_unique_title(
    stem: &str,
    file_path: &Path,
    root: &Path,
    used: &mut HashSet<String>,
) -> (String, bool) {
    if used.insert(stem.to_lowercase()) {
        return (stem.to_string(), false);
    }
    if let Ok(rel) = file_path.strip_prefix(root) {
        let rel_no_ext = rel.with_extension("");
        if let Some(s) = rel_no_ext.to_str() {
            let candidate = s.replace('\\', "/");
            if used.insert(candidate.to_lowercase()) {
                return (candidate, true);
            }
        }
    }
    let mut n = 2usize;
    loop {
        let candidate = format!("{stem} ({n})");
        if used.insert(candidate.to_lowercase()) {
            return (candidate, true);
        }
        n += 1;
    }
}

fn parse_markdown_file_blocks(text: &str, source_key: &str) -> (Vec<String>, Vec<String>) {
    let (fm_props, body, warnings) = split_yaml_frontmatter(text);
    let mut prop_lines = Vec::with_capacity(fm_props.len() + 1);
    prop_lines.push(format!("{SOURCE_PROP_KEY}:: {source_key}"));
    prop_lines.extend(fm_props);

    let mut blocks = vec![prop_lines.join("\n")];
    let trimmed_body = body.trim_matches('\n');
    if !trimmed_body.is_empty() {
        blocks.extend(split_markdown_blocks(trimmed_body));
    }
    (blocks, warnings)
}

fn split_yaml_frontmatter(text: &str) -> (Vec<String>, &str, Vec<String>) {
    let Some(after_open) = text.strip_prefix("---\n") else {
        return (Vec::new(), text, Vec::new());
    };
    let mut offset = 0usize;
    let mut close_start = None;
    let mut close_end = None;
    for line in after_open.split_inclusive('\n') {
        let trimmed = line.trim_end_matches('\n').trim();
        if trimmed == "---" || trimmed == "..." {
            close_start = Some(offset);
            close_end = Some(offset + line.len());
            break;
        }
        offset += line.len();
    }
    let (Some(start), Some(end)) = (close_start, close_end) else {
        return (Vec::new(), text, Vec::new());
    };

    let fm = &after_open[..start];
    let body = &after_open[end..];
    let lines: Vec<&str> = fm.lines().collect();
    let mut prop_lines = Vec::new();
    let mut warnings = Vec::new();
    let mut i = 0usize;

    while i < lines.len() {
        let raw_line = lines[i];
        let trimmed = raw_line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            i += 1;
            continue;
        }
        if raw_line.starts_with(' ') || raw_line.starts_with('\t') {
            warnings.push(format!("unexpected indented frontmatter line: {trimmed}"));
            i += 1;
            continue;
        }
        let Some((raw_key, raw_val)) = raw_line.split_once(':') else {
            warnings.push(format!("unparsed frontmatter line: {trimmed}"));
            i += 1;
            continue;
        };
        let key = raw_key.trim();
        let val = raw_val.trim();
        if key.is_empty() {
            warnings.push(format!("empty frontmatter key: {trimmed}"));
            i += 1;
            continue;
        }

        if val.is_empty() {
            let mut list_items = Vec::new();
            let mut j = i + 1;
            while j < lines.len() {
                let next = lines[j];
                if next.trim().is_empty() {
                    j += 1;
                    continue;
                }
                if !(next.starts_with(' ') || next.starts_with('\t')) {
                    break;
                }
                let nt = next.trim();
                if let Some(item) = nt.strip_prefix("- ") {
                    list_items.push(unquote_yaml(item.trim()));
                } else {
                    warnings.push(format!("nested frontmatter under '{key}': {nt}"));
                }
                j += 1;
            }
            if !list_items.is_empty() {
                prop_lines.push(format!("{key}:: {}", list_items.join(", ")));
            }
            i = j;
            continue;
        }

        if val == "|" || val == ">" || val == "|-" || val == ">-" {
            let mut scalar_lines = Vec::new();
            let mut j = i + 1;
            while j < lines.len() {
                let next = lines[j];
                if next.trim().is_empty() {
                    j += 1;
                    continue;
                }
                if !(next.starts_with(' ') || next.starts_with('\t')) {
                    break;
                }
                scalar_lines.push(next.trim());
                j += 1;
            }
            if !scalar_lines.is_empty() {
                prop_lines.push(format!("{key}:: {}", scalar_lines.join(" ")));
            }
            i = j;
            continue;
        }

        if val.starts_with('[') && val.ends_with(']') {
            let inner = &val[1..val.len() - 1];
            let items: Vec<String> = inner
                .split(',')
                .map(|s| unquote_yaml(s.trim()))
                .filter(|s| !s.is_empty())
                .collect();
            if !items.is_empty() {
                prop_lines.push(format!("{key}:: {}", items.join(", ")));
            }
            i += 1;
            continue;
        }

        prop_lines.push(format!("{key}:: {}", unquote_yaml(val)));
        i += 1;
    }

    (prop_lines, body, warnings)
}

fn unquote_yaml(s: &str) -> String {
    if (s.starts_with('"') && s.ends_with('"') && s.len() >= 2)
        || (s.starts_with('\'') && s.ends_with('\'') && s.len() >= 2)
    {
        s[1..s.len() - 1].to_string()
    } else {
        s.to_string()
    }
}

fn normalize_wikilinks(content: &str) -> (String, Vec<String>) {
    let mut out = String::with_capacity(content.len());
    let mut rewritten = Vec::new();
    for span in parser::tokenize(content) {
        match span {
            Span::PageLink {
                raw,
                target: RefTarget::Title(title),
            } => {
                let page = obsidian_link_target(&title);
                if page == title {
                    out.push_str(raw);
                } else {
                    let link = format!("[[{page}]]");
                    rewritten.push(format!("{raw} -> {link}"));
                    out.push_str(&link);
                }
            }
            Span::Text(raw) | Span::Code(raw) => out.push_str(raw),
            Span::PageLink { raw, .. }
            | Span::BracketTag { raw, .. }
            | Span::SimpleTag { raw, .. }
            | Span::BlockRef { raw, .. } => out.push_str(raw),
        }
    }
    (out, rewritten)
}

fn obsidian_link_target(title: &str) -> String {
    let target = title.split('|').next().unwrap_or(title);
    let target = target.split('#').next().unwrap_or(target);
    let target = target.rsplit('/').next().unwrap_or(target).trim();
    if target.is_empty() {
        title.to_string()
    } else {
        target.to_string()
    }
}
