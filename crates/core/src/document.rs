use std::collections::{HashMap, HashSet};

use crate::derive;
use crate::display;
use crate::display::RunStyle;
use crate::error::{Error, Result};
use crate::id::Id;
use crate::ops::Op;
use crate::order;
use crate::parser::{self, ColumnAlign, Fence, LineMarker, LinkScope};
use crate::store::Store;
use crate::types::{
    ApplyResult, Block, BlockKind, BlockProp, Page, PageMatch, RenderedSpan, TxMeta,
};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DocumentRun {
    pub start: u32,
    pub len: u32,
    pub style: RunStyle,
    pub hidden_when_inactive: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DocumentBaseParagraph {
    pub block_id: Id,
    pub version: i64,
    pub start: u32,
    pub end: u32,
    pub depth: u32,
    pub prefix_len: u32,
    pub text_hash: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LineKind {
    Heading {
        level: u8,
    },
    Quote,
    ListItem {
        level: u8,
        indent: u32,
        marker: u32,
        ordered: bool,
        checked: Option<bool>,
    },
}

pub const LIST_INDENT: u32 = 2;
pub const LIST_LEVELS: u32 = 3;

fn list_level(indent: u32) -> u8 {
    (indent / LIST_INDENT).min(LIST_LEVELS - 1) as u8
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DocumentLine {
    pub start: u32,
    pub len: u32,
    pub kind: LineKind,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DocumentTable {
    pub start: u32,
    pub len: u32,
    pub alignments: Vec<ColumnAlign>,
    pub rows: Vec<Vec<String>>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DocumentDiagram {
    pub start: u32,
    pub len: u32,
    pub language: String,
    pub source: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DocumentImage {
    pub start: u32,
    pub len: u32,
    pub alt: String,
    pub src: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParagraphLayout {
    pub runs: Vec<DocumentRun>,
    pub lines: Vec<DocumentLine>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DocumentParagraph {
    pub block_id: Id,
    pub depth: u32,
    pub version: i64,
    pub start: u32,
    pub end: u32,
    pub prefix_len: u32,
    pub text_hash: u64,
    pub kind: BlockKind,
    pub task_state: Option<String>,
    pub runs: Vec<DocumentRun>,
    pub lines: Vec<DocumentLine>,
    pub tables: Vec<DocumentTable>,
    pub diagrams: Vec<DocumentDiagram>,
    pub images: Vec<DocumentImage>,
}

impl DocumentParagraph {
    pub fn to_base(&self) -> DocumentBaseParagraph {
        DocumentBaseParagraph {
            block_id: self.block_id,
            version: self.version,
            start: self.start,
            end: self.end,
            depth: self.depth,
            prefix_len: self.prefix_len,
            text_hash: self.text_hash,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DocumentCaret {
    InBlock { block_id: Id, offset: u32 },
    BeforeBlock { block_id: Id },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DocumentEditResult {
    pub applied: ApplyResult,
    pub caret: Option<DocumentCaret>,
}

impl DocumentEditResult {
    fn unchanged(caret: Option<DocumentCaret>) -> Self {
        DocumentEditResult {
            applied: ApplyResult {
                txn_id: None,
                applied_ops: Vec::new(),
                inverse_ops: Vec::new(),
            },
            caret,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DocumentView {
    pub page: Page,
    pub properties: Vec<BlockProp>,
    pub text: String,
    pub paragraphs: Vec<DocumentParagraph>,
}

impl DocumentView {
    pub fn base_paragraphs(&self) -> Vec<DocumentBaseParagraph> {
        self.paragraphs
            .iter()
            .map(DocumentParagraph::to_base)
            .collect()
    }

    pub fn caret_offset(&self, caret: DocumentCaret) -> Option<u32> {
        match caret {
            DocumentCaret::InBlock { block_id, offset } => {
                let paragraph = self.paragraphs.iter().find(|p| p.block_id == block_id)?;
                let segment = slice_chars_range(&self.text, paragraph.start, paragraph.end);
                Some(
                    paragraph.start
                        + document_text_offset(
                            &segment,
                            paragraph.depth,
                            paragraph.prefix_len,
                            offset,
                        ),
                )
            }
            DocumentCaret::BeforeBlock { block_id } => self
                .paragraphs
                .iter()
                .find(|p| p.block_id == block_id)
                .and_then(|p| p.start.checked_sub(1)),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DocumentPatch {
    pub page: Page,
    pub properties: Vec<BlockProp>,
    pub first: u32,
    pub removed: u32,
    pub paragraphs: Vec<DocumentParagraph>,
    pub text_start: u32,
    pub text_end: u32,
    pub text: String,
}

fn hash_segment(segment: &str) -> u64 {
    let mut hash: u64 = 0xcbf29ce484222325;
    for byte in segment.as_bytes() {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x100000001b3);
    }
    hash
}

fn same_paragraph(old: &DocumentBaseParagraph, new: &DocumentParagraph, shift: i64) -> bool {
    old.block_id == new.block_id
        && old.version == new.version
        && old.depth == new.depth
        && old.prefix_len == new.prefix_len
        && old.end.saturating_sub(old.start) == new.end.saturating_sub(new.start)
        && old.text_hash == new.text_hash
        && i64::from(old.start) + shift == i64::from(new.start)
}

pub fn document_patch(
    base: &[DocumentBaseParagraph],
    base_text_len: u32,
    view: &DocumentView,
) -> DocumentPatch {
    let new_len = view.text.chars().count() as u32;
    let shift = i64::from(new_len) - i64::from(base_text_len);
    let shared = base.len().min(view.paragraphs.len());
    let first = (0..shared)
        .find(|&i| !same_paragraph(&base[i], &view.paragraphs[i], 0))
        .unwrap_or(shared);
    let mut kept_after = 0;
    while kept_after < shared - first
        && same_paragraph(
            &base[base.len() - 1 - kept_after],
            &view.paragraphs[view.paragraphs.len() - 1 - kept_after],
            shift,
        )
    {
        kept_after += 1;
    }
    let text_start = if first == 0 { 0 } else { base[first - 1].end };
    let (text_end, new_end) = if kept_after == 0 {
        (base_text_len, new_len)
    } else {
        (
            base[base.len() - kept_after].start,
            view.paragraphs[view.paragraphs.len() - kept_after].start,
        )
    };
    DocumentPatch {
        page: view.page.clone(),
        properties: view.properties.clone(),
        first: first as u32,
        removed: (base.len() - kept_after - first) as u32,
        paragraphs: view.paragraphs[first..view.paragraphs.len() - kept_after].to_vec(),
        text_start,
        text_end,
        text: slice_chars_range(&view.text, text_start, new_end),
    }
}

fn slice_chars_range(text: &str, start: u32, end: u32) -> String {
    text.chars()
        .skip(start as usize)
        .take(end.saturating_sub(start) as usize)
        .collect()
}

pub fn document_text_offset(
    segment: &str,
    depth: u32,
    prefix_len: u32,
    content_offset: u32,
) -> u32 {
    let raw_to_seg = raw_to_segment_offsets(segment, depth, prefix_len);
    let last = raw_to_seg.len() - 1;
    raw_to_seg[(content_offset as usize).min(last)]
}

pub fn document_edit_is_local(
    segment: &str,
    depth: u32,
    start: u32,
    end: u32,
    replacement: &str,
) -> bool {
    let removed = slice_chars_range(segment, start, end);
    if replacement.contains(['\n', '\r']) || removed.contains(['\n', '\r']) {
        return false;
    }
    let edited = format!(
        "{}{replacement}{}",
        slice_chars_range(segment, 0, start),
        slice_chars_range(segment, end, segment.chars().count() as u32)
    );
    format_block_segment(&unformat_block_segment(&edited, depth), depth).0 == edited
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DocumentParagraphStyle {
    pub kind: BlockKind,
    pub task_state: Option<String>,
    pub depth: u32,
    pub prefix_len: u32,
    pub runs: Vec<DocumentRun>,
    pub lines: Vec<DocumentLine>,
    pub tables: Vec<DocumentTable>,
    pub diagrams: Vec<DocumentDiagram>,
    pub images: Vec<DocumentImage>,
}

pub fn format_block_segment(rendered: &str, depth: u32) -> (String, u32) {
    if depth == 0 {
        return (rendered.to_string(), 0);
    }
    let prefix = format!("{}- ", "  ".repeat(depth as usize));
    let cont = "  ".repeat((depth + 1) as usize);
    let prefix_len = prefix.chars().count() as u32;
    let mut out = String::with_capacity(rendered.len() + prefix.len());
    for (idx, line) in rendered.split('\n').enumerate() {
        if idx == 0 {
            out.push_str(&prefix);
            out.push_str(line);
        } else {
            out.push('\n');
            if !line.is_empty() {
                out.push_str(&cont);
                out.push_str(line);
            }
        }
    }
    (out, prefix_len)
}

pub fn unformat_block_segment(segment: &str, depth: u32) -> String {
    if depth == 0 {
        return segment.to_string();
    }
    let prefix = format!("{}- ", "  ".repeat(depth as usize));
    let cont_spaces = ((depth + 1) * 2) as usize;
    let mut lines = Vec::new();
    for (idx, line) in segment.split('\n').enumerate() {
        if idx == 0 {
            lines.push(line.strip_prefix(&prefix).unwrap_or(line));
        } else if line.is_empty() {
            lines.push("");
        } else {
            lines.push(strip_leading_spaces(line, cont_spaces).unwrap_or(line));
        }
    }
    lines.join("\n")
}

pub fn normalize_line_endings(text: &str) -> String {
    if !text.contains('\r') {
        return text.to_string();
    }
    text.replace("\r\n", "\n").replace('\r', "\n")
}

pub fn split_markdown_blocks(text: &str) -> Vec<String> {
    let normalized = normalize_line_endings(text);
    if normalized.is_empty() {
        return Vec::new();
    }
    let raw_lines: Vec<&str> = normalized.split('\n').collect();
    let total = raw_lines.len();
    let mut blocks: Vec<String> = Vec::new();
    let mut current: Option<Vec<&str>> = None;
    let mut fence: Option<Fence> = None;
    let mut after_separator = false;

    for (idx, &line) in raw_lines.iter().enumerate() {
        let is_last = idx + 1 == total;
        if fence.is_some() {
            Fence::track(&mut fence, line);
            current.get_or_insert_with(Vec::new).push(line);
            continue;
        }
        if line.is_empty() {
            if after_separator {
                current = Some(vec![""]);
                after_separator = false;
            } else if current.is_none() {
                current = Some(vec![""]);
            } else if is_last {
                if let Some(lines) = current.as_mut() {
                    lines.push("");
                }
            } else {
                if let Some(lines) = current.take() {
                    blocks.push(lines.join("\n"));
                }
                after_separator = true;
            }
            continue;
        }
        if after_separator {
            after_separator = false;
        }
        Fence::track(&mut fence, line);
        current.get_or_insert_with(Vec::new).push(line);
    }

    if after_separator {
        blocks.push(String::new());
    } else if let Some(lines) = current {
        blocks.push(lines.join("\n"));
    }
    blocks
}

pub fn document_table_insertion(paragraph: &str, caret: u32) -> String {
    let before: String = paragraph.chars().take(caret as usize).collect();
    let after: String = paragraph.chars().skip(caret as usize).collect();
    let lead = if before.trim().is_empty() { "" } else { "\n\n" };
    let trail = if after.trim().is_empty() { "" } else { "\n\n" };
    format!("{lead}{}{trail}", parser::table_template(2, 2))
}

pub fn document_newline(paragraph: &str, caret: u32) -> String {
    let before: String = paragraph.chars().take(caret as usize).collect();
    let mut fence: Option<Fence> = None;
    let mut lines = before.split('\n').peekable();
    let mut current = "";
    while let Some(line) = lines.next() {
        if lines.peek().is_none() {
            current = line;
        }
        Fence::track(&mut fence, line);
    }
    if fence.is_some() {
        return "\n".to_string();
    }
    let indent = &current[..current.len() - current.trim_start_matches(' ').len()];
    match LineMarker::of(current) {
        Some((LineMarker::Bullet, marker_end)) => format!("\n{}", &current[..marker_end]),
        Some((LineMarker::Numbered { number }, _)) => format!("\n{indent}{}. ", number + 1),
        _ => "\n\n".to_string(),
    }
}

pub fn document_gap_insertion(typed: &str) -> String {
    let normalized = normalize_line_endings(typed);
    let body = normalized.trim_matches('\n');
    if body.is_empty() {
        return "\n\n".to_string();
    }
    format!("\n{body}\n")
}

fn nested_replacement_as_content(replacement: &str, depth: u32) -> String {
    let sibling = format!("{}- ", "  ".repeat(depth as usize));
    let continuation = "  ".repeat((depth + 1) as usize);
    let mut lines = replacement.split('\n');
    let mut out = lines.next().unwrap_or_default().to_string();
    for line in lines {
        if let Some(rest) = line.strip_prefix(&sibling) {
            out.push_str("\n\n");
            out.push_str(rest);
        } else {
            out.push('\n');
            out.push_str(line.strip_prefix(&continuation).unwrap_or(line));
        }
    }
    out
}

fn formatting_ranges(segment: &str, depth: u32, prefix_len: u32) -> Vec<(u32, u32)> {
    if depth == 0 {
        return Vec::new();
    }
    let continuation = ((depth + 1) * 2) as usize;
    let chars: Vec<char> = segment.chars().collect();
    let mut ranges = vec![(0, prefix_len)];
    for (index, ch) in chars.iter().enumerate() {
        let line_start = index + 1;
        if *ch == '\n'
            && line_start + continuation <= chars.len()
            && chars[line_start..line_start + continuation]
                .iter()
                .all(|c| *c == ' ')
        {
            ranges.push((line_start as u32, (line_start + continuation) as u32));
        }
    }
    ranges
}

pub fn document_list_indent(
    paragraph: &str,
    start: u32,
    end: u32,
    outdent: bool,
) -> Option<(String, u32, u32)> {
    let deepest = (LIST_LEVELS - 1) * LIST_INDENT;
    let mut fence: Option<Fence> = None;
    let mut line_start: u32 = 0;
    let mut out = String::with_capacity(paragraph.len() + 8);
    let mut shifts: Vec<(u32, u32, u32)> = Vec::new();
    let mut any_list = false;
    for (idx, line) in paragraph.split('\n').enumerate() {
        if idx > 0 {
            out.push('\n');
        }
        let len = line.chars().count() as u32;
        let line_end = line_start + len;
        let was_fenced = fence.is_some();
        Fence::track(&mut fence, line);
        let selected =
            line_start <= end && start <= line_end && !(end > start && end == line_start);
        let is_list = !was_fenced
            && fence.is_none()
            && matches!(
                LineMarker::of(line),
                Some((LineMarker::Bullet | LineMarker::Numbered { .. }, _))
            );
        if selected && is_list {
            any_list = true;
            let indent = (line.len() - line.trim_start_matches(' ').len()) as u32;
            let target = if outdent {
                indent.saturating_sub(LIST_INDENT - indent % LIST_INDENT)
            } else {
                (indent - indent % LIST_INDENT + LIST_INDENT).min(deepest)
            };
            let target = if outdent {
                target.min(indent)
            } else {
                target.max(indent)
            };
            for _ in 0..target {
                out.push(' ');
            }
            out.push_str(&line[indent as usize..]);
            shifts.push((line_start, indent, target));
        } else {
            out.push_str(line);
        }
        line_start = line_end + 1;
    }
    if !any_list {
        return None;
    }
    let map = |position: u32| -> u32 {
        let mut delta: i64 = 0;
        for &(line_start, old, new) in &shifts {
            if position < line_start {
                break;
            }
            let offset = position - line_start;
            if offset < old {
                return (i64::from(line_start) + delta + i64::from(offset.min(new))) as u32;
            }
            delta += i64::from(new) - i64::from(old);
        }
        (i64::from(position) + delta) as u32
    };
    Some((out, map(start), map(end)))
}

fn split_on_new_blank_lines(prefix: &str, replacement: &str, suffix: &str) -> Vec<String> {
    if !replacement.contains('\n') {
        return vec![format!("{prefix}{replacement}{suffix}")];
    }

    let mut fence = fence_state_at_end(prefix);
    let mut out: Vec<String> = Vec::new();
    let mut current = prefix.to_string();
    let mut rep = replacement;

    if fence.is_none() && current.ends_with('\n') && rep.starts_with('\n') {
        current.pop();
        out.push(current);
        current = String::new();
        rep = &rep[1..];
    }

    let mut line_start_in_current = current.rfind('\n').map_or(0, |p| p + 1);
    let mut idx = 0usize;
    let bytes = rep.as_bytes();
    while idx < bytes.len() {
        if bytes[idx] == b'\n' {
            let line = &current[line_start_in_current..];
            Fence::track(&mut fence, line);
            if fence.is_none() && idx + 1 < bytes.len() && bytes[idx + 1] == b'\n' {
                out.push(current);
                current = String::new();
                line_start_in_current = 0;
                idx += 2;
                continue;
            }
            current.push('\n');
            line_start_in_current = current.len();
            idx += 1;
        } else {
            let ch = rep[idx..].chars().next().expect("valid utf-8 boundary");
            current.push(ch);
            idx += ch.len_utf8();
        }
    }

    if fence.is_none() && current.ends_with('\n') && suffix.starts_with('\n') {
        current.pop();
        out.push(current);
        out.push(suffix[1..].to_string());
    } else {
        current.push_str(suffix);
        out.push(current);
    }

    out
}

fn caret_in_pieces(up_to_caret: &[String], pieces: &[String], ids: &[Id]) -> Option<DocumentCaret> {
    let index = up_to_caret.len().checked_sub(1)?;
    if pieces.len() > up_to_caret.len() {
        return ids
            .get(index + 1)
            .map(|block_id| DocumentCaret::BeforeBlock {
                block_id: *block_id,
            });
    }
    ids.get(index).map(|block_id| DocumentCaret::InBlock {
        block_id: *block_id,
        offset: up_to_caret[index].chars().count() as u32,
    })
}

fn fence_state_at_end(text: &str) -> Option<Fence> {
    let mut fence: Option<Fence> = None;
    let mut parts = text.split('\n').peekable();
    while let Some(line) = parts.next() {
        if parts.peek().is_some() {
            Fence::track(&mut fence, line);
        }
    }
    fence
}

fn strip_leading_spaces(line: &str, count: usize) -> Option<&str> {
    if line.len() < count || !line.as_bytes()[..count].iter().all(|&b| b == b' ') {
        return None;
    }
    Some(&line[count..])
}

pub(crate) struct ParagraphSource<'a> {
    segment: &'a str,
    content: String,
    prefix_len: u32,
    total_len: u32,
    cursor: u32,
    raw_to_seg: Vec<u32>,
}

impl<'a> ParagraphSource<'a> {
    pub(crate) fn new(segment: &'a str, depth: u32, prefix_len: u32, content: String) -> Self {
        let total_len = segment.chars().count() as u32;
        let cursor = prefix_len.min(total_len);
        let raw_to_seg = raw_to_segment_offsets(segment, depth, cursor);
        Self {
            segment,
            content,
            prefix_len,
            total_len,
            cursor,
            raw_to_seg,
        }
    }

    fn to_seg(&self, raw: u32) -> u32 {
        self.raw_to_seg[(raw as usize).min(self.raw_to_seg.len() - 1)]
    }
}

pub fn build_paragraph_layout(
    segment: &str,
    depth: u32,
    prefix_len: u32,
    spans: &[RenderedSpan],
    kind: &BlockKind,
) -> ParagraphLayout {
    let source = ParagraphSource::new(
        segment,
        depth,
        prefix_len,
        unformat_block_segment(segment, depth),
    );
    layout_paragraph(&source, spans, kind)
}

fn layout_paragraph(
    source: &ParagraphSource<'_>,
    spans: &[RenderedSpan],
    kind: &BlockKind,
) -> ParagraphLayout {
    let segment = source.segment;
    let prefix_len = source.prefix_len;
    let total_len = source.total_len;
    if total_len == 0 {
        return ParagraphLayout {
            runs: Vec::new(),
            lines: Vec::new(),
        };
    }

    if matches!(kind, BlockKind::Divider) {
        return ParagraphLayout {
            runs: vec![DocumentRun {
                start: 0,
                len: total_len,
                style: RunStyle::Marker,
                hidden_when_inactive: true,
            }],
            lines: Vec::new(),
        };
    }

    if matches!(kind, BlockKind::CodeBlock { .. }) {
        return ParagraphLayout {
            runs: build_code_block_runs(segment, prefix_len),
            lines: Vec::new(),
        };
    }

    let mut runs = Vec::new();
    let cursor = source.cursor;
    let mut prefix_line = None;
    if cursor >= 2 {
        let indent = cursor - 2;
        for (start, len, style) in [
            (0, indent, RunStyle::Marker),
            (indent, 1, RunStyle::Bullet),
            (indent + 1, 1, RunStyle::Plain),
        ] {
            if len > 0 {
                runs.push(DocumentRun {
                    start,
                    len,
                    style,
                    hidden_when_inactive: false,
                });
            }
        }
        let first_line_len = segment
            .split('\n')
            .next()
            .map_or(0, |line| line.chars().count() as u32);
        prefix_line = Some(DocumentLine {
            start: 0,
            len: first_line_len,
            kind: LineKind::ListItem {
                level: list_level(indent),
                indent,
                marker: 2,
                ordered: false,
                checked: None,
            },
        });
    }

    let mut content_runs = Vec::new();
    let mut raw_offset: u32 = 0;
    for span in spans {
        emit_span_runs(span, &mut raw_offset, &mut content_runs);
    }

    let marks = line_marks(&source.content);
    let overrides: Vec<(u32, u32, RunStyle, bool)> = marks
        .iter()
        .filter_map(|mark| match mark.kind {
            LineMarkKind::Line(_) => Some((mark.start, mark.marker_len, RunStyle::Marker, true)),
            LineMarkKind::List {
                ordered: false,
                indent,
                ..
            } => Some((mark.start + indent, 1, RunStyle::Bullet, false)),
            LineMarkKind::List { ordered: true, .. } => None,
        })
        .collect();
    let content_runs = restyle_ranges(content_runs, &overrides);
    let to_seg = |raw: u32| source.to_seg(raw);

    let mut last_seg = cursor;
    for run in content_runs {
        let mapped_start = to_seg(run.start);
        let mapped_end = to_seg(run.start + run.len);
        if mapped_start > last_seg {
            runs.push(DocumentRun {
                start: last_seg,
                len: mapped_start - last_seg,
                style: RunStyle::Plain,
                hidden_when_inactive: false,
            });
        }
        if mapped_end > mapped_start {
            runs.push(DocumentRun {
                start: mapped_start,
                len: mapped_end - mapped_start,
                style: run.style,
                hidden_when_inactive: run.hidden_when_inactive,
            });
            last_seg = mapped_end;
        }
    }
    if last_seg < total_len {
        runs.push(DocumentRun {
            start: last_seg,
            len: total_len - last_seg,
            style: RunStyle::Plain,
            hidden_when_inactive: false,
        });
    }

    let lines = prefix_line
        .into_iter()
        .chain(marks.into_iter().map(|mark| {
            let start = to_seg(mark.start);
            let kind = match mark.kind {
                LineMarkKind::Line(kind) => kind,
                LineMarkKind::List {
                    indent,
                    ordered,
                    checked,
                } => LineKind::ListItem {
                    level: list_level(indent),
                    indent,
                    marker: mark.marker_len - indent,
                    ordered,
                    checked,
                },
            };
            DocumentLine {
                start,
                len: to_seg(mark.start + mark.len) - start,
                kind,
            }
        }))
        .collect();
    ParagraphLayout { runs, lines }
}

struct LineMark {
    start: u32,
    len: u32,
    marker_len: u32,
    kind: LineMarkKind,
}

enum LineMarkKind {
    Line(LineKind),
    List {
        indent: u32,
        ordered: bool,
        checked: Option<bool>,
    },
}

fn checkbox_state(after_bullet: &str) -> Option<bool> {
    if after_bullet.starts_with("[ ] ") {
        Some(false)
    } else if after_bullet.starts_with("[x] ") || after_bullet.starts_with("[X] ") {
        Some(true)
    } else {
        None
    }
}

fn line_marks(content: &str) -> Vec<LineMark> {
    let mut marks = Vec::new();
    let mut fence: Option<Fence> = None;
    let mut line_start: u32 = 0;
    for line in content.split('\n') {
        let len = line.chars().count() as u32;
        let was_fenced = fence.is_some();
        Fence::track(&mut fence, line);
        let marker = if was_fenced || fence.is_some() {
            None
        } else {
            LineMarker::of(line)
        };
        let (kind, extra_marker) = match marker {
            Some((LineMarker::Heading { level }, _)) => (
                Some(LineMarkKind::Line(LineKind::Heading { level })),
                0usize,
            ),
            Some((LineMarker::Quote, _)) => (Some(LineMarkKind::Line(LineKind::Quote)), 0usize),
            Some((LineMarker::Bullet, marker_len)) => {
                let indent = line.len() as u32 - line.trim_start_matches(' ').len() as u32;
                let checked = checkbox_state(&line[marker_len..]);
                let extra = if checked.is_some() { 4 } else { 0 };
                (
                    Some(LineMarkKind::List {
                        indent,
                        ordered: false,
                        checked,
                    }),
                    extra,
                )
            }
            Some((LineMarker::Numbered { .. }, _)) => (
                Some(LineMarkKind::List {
                    indent: line.len() as u32 - line.trim_start_matches(' ').len() as u32,
                    ordered: true,
                    checked: None,
                }),
                0usize,
            ),
            None => (None, 0usize),
        };
        if let (Some(kind), Some((_, marker_len))) = (kind, marker) {
            marks.push(LineMark {
                start: line_start,
                len,
                marker_len: (marker_len + extra_marker) as u32,
                kind,
            });
        }
        line_start += len + 1;
    }
    marks
}

fn raw_to_segment_offsets(segment: &str, depth: u32, cursor: u32) -> Vec<u32> {
    let cont_spaces = if depth == 0 {
        0
    } else {
        ((depth + 1) * 2) as usize
    };
    let body_chars: Vec<char> = slice_chars(segment, cursor as usize).chars().collect();
    let mut seg_pos: usize = 0;
    let mut raw_to_seg: Vec<u32> = Vec::with_capacity(body_chars.len() + 1);
    while seg_pos < body_chars.len() {
        raw_to_seg.push(cursor + seg_pos as u32);
        let ch = body_chars[seg_pos];
        seg_pos += 1;
        if ch == '\n' && cont_spaces > 0 {
            let remaining = body_chars.len() - seg_pos;
            if remaining >= cont_spaces
                && body_chars[seg_pos..seg_pos + cont_spaces]
                    .iter()
                    .all(|&c| c == ' ')
            {
                seg_pos += cont_spaces;
            }
        }
    }
    raw_to_seg.push(cursor + seg_pos as u32);
    raw_to_seg
}

fn build_code_block_runs(segment: &str, prefix_len: u32) -> Vec<DocumentRun> {
    let lines: Vec<&str> = segment.split('\n').collect();
    let last_idx = lines.len() - 1;
    let fence = lines
        .first()
        .and_then(|first| Fence::open(slice_chars(first, prefix_len as usize)));
    let mut runs = Vec::new();
    let mut pos: u32 = 0;
    for (idx, line) in lines.iter().enumerate() {
        let is_fence_line =
            idx == 0 || (idx == last_idx && fence.is_some_and(|fence| fence.closes(line)));
        let len = line.chars().count() as u32 + u32::from(idx < last_idx);
        if len > 0 {
            runs.push(DocumentRun {
                start: pos,
                len,
                style: if is_fence_line {
                    RunStyle::Marker
                } else {
                    RunStyle::Code
                },
                hidden_when_inactive: is_fence_line,
            });
        }
        pos += len;
    }
    runs
}

fn slice_chars(s: &str, start_char: usize) -> &str {
    match s.char_indices().nth(start_char) {
        Some((byte_idx, _)) => &s[byte_idx..],
        None => "",
    }
}

fn emit_span_runs(span: &RenderedSpan, offset: &mut u32, out: &mut Vec<DocumentRun>) {
    match span {
        RenderedSpan::Text(text) => {
            let len = text.chars().count() as u32;
            if len > 0 {
                out.push(DocumentRun {
                    start: *offset,
                    len,
                    style: RunStyle::Plain,
                    hidden_when_inactive: false,
                });
                *offset += len;
            }
        }
        RenderedSpan::Code(text) => {
            let total = text.chars().count() as u32;
            let ticks: String = text.chars().take_while(|c| *c == '`').collect();
            let tick_len = ticks.chars().count() as u32;
            if tick_len > 0 && tick_len * 2 < total && text.ends_with(&ticks) {
                let inner_len = total - tick_len * 2;
                out.push(DocumentRun {
                    start: *offset,
                    len: tick_len,
                    style: RunStyle::Marker,
                    hidden_when_inactive: true,
                });
                out.push(DocumentRun {
                    start: *offset + tick_len,
                    len: inner_len,
                    style: RunStyle::Code,
                    hidden_when_inactive: false,
                });
                out.push(DocumentRun {
                    start: *offset + tick_len + inner_len,
                    len: tick_len,
                    style: RunStyle::Marker,
                    hidden_when_inactive: true,
                });
            } else if total > 0 {
                out.push(DocumentRun {
                    start: *offset,
                    len: total,
                    style: RunStyle::Code,
                    hidden_when_inactive: false,
                });
            }
            *offset += total;
        }
        RenderedSpan::Bold { text, source } => {
            emit_wrapped_run(text, source, RunStyle::Bold, offset, out);
        }
        RenderedSpan::Italic { text, source } => {
            emit_wrapped_run(text, source, RunStyle::Italic, offset, out);
        }
        RenderedSpan::Strike { text, source } => {
            emit_wrapped_run(text, source, RunStyle::Strike, offset, out);
        }
        RenderedSpan::Highlight { text, source } => {
            emit_wrapped_run(text, source, RunStyle::Highlight, offset, out);
        }
        RenderedSpan::ExternalLink { label, url, source } => {
            let total = source.chars().count() as u32;
            let expected = format!("[{label}]({url})");
            if *source == expected {
                let label_len = label.chars().count() as u32;
                let suffix_len = total - 1 - label_len;
                out.push(DocumentRun {
                    start: *offset,
                    len: 1,
                    style: RunStyle::Marker,
                    hidden_when_inactive: true,
                });
                if label_len > 0 {
                    out.push(DocumentRun {
                        start: *offset + 1,
                        len: label_len,
                        style: RunStyle::ExternalLink { url: url.clone() },
                        hidden_when_inactive: false,
                    });
                }
                out.push(DocumentRun {
                    start: *offset + 1 + label_len,
                    len: suffix_len,
                    style: RunStyle::Marker,
                    hidden_when_inactive: true,
                });
            } else if total > 0 {
                out.push(DocumentRun {
                    start: *offset,
                    len: total,
                    style: RunStyle::ExternalLink { url: url.clone() },
                    hidden_when_inactive: false,
                });
            }
            *offset += total;
        }
        RenderedSpan::Task { source, .. } => {
            let len = source.chars().count() as u32;
            if len > 0 {
                out.push(DocumentRun {
                    start: *offset,
                    len,
                    style: RunStyle::Marker,
                    hidden_when_inactive: false,
                });
                *offset += len;
            }
        }
        RenderedSpan::PageLink {
            page_id,
            title,
            source,
            deleted,
        } => {
            let total = source.chars().count() as u32;
            let style = RunStyle::Link {
                page_id: *page_id,
                deleted: *deleted,
            };
            if *source == format!("[[{title}]]") {
                let title_len = title.chars().count() as u32;
                out.push(DocumentRun {
                    start: *offset,
                    len: 2,
                    style: RunStyle::Marker,
                    hidden_when_inactive: false,
                });
                out.push(DocumentRun {
                    start: *offset + 2,
                    len: title_len,
                    style,
                    hidden_when_inactive: false,
                });
                out.push(DocumentRun {
                    start: *offset + 2 + title_len,
                    len: 2,
                    style: RunStyle::Marker,
                    hidden_when_inactive: false,
                });
            } else if total > 0 {
                out.push(DocumentRun {
                    start: *offset,
                    len: total,
                    style,
                    hidden_when_inactive: false,
                });
            }
            *offset += total;
        }
        RenderedSpan::Tag {
            page_id,
            source,
            deleted,
            ..
        } => {
            let len = source.chars().count() as u32;
            if len > 0 {
                out.push(DocumentRun {
                    start: *offset,
                    len,
                    style: RunStyle::Tag {
                        page_id: *page_id,
                        deleted: *deleted,
                    },
                    hidden_when_inactive: false,
                });
                *offset += len;
            }
        }
        RenderedSpan::BlockRef {
            block_id, source, ..
        } => {
            let len = source.chars().count() as u32;
            if len > 0 {
                out.push(DocumentRun {
                    start: *offset,
                    len,
                    style: RunStyle::BlockRef {
                        block_id: *block_id,
                    },
                    hidden_when_inactive: false,
                });
                *offset += len;
            }
        }
    }
}

fn emit_wrapped_run(
    text: &str,
    source: &str,
    style: RunStyle,
    offset: &mut u32,
    out: &mut Vec<DocumentRun>,
) {
    let total = source.chars().count() as u32;
    let inner = text.chars().count() as u32;
    let marker = (total.saturating_sub(inner)) / 2;
    if marker > 0 && marker * 2 + inner == total {
        out.push(DocumentRun {
            start: *offset,
            len: marker,
            style: RunStyle::Marker,
            hidden_when_inactive: true,
        });
        if inner > 0 {
            out.push(DocumentRun {
                start: *offset + marker,
                len: inner,
                style,
                hidden_when_inactive: false,
            });
        }
        out.push(DocumentRun {
            start: *offset + marker + inner,
            len: marker,
            style: RunStyle::Marker,
            hidden_when_inactive: true,
        });
    } else if total > 0 {
        out.push(DocumentRun {
            start: *offset,
            len: total,
            style,
            hidden_when_inactive: false,
        });
    }
    *offset += total;
}

fn restyle_ranges(
    runs: Vec<DocumentRun>,
    overrides: &[(u32, u32, RunStyle, bool)],
) -> Vec<DocumentRun> {
    if overrides.is_empty() {
        return runs;
    }
    let mut out = Vec::with_capacity(runs.len() + overrides.len() * 2);
    let mut next = 0;
    for run in runs {
        let end = run.start + run.len;
        let mut pos = run.start;
        while next < overrides.len() && overrides[next].0 + overrides[next].1 <= pos {
            next += 1;
        }
        let mut index = next;
        while pos < end {
            match overrides.get(index) {
                Some((start, len, style, hidden)) if *start < end => {
                    if *start > pos {
                        out.push(DocumentRun {
                            start: pos,
                            len: start - pos,
                            style: run.style.clone(),
                            hidden_when_inactive: run.hidden_when_inactive,
                        });
                        pos = *start;
                    }
                    let override_end = (start + len).min(end);
                    if override_end > pos {
                        out.push(DocumentRun {
                            start: pos,
                            len: override_end - pos,
                            style: style.clone(),
                            hidden_when_inactive: *hidden,
                        });
                        pos = override_end;
                    }
                    index += 1;
                }
                _ => {
                    out.push(DocumentRun {
                        start: pos,
                        len: end - pos,
                        style: run.style.clone(),
                        hidden_when_inactive: run.hidden_when_inactive,
                    });
                    pos = end;
                }
            }
        }
    }
    out
}

fn touched_paragraph_bounds(
    base: &[DocumentBaseParagraph],
    edit_start: u32,
    edit_end: u32,
) -> (usize, usize) {
    let n = base.len();
    let mut first = 0usize;
    while first + 1 < n && base[first].end < edit_start && base[first + 1].start <= edit_start {
        first += 1;
    }
    let mut last = n - 1;
    while last > first && base[last].start > edit_end && base[last - 1].end >= edit_end {
        last -= 1;
    }
    (first, last)
}

fn segment_to_content_offset(segment: &str, depth: u32, prefix_len: u32, offset: u32) -> usize {
    let raw_to_seg = raw_to_segment_offsets(segment, depth, prefix_len);
    let content_len = raw_to_seg.len() - 1;
    raw_to_seg[..content_len].partition_point(|&seg| seg < offset)
}

fn content_before(
    segment: &str,
    content: &str,
    paragraph: &DocumentBaseParagraph,
    position: u32,
) -> String {
    if position >= paragraph.end {
        let kept_gap = (position - paragraph.end) as usize;
        return format!("{content}{}", "\n".repeat(kept_gap));
    }
    let local = position.saturating_sub(paragraph.start);
    let cut = segment_to_content_offset(segment, paragraph.depth, paragraph.prefix_len, local);
    content.chars().take(cut).collect()
}

fn content_after(
    segment: &str,
    content: &str,
    paragraph: &DocumentBaseParagraph,
    position: u32,
) -> String {
    if position <= paragraph.start {
        let kept_gap = (paragraph.start - position) as usize;
        return format!("{}{content}", "\n".repeat(kept_gap));
    }
    let local = (position - paragraph.start).min(paragraph.end - paragraph.start);
    let cut = segment_to_content_offset(segment, paragraph.depth, paragraph.prefix_len, local);
    content.chars().skip(cut).collect()
}

fn gap_insertion_target(
    base: &[DocumentBaseParagraph],
    edit_start: u32,
    edit_end: u32,
) -> Option<usize> {
    if edit_start != edit_end {
        return None;
    }
    base.windows(2)
        .position(|pair| pair[0].end < edit_start && edit_start < pair[1].start)
        .map(|i| i + 1)
}

struct ProjectedBlock {
    block: Block,
    depth: u32,
    spans: Vec<RenderedSpan>,
    rendered_content: String,
    segment: String,
    prefix_len: u32,
    start: u32,
    end: u32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MarkdownParagraph {
    pub start: u32,
    pub end: u32,
    pub style: DocumentParagraphStyle,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MarkdownHeading {
    pub level: u8,
    pub title: String,
    pub slug: String,
    pub offset: u32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MarkdownView {
    pub text: String,
    pub paragraphs: Vec<MarkdownParagraph>,
    pub headings: Vec<MarkdownHeading>,
}

pub fn markdown_paragraphs(markdown: &str) -> Vec<String> {
    split_markdown_blocks(markdown)
        .into_iter()
        .map(|block| block.trim_matches('\n').to_string())
        .filter(|block| !block.trim().is_empty())
        .collect()
}

struct ParagraphLookups {
    scope: LinkScope,
    titles: HashMap<Id, Option<derive::PageLookup>>,
    pages: HashMap<String, Option<Id>>,
}

impl ParagraphLookups {
    fn new(scope: LinkScope) -> Self {
        Self {
            scope,
            titles: HashMap::new(),
            pages: HashMap::new(),
        }
    }
}

#[derive(Default)]
struct HeadingSlugs {
    taken: HashSet<String>,
    repeats: HashMap<String, u32>,
}

impl HeadingSlugs {
    fn claim(&mut self, base: String) -> String {
        let mut slug = base.clone();
        while self.taken.contains(&slug) {
            let repeat = self.repeats.entry(base.clone()).or_insert(0);
            *repeat += 1;
            slug = format!("{base}-{repeat}");
        }
        self.taken.insert(slug.clone());
        slug
    }
}

pub fn heading_slug(title: &str) -> String {
    title
        .trim()
        .chars()
        .filter_map(|ch| {
            if ch.is_alphanumeric() || ch == '-' || ch == '_' {
                Some(ch.to_lowercase().collect::<String>())
            } else if ch == ' ' {
                Some("-".to_string())
            } else {
                None
            }
        })
        .collect()
}

pub fn find_in_markdown(text: &str, query: &str) -> Vec<(u32, u32)> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    parser::find_case_insensitive_matches(text, trimmed)
}

impl Store {
    pub fn document_mode_ops(&self, page_id: Id, document_mode: bool) -> Result<Vec<Op>> {
        let page = self
            .get_page(page_id)?
            .filter(|p| p.deleted_at.is_none())
            .ok_or(Error::NotFound(page_id))?;
        if document_mode && page.journal_day.is_some() {
            return Err(Error::JournalCannotBeDocument(page_id));
        }
        if page.document_mode == document_mode {
            return Ok(Vec::new());
        }
        Ok(vec![Op::SetPageDocumentMode {
            id: page_id,
            document_mode,
        }])
    }

    pub fn set_page_document_mode(
        &mut self,
        page_id: Id,
        document_mode: bool,
        meta: &TxMeta,
    ) -> Result<ApplyResult> {
        let ops = self.document_mode_ops(page_id, document_mode)?;
        if ops.is_empty() {
            return Ok(ApplyResult {
                txn_id: None,
                applied_ops: Vec::new(),
                inverse_ops: Vec::new(),
            });
        }
        self.apply_ops(&ops, meta)
    }

    pub fn caret_offset_in_base(
        &self,
        base: &[DocumentBaseParagraph],
        caret: DocumentCaret,
    ) -> Result<Option<u32>> {
        match caret {
            DocumentCaret::InBlock { block_id, offset } => {
                let Some(paragraph) = base.iter().find(|p| p.block_id == block_id) else {
                    return Ok(None);
                };
                let Some(block) = self.get_block(block_id)? else {
                    return Ok(None);
                };
                let mut title_cache = HashMap::new();
                let rendered = derive::render_content_with_cache(
                    self.conn(),
                    &mut title_cache,
                    &block.content,
                )?;
                let (segment, _) = format_block_segment(&rendered, paragraph.depth);
                Ok(Some(
                    paragraph.start
                        + document_text_offset(
                            &segment,
                            paragraph.depth,
                            paragraph.prefix_len,
                            offset,
                        ),
                ))
            }
            DocumentCaret::BeforeBlock { block_id } => Ok(base
                .iter()
                .find(|p| p.block_id == block_id)
                .and_then(|p| p.start.checked_sub(1))),
        }
    }

    pub fn read_document_patch(
        &self,
        page_id: Id,
        base: &[DocumentBaseParagraph],
        base_text_len: u32,
    ) -> Result<DocumentPatch> {
        Ok(document_patch(
            base,
            base_text_len,
            &self.read_document(page_id)?,
        ))
    }

    pub fn read_document(&self, page_id: Id) -> Result<DocumentView> {
        let page = self
            .get_page(page_id)?
            .filter(|p| p.deleted_at.is_none())
            .ok_or(Error::NotFound(page_id))?;
        let mut title_cache = HashMap::new();
        let (properties, text, projected) = self.project_document(page_id, &mut title_cache)?;
        let mut paragraphs = Vec::with_capacity(projected.len());
        for item in projected {
            let kind = parser::classify_block(&item.rendered_content);
            let task_state = parser::parse_task_state(&item.rendered_content);
            let source = ParagraphSource::new(
                &item.segment,
                item.depth,
                item.prefix_len,
                item.rendered_content.clone(),
            );
            let layout = layout_paragraph(&source, &item.spans, &kind);
            let (tables, diagrams, images) =
                self.rich_blocks(&source, &mut title_cache, LinkScope::Graph)?;
            paragraphs.push(DocumentParagraph {
                block_id: item.block.id,
                depth: item.depth,
                version: item.block.version,
                start: item.start,
                end: item.end,
                prefix_len: item.prefix_len,
                text_hash: hash_segment(&item.segment),
                kind,
                task_state,
                runs: layout.runs,
                lines: layout.lines,
                tables,
                diagrams,
                images,
            });
        }
        Ok(DocumentView {
            page,
            properties,
            text,
            paragraphs,
        })
    }

    pub fn style_document_paragraph(
        &self,
        segment: &str,
        depth: u32,
    ) -> Result<DocumentParagraphStyle> {
        self.style_paragraph(segment, depth, &mut ParagraphLookups::new(LinkScope::Graph))
    }

    fn style_paragraph(
        &self,
        segment: &str,
        depth: u32,
        lookups: &mut ParagraphLookups,
    ) -> Result<DocumentParagraphStyle> {
        let prefix = if depth > 0 {
            format!("{}- ", "  ".repeat(depth as usize))
        } else {
            String::new()
        };
        let prefix_len = if depth > 0 && segment.starts_with(&prefix) {
            prefix.chars().count() as u32
        } else {
            0
        };
        let content = unformat_block_segment(segment, depth);
        let mut spans =
            derive::render_spans_in(self.conn(), &mut lookups.titles, &content, lookups.scope)?;
        for span in &mut spans {
            match span {
                RenderedSpan::PageLink { page_id, title, .. }
                | RenderedSpan::Tag { page_id, title, .. }
                    if page_id.is_none() =>
                {
                    let known = match lookups.pages.get(title.as_str()) {
                        Some(known) => *known,
                        None => {
                            let found = self.get_page_by_title(title)?.map(|page| page.id);
                            lookups.pages.insert(title.clone(), found);
                            found
                        }
                    };
                    if known.is_some() {
                        *page_id = known;
                    }
                }
                _ => {}
            }
        }
        let kind = parser::classify_block(&content);
        let task_state = parser::parse_task_state(&content);
        let source = ParagraphSource::new(segment, depth, prefix_len, content);
        let layout = layout_paragraph(&source, &spans, &kind);
        let (tables, diagrams, images) =
            self.rich_blocks(&source, &mut lookups.titles, lookups.scope)?;
        Ok(DocumentParagraphStyle {
            kind,
            task_state,
            depth,
            prefix_len,
            runs: layout.runs,
            lines: layout.lines,
            tables,
            diagrams,
            images,
        })
    }

    pub fn render_markdown_properties(&self, property_lines: &str) -> Result<Vec<BlockProp>> {
        let mut title_cache = HashMap::new();
        Ok(derive::render_block_props_and_body(self.conn(), &mut title_cache, property_lines)?.0)
    }

    pub fn render_markdown(&self, markdown: &str) -> Result<MarkdownView> {
        let mut text = String::with_capacity(markdown.len());
        let mut paragraphs = Vec::new();
        let mut headings = Vec::new();
        let mut slugs = HeadingSlugs::default();
        let mut lookups = ParagraphLookups::new(LinkScope::File);
        let mut offset: u32 = 0;
        for segment in markdown_paragraphs(markdown) {
            if !paragraphs.is_empty() {
                text.push_str("\n\n");
                offset += 2;
            }
            let style = self.style_paragraph(&segment, 0, &mut lookups)?;
            for line in &style.lines {
                let LineKind::Heading { level } = line.kind else {
                    continue;
                };
                let source: String = segment
                    .chars()
                    .skip((line.start + u32::from(level) + 1) as usize)
                    .take((line.len as usize).saturating_sub(usize::from(level) + 1))
                    .collect();
                let spans = derive::render_spans_in(
                    self.conn(),
                    &mut lookups.titles,
                    &source,
                    lookups.scope,
                )?;
                let title = display::block_display(&spans, &BlockKind::Paragraph)
                    .text()
                    .trim()
                    .to_string();
                let slug = slugs.claim(heading_slug(&title));
                headings.push(MarkdownHeading {
                    level,
                    title,
                    slug,
                    offset: offset + line.start,
                });
            }
            let len = segment.chars().count() as u32;
            paragraphs.push(MarkdownParagraph {
                start: offset,
                end: offset + len,
                style,
            });
            text.push_str(&segment);
            offset += len;
        }
        Ok(MarkdownView {
            text,
            paragraphs,
            headings,
        })
    }

    pub fn find_in_document(&self, page_id: Id, query: &str) -> Result<Vec<PageMatch>> {
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }
        let mut title_cache = HashMap::new();
        let (_, _, projected) = self.project_document(page_id, &mut title_cache)?;
        let mut out = Vec::new();
        for item in projected {
            for (rel_start, len) in parser::find_case_insensitive_matches(&item.segment, trimmed) {
                out.push(PageMatch {
                    block_id: item.block.id,
                    start: rel_start,
                    len,
                });
            }
        }
        Ok(out)
    }

    pub fn apply_document_edit(
        &mut self,
        page_id: Id,
        base: &[DocumentBaseParagraph],
        edit_start: u32,
        edit_end: u32,
        replacement: &str,
        meta: &TxMeta,
    ) -> Result<DocumentEditResult> {
        let _ = self
            .get_page(page_id)?
            .filter(|p| p.deleted_at.is_none())
            .ok_or(Error::NotFound(page_id))?;

        let normalized_rep = normalize_line_endings(replacement);
        let edit_end = edit_end.max(edit_start);

        if base.is_empty() {
            let parts = split_markdown_blocks(&normalized_rep);
            if parts.is_empty() {
                return Ok(DocumentEditResult::unchanged(None));
            }
            let mut caret = None;
            let mut ops = Vec::with_capacity(parts.len());
            let mut prev_key = self
                .list_children(page_id, None)?
                .last()
                .map(|block| block.order_key.clone());
            for part in parts {
                let key = order::between(prev_key.as_deref(), None)?;
                let id = Id::new();
                caret = Some(DocumentCaret::InBlock {
                    block_id: id,
                    offset: part.chars().count() as u32,
                });
                ops.push(Op::InsertBlock {
                    id,
                    page_id,
                    parent_id: None,
                    order_key: key.clone(),
                    content: part,
                });
                prev_key = Some(key);
            }
            let applied = self.apply_ops(&ops, meta)?;
            return Ok(DocumentEditResult { applied, caret });
        }

        if let Some(next) = gap_insertion_target(base, edit_start, edit_end) {
            return self.insert_paragraphs_before(page_id, &base[next], &normalized_rep, meta);
        }

        let (edit_start, edit_end) =
            self.widen_formatting_deletion(base, edit_start, edit_end, &normalized_rep)?;
        let (first_idx, last_idx) = touched_paragraph_bounds(base, edit_start, edit_end);
        let touched_base = &base[first_idx..=last_idx];

        let mut title_cache = HashMap::new();
        let mut touched_live: Vec<(Block, String, String)> = Vec::with_capacity(touched_base.len());
        for bp in touched_base {
            let block = self
                .get_block(bp.block_id)?
                .ok_or(Error::NotFound(bp.block_id))?;
            if block.deleted_at.is_some() {
                return Err(Error::DeletedEntity(bp.block_id));
            }
            if block.page_id != page_id {
                return Err(Error::BlocksOnDifferentPages {
                    block_id: bp.block_id,
                    page_id,
                });
            }
            if block.version != bp.version {
                return Err(Error::VersionMismatch {
                    id: bp.block_id,
                    expected: bp.version,
                    actual: block.version,
                });
            }
            let rendered =
                derive::render_content_with_cache(self.conn(), &mut title_cache, &block.content)?;
            let (segment, _) = format_block_segment(&rendered, bp.depth);
            touched_live.push((block, rendered, segment));
        }

        let first = &touched_live[0];
        let last = &touched_live[touched_live.len() - 1];
        let local_prefix = content_before(&first.2, &first.1, &touched_base[0], edit_start);
        let local_suffix = content_after(
            &last.2,
            &last.1,
            &touched_base[touched_base.len() - 1],
            edit_end.max(edit_start),
        );
        let rep_content = if touched_base[0].depth > 0 {
            nested_replacement_as_content(&normalized_rep, touched_base[0].depth)
        } else {
            normalized_rep.clone()
        };
        let new_contents = split_on_new_blank_lines(&local_prefix, &rep_content, &local_suffix);
        let up_to_caret = split_on_new_blank_lines(&local_prefix, &rep_content, "");

        let source_ids: Vec<Id> = touched_base.iter().map(|b| b.block_id).collect();
        let anchor_block = &touched_live[0].0;
        let anchor_rendered = &touched_live[0].1;

        if touched_base.len() == 1 && new_contents.len() == 1 {
            let caret = caret_in_pieces(&up_to_caret, &new_contents, &[anchor_block.id]);
            if new_contents[0] == *anchor_rendered {
                return Ok(DocumentEditResult::unchanged(caret));
            }
            let pinned = self.pin_links(&new_contents[0], &source_ids)?;
            let applied = self.apply_ops(
                &[Op::UpdateBlock {
                    id: anchor_block.id,
                    content: pinned,
                    expected_version: Some(anchor_block.version),
                }],
                meta,
            )?;
            return Ok(DocumentEditResult { applied, caret });
        }

        let mut ops: Vec<Op> = Vec::new();
        let deleted_blocks: Vec<&Block> = touched_live[1..].iter().map(|(b, _, _)| b).collect();
        let deleted_set: HashSet<Id> = deleted_blocks.iter().map(|b| b.id).collect();

        if new_contents[0] != *anchor_rendered {
            let pinned = self.pin_links(&new_contents[0], &source_ids)?;
            ops.push(Op::UpdateBlock {
                id: anchor_block.id,
                content: pinned,
                expected_version: Some(anchor_block.version),
            });
        }

        let mut tail_block = anchor_block.id;
        let mut piece_ids = vec![anchor_block.id];
        if new_contents.len() > 1 {
            let siblings = self.list_children(page_id, anchor_block.parent_id)?;
            let anchor_pos = siblings
                .iter()
                .position(|b| b.id == anchor_block.id)
                .ok_or(Error::NotFound(anchor_block.id))?;
            let next_sibling_key = siblings[anchor_pos + 1..]
                .iter()
                .find(|b| !deleted_set.contains(&b.id))
                .map(|b| b.order_key.clone());

            let mut prev_key = Some(anchor_block.order_key.clone());
            for content in &new_contents[1..] {
                let key = order::between(prev_key.as_deref(), next_sibling_key.as_deref())?;
                let pinned = self.pin_links(content, &source_ids)?;
                let id = Id::new();
                ops.push(Op::InsertBlock {
                    id,
                    page_id,
                    parent_id: anchor_block.parent_id,
                    order_key: key.clone(),
                    content: pinned,
                });
                tail_block = id;
                piece_ids.push(id);
                prev_key = Some(key);
            }
        }

        let mut adopted: Vec<Block> = Vec::new();
        if tail_block != anchor_block.id {
            adopted.extend(
                self.list_children(page_id, Some(anchor_block.id))?
                    .into_iter()
                    .filter(|child| !deleted_set.contains(&child.id)),
            );
        }
        for del in &deleted_blocks {
            adopted.extend(
                self.list_children(page_id, Some(del.id))?
                    .into_iter()
                    .filter(|child| !deleted_set.contains(&child.id)),
            );
        }
        let mut tail_last_child_key = if tail_block == anchor_block.id {
            self.list_children(page_id, Some(anchor_block.id))?
                .into_iter()
                .rfind(|c| !deleted_set.contains(&c.id))
                .map(|c| c.order_key)
        } else {
            None
        };
        for child in adopted {
            let key = order::between(tail_last_child_key.as_deref(), None)?;
            ops.push(Op::MoveBlock {
                id: child.id,
                page_id,
                parent_id: Some(tail_block),
                order_key: key.clone(),
                expected_version: Some(child.version),
            });
            tail_last_child_key = Some(key);
        }

        if !deleted_blocks.is_empty() {
            for del in deleted_blocks.iter().rev() {
                if del.parent_id.is_some_and(|p| deleted_set.contains(&p)) {
                    continue;
                }
                ops.push(Op::DeleteBlock {
                    id: del.id,
                    expected_version: Some(del.version),
                });
            }
        }

        let caret = caret_in_pieces(&up_to_caret, &new_contents, &piece_ids);
        let applied = self.apply_ops(&ops, meta)?;
        Ok(DocumentEditResult { applied, caret })
    }

    fn widen_formatting_deletion(
        &self,
        base: &[DocumentBaseParagraph],
        edit_start: u32,
        edit_end: u32,
        replacement: &str,
    ) -> Result<(u32, u32)> {
        let unchanged = Ok((edit_start, edit_end));
        if !replacement.is_empty() || edit_start == edit_end {
            return unchanged;
        }
        let Some(paragraph) = base
            .iter()
            .find(|p| p.depth > 0 && p.start <= edit_start && edit_end <= p.end)
        else {
            return unchanged;
        };
        let Some(block) = self.get_block(paragraph.block_id)? else {
            return unchanged;
        };
        if block.deleted_at.is_some() || block.version != paragraph.version {
            return unchanged;
        }
        let mut title_cache = HashMap::new();
        let rendered =
            derive::render_content_with_cache(self.conn(), &mut title_cache, &block.content)?;
        let (segment, _) = format_block_segment(&rendered, paragraph.depth);
        let local_start = edit_start - paragraph.start;
        let local_end = edit_end - paragraph.start;
        let widened = formatting_ranges(&segment, paragraph.depth, paragraph.prefix_len)
            .into_iter()
            .find(|(from, to)| *from <= local_start && local_end <= *to)
            .filter(|(from, _)| paragraph.start + from > 0)
            .map(|(from, to)| (paragraph.start + from - 1, paragraph.start + to));
        Ok(widened.unwrap_or((edit_start, edit_end)))
    }

    fn rich_blocks(
        &self,
        source: &ParagraphSource<'_>,
        title_cache: &mut HashMap<Id, Option<derive::PageLookup>>,
        scope: LinkScope,
    ) -> Result<(Vec<DocumentTable>, Vec<DocumentDiagram>, Vec<DocumentImage>)> {
        let (tables, diagrams) = parser::rich_blocks(&source.content);
        let images = parser::image_blocks(&source.content);
        if tables.is_empty() && diagrams.is_empty() && images.is_empty() {
            return Ok((Vec::new(), Vec::new(), Vec::new()));
        }
        let to_seg = |raw: usize| source.to_seg(raw as u32);
        let mut document_tables = Vec::with_capacity(tables.len());
        for table in tables {
            let mut rows = Vec::with_capacity(table.rows.len());
            for row in &table.rows {
                let mut cells = Vec::with_capacity(row.len());
                for cell in row {
                    let spans = derive::render_spans_in(self.conn(), title_cache, cell, scope)?;
                    cells.push(display::block_display(&spans, &BlockKind::Paragraph).text());
                }
                rows.push(cells);
            }
            let start = to_seg(table.start);
            document_tables.push(DocumentTable {
                start,
                len: to_seg(table.start + table.len) - start,
                alignments: table.alignments,
                rows,
            });
        }
        let document_diagrams = diagrams
            .into_iter()
            .map(|diagram| {
                let start = to_seg(diagram.start);
                DocumentDiagram {
                    start,
                    len: to_seg(diagram.start + diagram.len) - start,
                    language: diagram.language,
                    source: diagram.source,
                }
            })
            .collect();
        let document_images = images
            .into_iter()
            .map(|image| {
                let start = to_seg(image.start);
                DocumentImage {
                    start,
                    len: to_seg(image.start + image.len) - start,
                    alt: image.alt,
                    src: image.src,
                }
            })
            .collect();
        Ok((document_tables, document_diagrams, document_images))
    }

    fn insert_paragraphs_before(
        &mut self,
        page_id: Id,
        next: &DocumentBaseParagraph,
        replacement: &str,
        meta: &TxMeta,
    ) -> Result<DocumentEditResult> {
        let next_block = self
            .get_block(next.block_id)?
            .filter(|b| b.deleted_at.is_none() && b.page_id == page_id)
            .ok_or(Error::NotFound(next.block_id))?;
        let siblings = self.list_children(page_id, next_block.parent_id)?;
        let position = siblings
            .iter()
            .position(|b| b.id == next_block.id)
            .ok_or(Error::NotFound(next_block.id))?;
        let mut prev_key = position
            .checked_sub(1)
            .map(|i| siblings[i].order_key.clone());
        let trimmed = replacement.trim_matches('\n');
        let mut contents = split_markdown_blocks(trimmed);
        if contents.is_empty() {
            contents.push(String::new());
        }
        let mut ops = Vec::with_capacity(contents.len());
        let mut caret = None;
        for content in contents {
            let key = order::between(prev_key.as_deref(), Some(&next_block.order_key))?;
            let id = Id::new();
            caret = Some(DocumentCaret::InBlock {
                block_id: id,
                offset: content.chars().count() as u32,
            });
            ops.push(Op::InsertBlock {
                id,
                page_id,
                parent_id: next_block.parent_id,
                order_key: key.clone(),
                content,
            });
            prev_key = Some(key);
        }
        let applied = self.apply_ops(&ops, meta)?;
        Ok(DocumentEditResult { applied, caret })
    }

    fn project_document(
        &self,
        page_id: Id,
        title_cache: &mut HashMap<Id, Option<derive::PageLookup>>,
    ) -> Result<(Vec<BlockProp>, String, Vec<ProjectedBlock>)> {
        let mut items = self.walk_tree(page_id, None, true)?;
        let mut properties = Vec::new();
        let leads_with_metadata = items.first().is_some_and(|first| first.depth == 0)
            && items.get(1).is_none_or(|second| second.depth == 0);
        if leads_with_metadata {
            let (props, body) = derive::render_block_props_and_body(
                self.conn(),
                title_cache,
                &items[0].block.content,
            )?;
            if !props.is_empty() && body.is_some_and(|spans| spans.is_empty()) {
                properties = props;
                items.remove(0);
            }
        }
        let mut text = String::new();
        let mut scalar_pos: u32 = 0;
        let mut out = Vec::with_capacity(items.len());
        for (idx, item) in items.into_iter().enumerate() {
            if idx > 0 {
                if item.depth == 0 {
                    text.push_str("\n\n");
                    scalar_pos += 2;
                } else {
                    text.push('\n');
                    scalar_pos += 1;
                }
            }
            let spans = derive::render_spans(self.conn(), title_cache, &item.block.content)?;
            let rendered_content: String = spans.iter().map(RenderedSpan::source).collect();
            let (segment, prefix_len) = format_block_segment(&rendered_content, item.depth);
            let seg_len = segment.chars().count() as u32;
            let start = scalar_pos;
            let end = start + seg_len;
            text.push_str(&segment);
            scalar_pos = end;
            out.push(ProjectedBlock {
                block: item.block,
                depth: item.depth,
                spans,
                rendered_content,
                segment,
                prefix_len,
                start,
                end,
            });
        }
        Ok((properties, text, out))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(start: u32, len: u32, style: RunStyle, hidden: bool) -> DocumentRun {
        DocumentRun {
            start,
            len,
            style,
            hidden_when_inactive: hidden,
        }
    }

    fn coalesce_runs(runs: Vec<DocumentRun>) -> Vec<DocumentRun> {
        let mut merged: Vec<DocumentRun> = Vec::new();
        for r in runs {
            if let Some(last) = merged.last_mut()
                && last.start + last.len == r.start
                && last.style == r.style
                && last.hidden_when_inactive == r.hidden_when_inactive
            {
                last.len += r.len;
                continue;
            }
            merged.push(r);
        }
        merged
    }

    #[test]
    fn an_override_can_span_runs_and_later_overrides_still_apply() {
        let runs = vec![
            run(0, 2, RunStyle::Plain, false),
            run(2, 4, RunStyle::Bold, false),
            run(6, 4, RunStyle::Plain, false),
        ];
        let overrides = vec![
            (1, 3, RunStyle::Marker, true),
            (7, 1, RunStyle::Bullet, false),
        ];
        assert_eq!(
            coalesce_runs(restyle_ranges(runs, &overrides)),
            vec![
                run(0, 1, RunStyle::Plain, false),
                run(1, 3, RunStyle::Marker, true),
                run(4, 2, RunStyle::Bold, false),
                run(6, 1, RunStyle::Plain, false),
                run(7, 1, RunStyle::Bullet, false),
                run(8, 2, RunStyle::Plain, false),
            ]
        );
    }
}
