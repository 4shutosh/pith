use serde::{Deserialize, Serialize};

use crate::id::Id;
use crate::ops::Op;
use crate::snippet::Segment;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Origin {
    User,
    Agent,
    Import,
    Undo,
    Sync,
}

impl Origin {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::User => "user",
            Self::Agent => "agent",
            Self::Import => "import",
            Self::Undo => "undo",
            Self::Sync => "sync",
        }
    }

    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "user" => Some(Self::User),
            "agent" => Some(Self::Agent),
            "import" => Some(Self::Import),
            "undo" => Some(Self::Undo),
            "sync" => Some(Self::Sync),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TxMeta {
    pub origin: Origin,
    pub actor: String,
    pub session: Option<String>,
    pub summary: String,
    pub undo_group: Option<String>,
}

impl TxMeta {
    pub fn new(origin: Origin, actor: impl Into<String>, summary: impl Into<String>) -> Self {
        Self {
            origin,
            actor: actor.into(),
            session: None,
            summary: summary.into(),
            undo_group: None,
        }
    }

    pub fn with_session(mut self, session: impl Into<String>) -> Self {
        self.session = Some(session.into());
        self
    }

    pub fn with_undo_group(mut self, group: impl Into<String>) -> Self {
        self.undo_group = Some(group.into());
        self
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Page {
    pub id: Id,
    pub title: String,
    pub title_lower: String,
    pub journal_day: Option<i32>,
    pub document_mode: bool,
    pub favorite: bool,
    pub tracked: bool,
    pub default_tag: bool,
    pub show_linked_refs: bool,
    pub show_unlinked_refs: bool,
    pub created_at: i64,
    pub updated_at: i64,
    pub created_by: String,
    pub updated_by: String,
    pub deleted_at: Option<i64>,
    pub version: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct JournalActivity {
    pub journal_day: i32,
    pub page_id: Id,
    pub block_count: u32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PageSummary {
    pub page: Page,
    pub block_count: u64,
    pub backlink_count: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Block {
    pub id: Id,
    pub page_id: Id,
    pub parent_id: Option<Id>,
    pub order_key: String,
    pub content: String,
    pub collapsed: bool,
    pub created_at: i64,
    pub updated_at: i64,
    pub created_by: String,
    pub updated_by: String,
    pub deleted_at: Option<i64>,
    pub version: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TxnRecord {
    pub id: Id,
    pub ts: i64,
    pub origin: Origin,
    pub actor: String,
    pub session: Option<String>,
    pub summary: String,
    pub undoes: Option<Id>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OpRecord {
    pub txn_id: Id,
    pub seq: i64,
    pub forward: Op,
    pub inverse: Vec<Op>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ApplyResult {
    pub txn_id: Option<Id>,
    pub applied_ops: Vec<Op>,
    pub inverse_ops: Vec<Op>,
}

#[derive(Debug, Clone, PartialEq)]
pub enum SearchHit {
    Page {
        page_id: Id,
        title: String,
        highlighted_title: Vec<Segment>,
        journal_day: Option<i32>,
        backlink_count: u32,
        score: u32,
    },
    Block {
        block_id: Id,
        page_id: Id,
        page_title: String,
        page_journal_day: Option<i32>,
        breadcrumb: Vec<String>,
        snippet: Vec<Segment>,
        cursor: u32,
        score: u32,
    },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Backlink {
    pub block_id: Id,
    pub page_id: Id,
    pub page_title: String,
    pub kind: String,
    pub rendered_content: String,
    pub spans: Vec<RenderedSpan>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LinkedReferenceItem {
    pub block_id: Id,
    pub kind: String,
    pub ancestors: Vec<Crumb>,
    pub rows: Vec<FlatBlockRow>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LinkedReferenceGroup {
    pub page_id: Id,
    pub page_title: String,
    pub journal_day: Option<i32>,
    pub items: Vec<LinkedReferenceItem>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RenderedSpan {
    Text(String),
    Code(String),
    Bold {
        text: String,
        source: String,
    },
    Italic {
        text: String,
        source: String,
    },
    Strike {
        text: String,
        source: String,
    },
    Highlight {
        text: String,
        source: String,
    },
    ExternalLink {
        label: String,
        url: String,
        source: String,
    },
    Task {
        state: String,
        source: String,
    },
    PageLink {
        page_id: Option<Id>,
        title: String,
        source: String,
        deleted: bool,
    },
    Tag {
        page_id: Option<Id>,
        title: String,
        source: String,
        deleted: bool,
    },
    BlockRef {
        block_id: Id,
        text: String,
        source: String,
    },
}

impl RenderedSpan {
    pub fn source(&self) -> &str {
        match self {
            Self::Text(text) | Self::Code(text) => text,
            Self::Bold { source, .. }
            | Self::Italic { source, .. }
            | Self::Strike { source, .. }
            | Self::Highlight { source, .. }
            | Self::ExternalLink { source, .. }
            | Self::Task { source, .. }
            | Self::PageLink { source, .. }
            | Self::Tag { source, .. }
            | Self::BlockRef { source, .. } => source,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EditOutcome {
    pub result: ApplyResult,
    pub focus_block: Id,
    pub cursor: Option<u32>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PropRecord {
    pub block_id: Id,
    pub key: String,
    pub value: String,
    pub value_ref: Option<Id>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BlockKind {
    Paragraph,
    Heading {
        level: u8,
    },
    CodeBlock {
        language: Option<String>,
        code: String,
    },
    Quote,
    Divider,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BlockProp {
    pub key: String,
    pub value: String,
    pub value_spans: Vec<RenderedSpan>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FlatBlockRow {
    pub id: Id,
    pub page_id: Id,
    pub parent_id: Option<Id>,
    pub order_key: String,
    pub depth: u32,
    pub raw_content: String,
    pub rendered_content: String,
    pub spans: Vec<RenderedSpan>,
    pub kind: BlockKind,
    pub props: Vec<BlockProp>,
    pub body_spans: Option<Vec<RenderedSpan>>,
    pub display: crate::display::BlockDisplay,
    pub collapsed: bool,
    pub has_children: bool,
    pub task_rollup: Option<crate::tasks::TaskRollup>,
    pub version: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PageMatch {
    pub block_id: Id,
    pub start: u32,
    pub len: u32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BlockLocation {
    pub page_id: Id,
    pub visible_index: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PreviewLine {
    pub depth: u32,
    pub spans: Vec<RenderedSpan>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ContextLine {
    pub depth: u32,
    pub spans: Vec<RenderedSpan>,
    pub is_target: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BlockContext {
    pub page_id: Id,
    pub page_title: String,
    pub journal_day: Option<i32>,
    pub crumbs: Vec<String>,
    pub lines: Vec<ContextLine>,
    pub updated_at: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LinkPreview {
    pub title: String,
    pub deleted: bool,
    pub lines: Vec<PreviewLine>,
    pub total_blocks: u64,
    pub backlink_count: u64,
    pub parent_path: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UnlinkedRef {
    pub block_id: Id,
    pub page_id: Id,
    pub page_title: String,
    pub rendered_content: String,
    pub spans: Vec<RenderedSpan>,
    pub match_start: u32,
    pub match_len: u32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PageWindow {
    pub page: Page,
    pub total_visible: u64,
    pub offset: u64,
    pub rows: Vec<FlatBlockRow>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChangeEntry {
    pub seq: i64,
    pub txn_id: Id,
    pub ts: i64,
    pub origin: Origin,
    pub actor: String,
    pub summary: String,
    pub undoes: Option<Id>,
    pub touched_ids: Vec<Id>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChangeFeed {
    pub data_version: i64,
    pub latest_seq: i64,
    pub entries: Vec<ChangeEntry>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Crumb {
    pub block_id: Option<Id>,
    pub label: String,
}
