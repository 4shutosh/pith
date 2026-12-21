use std::sync::{Arc, Mutex};

use pith_core::display::{BlockDisplay, RunStyle};
use pith_core::journal::{
    format_journal_day, local_time_of_day, parse_iso_date, resolve_journal_date, shift_journal_date,
};
use pith_core::parser::ColumnAlign;
use pith_core::parser::{
    self, CompletionContext, CompletionKind, HighlightKind, InlineFormat, SlashClock, SlashCommand,
    highlight_ranges,
};
use pith_core::snippet::Segment;
use pith_core::{
    ApplyResult, Backlink, BlockContext, BlockKind, BlockLocation, BlockProp, ChangeCursor,
    ChangeEntry, ChangeFeed, ContextLine, DocumentBaseParagraph, DocumentDiagram, DocumentImage,
    DocumentLine, DocumentParagraph, DocumentParagraphStyle, DocumentRun, DocumentTable,
    DocumentView, DropPlacement, EditOutcome, Error, FlatBlockRow, GraphChanges, Id, LineKind,
    LinkPreview, LinkedReferenceGroup, LinkedReferenceItem, Op, Origin, Page, PageMatch,
    PageSummary, PageWindow, PreviewLine, RenderedSpan, SearchHit, Store, TaskCounts, TaskFilter,
    TaskItem, TaskRollup, TaskState, TrackedTag, TxMeta, UnlinkedRef, order,
};
use thiserror::Error;
use uuid::Uuid;

uniffi::setup_scaffolding!();

mod sync_setup;

#[derive(Debug, Error, uniffi::Error)]
pub enum FfiError {
    #[error("invalid id: {0}")]
    InvalidId(String),

    #[error("lock poisoned")]
    LockPoisoned,

    #[error("{code}: {message}")]
    Core { code: String, message: String },
}

impl From<Error> for FfiError {
    fn from(err: Error) -> Self {
        Self::Core {
            code: err.code().to_string(),
            message: err.to_string(),
        }
    }
}

impl From<pith_md::Error> for FfiError {
    fn from(err: pith_md::Error) -> Self {
        Self::Core {
            code: err.code().to_string(),
            message: err.to_string(),
        }
    }
}

impl From<pith_sync::SyncError> for FfiError {
    fn from(err: pith_sync::SyncError) -> Self {
        let code = match &err {
            pith_sync::SyncError::Core(core_err) => core_err.code(),
            pith_sync::SyncError::InvalidKey(_) => "sync_invalid_key",
            pith_sync::SyncError::FormatTooNew(_) => "sync_format_too_new",
            pith_sync::SyncError::LogTampered(_) => "sync_log_tampered",
            pith_sync::SyncError::SnapshotNotFound => "sync_snapshot_not_found",
            pith_sync::SyncError::DuplicateEntry(_) => "sync_duplicate_entry",
            pith_sync::SyncError::Transport(_) => "sync_transport",
            pith_sync::SyncError::Compression(_) => "sync_compression",
            pith_sync::SyncError::Json(_) => "sync_json",
        };
        Self::Core {
            code: code.to_string(),
            message: err.to_string(),
        }
    }
}

impl From<pith_sync::TransportError> for FfiError {
    fn from(err: pith_sync::TransportError) -> Self {
        Self::Core {
            code: "sync_transport".to_string(),
            message: err.to_string(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiSyncStatus {
    pub enabled: bool,
    pub graph_id: Option<String>,
    pub device_id: Option<String>,
    pub pulled_seq: i64,
    pub snapshot_seq: i64,
    pub pending_count: u64,
    pub conflict_count: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiSyncConflict {
    pub seq: i64,
    pub ts: i64,
    pub txn_id: String,
    pub kind: String,
    pub entity_id: String,
    pub copy_id: Option<String>,
    pub target_block_id: String,
    pub preview: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FfiSyncOutcome {
    Synced {
        pulled: u64,
        pushed: u64,
        rebase_count: u64,
        snapshot_uploaded: bool,
    },
    Diverged {
        seq: i64,
        remote_device: String,
    },
    Unauthorized,
    Forbidden,
    LogPruned,
    TooLarge,
    QuotaExceeded,
    Refused {
        code: u16,
    },
    FormatTooNew {
        version: u32,
    },
    LogTampered,
    BackedOff {
        retry_at_ms: u64,
    },
    Offline {
        message: String,
    },
}

impl From<pith_sync::SyncOutcome> for FfiSyncOutcome {
    fn from(outcome: pith_sync::SyncOutcome) -> Self {
        match outcome {
            pith_sync::SyncOutcome::Synced {
                pulled,
                pushed,
                rebase_count,
                snapshot_uploaded,
            } => Self::Synced {
                pulled: pulled as u64,
                pushed: pushed as u64,
                rebase_count: rebase_count as u64,
                snapshot_uploaded,
            },
            pith_sync::SyncOutcome::Diverged {
                seq, remote_device, ..
            } => Self::Diverged {
                seq,
                remote_device: remote_device.to_string(),
            },
            pith_sync::SyncOutcome::Unauthorized => Self::Unauthorized,
            pith_sync::SyncOutcome::Forbidden => Self::Forbidden,
            pith_sync::SyncOutcome::LogPruned => Self::LogPruned,
            pith_sync::SyncOutcome::TooLarge => Self::TooLarge,
            pith_sync::SyncOutcome::QuotaExceeded => Self::QuotaExceeded,
            pith_sync::SyncOutcome::Refused(code) => Self::Refused { code },
            pith_sync::SyncOutcome::FormatTooNew(version) => Self::FormatTooNew { version },
            pith_sync::SyncOutcome::LogTampered => Self::LogTampered,
            pith_sync::SyncOutcome::BackedOff { retry_at_ms } => Self::BackedOff { retry_at_ms },
            pith_sync::SyncOutcome::Offline(message) => Self::Offline { message },
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FfiWriter {
    User,
    Agent,
}

impl From<FfiWriter> for Origin {
    fn from(writer: FfiWriter) -> Self {
        match writer {
            FfiWriter::User => Self::User,
            FfiWriter::Agent => Self::Agent,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FfiOrigin {
    User,
    Agent,
    Import,
    Undo,
    Sync,
}

impl From<Origin> for FfiOrigin {
    fn from(origin: Origin) -> Self {
        match origin {
            Origin::User => Self::User,
            Origin::Agent => Self::Agent,
            Origin::Import => Self::Import,
            Origin::Undo => Self::Undo,
            Origin::Sync => Self::Sync,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiTxMeta {
    pub writer: FfiWriter,
    pub actor: String,
    pub session: Option<String>,
    pub summary: String,
    pub undo_group: Option<String>,
}

impl From<FfiTxMeta> for TxMeta {
    fn from(meta: FfiTxMeta) -> Self {
        let mut out = TxMeta::new(meta.writer.into(), meta.actor, meta.summary);
        if let Some(session) = meta.session {
            out = out.with_session(session);
        }
        if let Some(group) = meta.undo_group {
            out = out.with_undo_group(group);
        }
        out
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiPage {
    pub id: String,
    pub title: String,
    pub journal_day: Option<i32>,
    pub document_mode: bool,
    pub favorite: bool,
    pub tracked: bool,
    pub default_tag: bool,
    pub show_linked_refs: bool,
    pub show_unlinked_refs: bool,
    pub version: i64,
    pub updated_at: i64,
}

impl From<Page> for FfiPage {
    fn from(page: Page) -> Self {
        Self {
            id: page.id.to_string(),
            title: page.title,
            journal_day: page.journal_day,
            document_mode: page.document_mode,
            favorite: page.favorite,
            tracked: page.tracked,
            default_tag: page.default_tag,
            show_linked_refs: page.show_linked_refs,
            show_unlinked_refs: page.show_unlinked_refs,
            version: page.version,
            updated_at: page.updated_at,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiJournalDay {
    pub date: String,
    pub page_id: String,
    pub block_count: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiPageSummary {
    pub page: FfiPage,
    pub block_count: u64,
    pub backlink_count: u64,
}

impl From<PageSummary> for FfiPageSummary {
    fn from(summary: PageSummary) -> Self {
        Self {
            page: summary.page.into(),
            block_count: summary.block_count,
            backlink_count: summary.backlink_count,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FfiBlockKind {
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

impl From<BlockKind> for FfiBlockKind {
    fn from(kind: BlockKind) -> Self {
        match kind {
            BlockKind::Paragraph => Self::Paragraph,
            BlockKind::Heading { level } => Self::Heading { level },
            BlockKind::CodeBlock { language, code } => Self::CodeBlock { language, code },
            BlockKind::Quote => Self::Quote,
            BlockKind::Divider => Self::Divider,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiBlockProp {
    pub key: String,
    pub value: String,
    pub value_spans: Vec<FfiSpan>,
}

impl From<BlockProp> for FfiBlockProp {
    fn from(prop: BlockProp) -> Self {
        Self {
            key: prop.key,
            value: prop.value,
            value_spans: prop.value_spans.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiFlatBlockRow {
    pub id: String,
    pub page_id: String,
    pub parent_id: Option<String>,
    pub order_key: String,
    pub depth: u32,
    pub raw_content: String,
    pub rendered_content: String,
    pub spans: Vec<FfiSpan>,
    pub kind: FfiBlockKind,
    pub props: Vec<FfiBlockProp>,
    pub display: FfiBlockDisplay,
    pub collapsed: bool,
    pub has_children: bool,
    pub task_rollup: Option<FfiTaskRollup>,
    pub version: i64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct FfiTaskRollup {
    pub done: u32,
    pub total: u32,
}

impl From<TaskRollup> for FfiTaskRollup {
    fn from(rollup: TaskRollup) -> Self {
        Self {
            done: rollup.done,
            total: rollup.total,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FfiTaskState {
    Todo,
    Doing,
    Waiting,
    Done,
    Canceled,
}

impl From<TaskState> for FfiTaskState {
    fn from(state: TaskState) -> Self {
        match state {
            TaskState::Todo => Self::Todo,
            TaskState::Doing => Self::Doing,
            TaskState::Waiting => Self::Waiting,
            TaskState::Done => Self::Done,
            TaskState::Canceled => Self::Canceled,
        }
    }
}

impl From<FfiTaskState> for TaskState {
    fn from(state: FfiTaskState) -> Self {
        match state {
            FfiTaskState::Todo => Self::Todo,
            FfiTaskState::Doing => Self::Doing,
            FfiTaskState::Waiting => Self::Waiting,
            FfiTaskState::Done => Self::Done,
            FfiTaskState::Canceled => Self::Canceled,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FfiDropPlacement {
    Before,
    After,
    Inside,
}

impl From<FfiDropPlacement> for DropPlacement {
    fn from(placement: FfiDropPlacement) -> Self {
        match placement {
            FfiDropPlacement::Before => Self::Before,
            FfiDropPlacement::After => Self::After,
            FfiDropPlacement::Inside => Self::Inside,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, uniffi::Record)]
pub struct FfiTaskCounts {
    pub open: u32,
    pub todo: u32,
    pub doing: u32,
    pub waiting: u32,
    pub done: u32,
    pub canceled: u32,
}

impl From<TaskCounts> for FfiTaskCounts {
    fn from(counts: TaskCounts) -> Self {
        Self {
            open: counts.open(),
            todo: counts.todo,
            doing: counts.doing,
            waiting: counts.waiting,
            done: counts.done,
            canceled: counts.canceled,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiTagSuggestion {
    pub page: FfiPage,
    pub uses: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiTaskTags {
    pub own: Vec<String>,
    pub inherited: Vec<String>,
    pub fallback: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiTaskOverview {
    pub tags: Vec<FfiTrackedTag>,
    pub counts: FfiTaskCounts,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiTrackedTag {
    pub page: FfiPage,
    pub counts: FfiTaskCounts,
}

impl From<TrackedTag> for FfiTrackedTag {
    fn from(tag: TrackedTag) -> Self {
        Self {
            page: tag.page.into(),
            counts: tag.counts.into(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiTaskPage {
    pub items: Vec<FfiTaskItem>,
    pub total: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiTaskItem {
    pub row: FfiFlatBlockRow,
    pub state: FfiTaskState,
    pub tag_ids: Vec<String>,
    pub own_tag_ids: Vec<String>,
    pub crumbs: Vec<FfiCrumb>,
    pub updated_at: i64,
    pub page_journal_day: Option<i32>,
}

impl From<TaskItem> for FfiTaskItem {
    fn from(item: TaskItem) -> Self {
        Self {
            row: item.row.into(),
            state: item.state.into(),
            tag_ids: item.tags.into_iter().map(|id| id.to_string()).collect(),
            own_tag_ids: item.own_tags.into_iter().map(|id| id.to_string()).collect(),
            updated_at: item.updated_at,
            page_journal_day: item.page_journal_day,
            crumbs: item
                .crumbs
                .into_iter()
                .map(|c| FfiCrumb {
                    block_id: c.block_id.map(|id| id.to_string()),
                    label: c.label,
                })
                .collect(),
        }
    }
}

impl From<FlatBlockRow> for FfiFlatBlockRow {
    fn from(row: FlatBlockRow) -> Self {
        Self {
            id: row.id.to_string(),
            page_id: row.page_id.to_string(),
            parent_id: row.parent_id.map(|id| id.to_string()),
            order_key: row.order_key,
            depth: row.depth,
            raw_content: row.raw_content,
            rendered_content: row.rendered_content,
            spans: row.spans.into_iter().map(Into::into).collect(),
            kind: row.kind.into(),
            props: row.props.into_iter().map(Into::into).collect(),
            display: row.display.into(),
            collapsed: row.collapsed,
            has_children: row.has_children,
            task_rollup: row.task_rollup.map(Into::into),
            version: row.version,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FfiRunStyle {
    Plain,
    Marker,
    Bullet,
    Code,
    Bold,
    Italic,
    Strike,
    Highlight,
    ExternalLink {
        url: String,
    },
    Link {
        page_id: Option<String>,
        deleted: bool,
    },
    Tag {
        page_id: Option<String>,
        deleted: bool,
    },
    BlockRef {
        block_id: String,
    },
}

impl From<RunStyle> for FfiRunStyle {
    fn from(style: RunStyle) -> Self {
        match style {
            RunStyle::Plain => Self::Plain,
            RunStyle::Marker => Self::Marker,
            RunStyle::Bullet => Self::Bullet,
            RunStyle::Code => Self::Code,
            RunStyle::Bold => Self::Bold,
            RunStyle::Italic => Self::Italic,
            RunStyle::Strike => Self::Strike,
            RunStyle::Highlight => Self::Highlight,
            RunStyle::ExternalLink { url } => Self::ExternalLink { url },
            RunStyle::Link { page_id, deleted } => Self::Link {
                page_id: page_id.map(|id| id.to_string()),
                deleted,
            },
            RunStyle::Tag { page_id, deleted } => Self::Tag {
                page_id: page_id.map(|id| id.to_string()),
                deleted,
            },
            RunStyle::BlockRef { block_id } => Self::BlockRef {
                block_id: block_id.to_string(),
            },
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDisplayRun {
    pub display: String,
    pub source: String,
    pub style: FfiRunStyle,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiBlockDisplay {
    pub task_state: Option<String>,
    pub prefix: String,
    pub runs: Vec<FfiDisplayRun>,
}

impl From<BlockDisplay> for FfiBlockDisplay {
    fn from(display: BlockDisplay) -> Self {
        Self {
            task_state: display.task_state,
            prefix: display.prefix,
            runs: display
                .runs
                .into_iter()
                .map(|run| FfiDisplayRun {
                    display: run.display,
                    source: run.source,
                    style: run.style.into(),
                })
                .collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiPageMatch {
    pub block_id: String,
    pub start: u32,
    pub len: u32,
}

impl From<PageMatch> for FfiPageMatch {
    fn from(m: PageMatch) -> Self {
        Self {
            block_id: m.block_id.to_string(),
            start: m.start,
            len: m.len,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiBlockLocation {
    pub page_id: String,
    pub visible_index: u64,
}

impl From<BlockLocation> for FfiBlockLocation {
    fn from(loc: BlockLocation) -> Self {
        Self {
            page_id: loc.page_id.to_string(),
            visible_index: loc.visible_index,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiPreviewLine {
    pub depth: u32,
    pub spans: Vec<FfiSpan>,
}

impl From<PreviewLine> for FfiPreviewLine {
    fn from(line: PreviewLine) -> Self {
        Self {
            depth: line.depth,
            spans: line.spans.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiContextLine {
    pub depth: u32,
    pub spans: Vec<FfiSpan>,
    pub is_target: bool,
}

impl From<ContextLine> for FfiContextLine {
    fn from(line: ContextLine) -> Self {
        Self {
            depth: line.depth,
            spans: line.spans.into_iter().map(Into::into).collect(),
            is_target: line.is_target,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiBlockContext {
    pub page_id: String,
    pub page_title: String,
    pub journal_day: Option<i32>,
    pub crumbs: Vec<String>,
    pub lines: Vec<FfiContextLine>,
    pub updated_at: i64,
}

impl From<BlockContext> for FfiBlockContext {
    fn from(context: BlockContext) -> Self {
        Self {
            page_id: context.page_id.to_string(),
            page_title: context.page_title,
            journal_day: context.journal_day,
            crumbs: context.crumbs,
            lines: context.lines.into_iter().map(Into::into).collect(),
            updated_at: context.updated_at,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiLinkPreview {
    pub title: String,
    pub deleted: bool,
    pub lines: Vec<FfiPreviewLine>,
    pub total_blocks: u64,
    pub backlink_count: u64,
    pub parent_path: Vec<String>,
}

impl From<LinkPreview> for FfiLinkPreview {
    fn from(p: LinkPreview) -> Self {
        Self {
            title: p.title,
            deleted: p.deleted,
            lines: p.lines.into_iter().map(Into::into).collect(),
            total_blocks: p.total_blocks,
            backlink_count: p.backlink_count,
            parent_path: p.parent_path,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiUnlinkedRef {
    pub block_id: String,
    pub page_id: String,
    pub page_title: String,
    pub rendered_content: String,
    pub spans: Vec<FfiSpan>,
    pub match_start: u32,
    pub match_len: u32,
}

impl From<UnlinkedRef> for FfiUnlinkedRef {
    fn from(r: UnlinkedRef) -> Self {
        Self {
            block_id: r.block_id.to_string(),
            page_id: r.page_id.to_string(),
            page_title: r.page_title,
            rendered_content: r.rendered_content,
            spans: r.spans.into_iter().map(Into::into).collect(),
            match_start: r.match_start,
            match_len: r.match_len,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiPageWindow {
    pub page: FfiPage,
    pub total_visible: u64,
    pub offset: u64,
    pub rows: Vec<FfiFlatBlockRow>,
}

impl From<PageWindow> for FfiPageWindow {
    fn from(window: PageWindow) -> Self {
        Self {
            page: window.page.into(),
            total_visible: window.total_visible,
            offset: window.offset,
            rows: window.rows.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FfiOp {
    CreatePage {
        id: String,
        title: String,
        journal_day: Option<i32>,
        document_mode: bool,
    },
    RenamePage {
        id: String,
        title: String,
        expected_version: Option<i64>,
    },
    DeletePage {
        id: String,
        expected_version: Option<i64>,
    },
    RestorePage {
        id: String,
    },
    InsertBlock {
        id: String,
        page_id: String,
        parent_id: Option<String>,
        order_key: String,
        content: String,
    },
    UpdateBlock {
        id: String,
        content: String,
        expected_version: Option<i64>,
    },
    MoveBlock {
        id: String,
        page_id: String,
        parent_id: Option<String>,
        order_key: String,
        expected_version: Option<i64>,
    },
    DeleteBlock {
        id: String,
        expected_version: Option<i64>,
    },
    RestoreBlock {
        id: String,
    },
    SetCollapsed {
        id: String,
        collapsed: bool,
    },
    SetPageFavorite {
        id: String,
        favorite: bool,
    },
    SetPageShowLinkedRefs {
        id: String,
        show: bool,
    },
    SetPageShowUnlinkedRefs {
        id: String,
        show: bool,
    },
}

impl TryFrom<FfiOp> for Op {
    type Error = FfiError;

    fn try_from(op: FfiOp) -> Result<Self, Self::Error> {
        Ok(match op {
            FfiOp::CreatePage {
                id,
                title,
                journal_day,
                document_mode,
            } => Self::CreatePage {
                id: parse_id(&id)?,
                title,
                journal_day,
                document_mode,
            },
            FfiOp::RenamePage {
                id,
                title,
                expected_version,
            } => Self::RenamePage {
                id: parse_id(&id)?,
                title,
                expected_version,
            },
            FfiOp::DeletePage {
                id,
                expected_version,
            } => Self::DeletePage {
                id: parse_id(&id)?,
                expected_version,
            },
            FfiOp::RestorePage { id } => Self::RestorePage { id: parse_id(&id)? },
            FfiOp::InsertBlock {
                id,
                page_id,
                parent_id,
                order_key,
                content,
            } => Self::InsertBlock {
                id: parse_id(&id)?,
                page_id: parse_id(&page_id)?,
                parent_id: parent_id.as_deref().map(parse_id).transpose()?,
                order_key,
                content,
            },
            FfiOp::UpdateBlock {
                id,
                content,
                expected_version,
            } => Self::UpdateBlock {
                id: parse_id(&id)?,
                content,
                expected_version,
            },
            FfiOp::MoveBlock {
                id,
                page_id,
                parent_id,
                order_key,
                expected_version,
            } => Self::MoveBlock {
                id: parse_id(&id)?,
                page_id: parse_id(&page_id)?,
                parent_id: parent_id.as_deref().map(parse_id).transpose()?,
                order_key,
                expected_version,
            },
            FfiOp::DeleteBlock {
                id,
                expected_version,
            } => Self::DeleteBlock {
                id: parse_id(&id)?,
                expected_version,
            },
            FfiOp::RestoreBlock { id } => Self::RestoreBlock { id: parse_id(&id)? },
            FfiOp::SetCollapsed { id, collapsed } => Self::SetCollapsed {
                id: parse_id(&id)?,
                collapsed,
            },
            FfiOp::SetPageFavorite { id, favorite } => Self::SetPageFavorite {
                id: parse_id(&id)?,
                favorite,
            },
            FfiOp::SetPageShowLinkedRefs { id, show } => Self::SetPageShowLinkedRefs {
                id: parse_id(&id)?,
                show,
            },
            FfiOp::SetPageShowUnlinkedRefs { id, show } => Self::SetPageShowUnlinkedRefs {
                id: parse_id(&id)?,
                show,
            },
        })
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiApplyResult {
    pub txn_id: Option<String>,
    pub applied_count: u32,
    pub pages_changed: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FfiDocumentCaret {
    InBlock { block_id: String, offset: u32 },
    BeforeBlock { block_id: String },
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDocumentEdit {
    pub start: u32,
    pub end: u32,
    pub replacement: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDocumentPatch {
    pub page: FfiPage,
    pub properties: Vec<FfiBlockProp>,
    pub first: u32,
    pub removed: u32,
    pub paragraphs: Vec<FfiDocumentParagraph>,
    pub text_start: u32,
    pub text_end: u32,
    pub text: String,
}

impl From<pith_core::DocumentPatch> for FfiDocumentPatch {
    fn from(patch: pith_core::DocumentPatch) -> Self {
        FfiDocumentPatch {
            page: patch.page.into(),
            properties: patch.properties.into_iter().map(Into::into).collect(),
            first: patch.first,
            removed: patch.removed,
            paragraphs: patch.paragraphs.into_iter().map(Into::into).collect(),
            text_start: patch.text_start,
            text_end: patch.text_end,
            text: patch.text,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDocumentEditResult {
    pub applied: FfiApplyResult,
    pub caret: Option<FfiDocumentCaret>,
    pub caret_offset: Option<u32>,
    pub patch: Option<FfiDocumentPatch>,
}

impl From<pith_core::DocumentEditResult> for FfiDocumentEditResult {
    fn from(result: pith_core::DocumentEditResult) -> Self {
        FfiDocumentEditResult {
            patch: None,
            caret_offset: None,
            applied: result.applied.into(),
            caret: result.caret.map(|caret| match caret {
                pith_core::DocumentCaret::InBlock { block_id, offset } => {
                    FfiDocumentCaret::InBlock {
                        block_id: block_id.to_string(),
                        offset,
                    }
                }
                pith_core::DocumentCaret::BeforeBlock { block_id } => {
                    FfiDocumentCaret::BeforeBlock {
                        block_id: block_id.to_string(),
                    }
                }
            }),
        }
    }
}

impl From<ApplyResult> for FfiApplyResult {
    fn from(res: ApplyResult) -> Self {
        Self {
            txn_id: res.txn_id.map(|id| id.to_string()),
            applied_count: res.applied_ops.len() as u32,
            pages_changed: res.applied_ops.iter().any(|op| {
                matches!(
                    op,
                    Op::CreatePage { .. }
                        | Op::RenamePage { .. }
                        | Op::DeletePage { .. }
                        | Op::RestorePage { .. }
                )
            }),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FfiSearchHit {
    Page {
        page_id: String,
        title: String,
        highlighted_title: Vec<FfiSegment>,
        journal_day: Option<i32>,
        backlink_count: u32,
        score: u32,
    },
    Block {
        block_id: String,
        page_id: String,
        page_title: String,
        page_journal_day: Option<i32>,
        breadcrumb: Vec<String>,
        snippet: Vec<FfiSegment>,
        cursor: u32,
        score: u32,
    },
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiSegment {
    pub text: String,
    pub highlighted: bool,
}

impl From<Segment> for FfiSegment {
    fn from(segment: Segment) -> Self {
        Self {
            text: segment.text,
            highlighted: segment.highlighted,
        }
    }
}

impl From<SearchHit> for FfiSearchHit {
    fn from(hit: SearchHit) -> Self {
        match hit {
            SearchHit::Page {
                page_id,
                title,
                highlighted_title,
                journal_day,
                backlink_count,
                score,
            } => Self::Page {
                page_id: page_id.to_string(),
                title,
                highlighted_title: highlighted_title.into_iter().map(Into::into).collect(),
                journal_day,
                backlink_count,
                score,
            },
            SearchHit::Block {
                block_id,
                page_id,
                page_title,
                page_journal_day,
                breadcrumb,
                snippet,
                cursor,
                score,
            } => Self::Block {
                block_id: block_id.to_string(),
                page_id: page_id.to_string(),
                page_title,
                page_journal_day,
                breadcrumb,
                snippet: snippet.into_iter().map(Into::into).collect(),
                cursor,
                score,
            },
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiBacklink {
    pub block_id: String,
    pub page_id: String,
    pub page_title: String,
    pub kind: String,
    pub rendered_content: String,
    pub spans: Vec<FfiSpan>,
}

impl From<Backlink> for FfiBacklink {
    fn from(b: Backlink) -> Self {
        Self {
            block_id: b.block_id.to_string(),
            page_id: b.page_id.to_string(),
            page_title: b.page_title,
            kind: b.kind,
            rendered_content: b.rendered_content,
            spans: b.spans.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiLinkedReferenceItem {
    pub block_id: String,
    pub kind: String,
    pub ancestors: Vec<FfiCrumb>,
    pub rows: Vec<FfiFlatBlockRow>,
}

impl From<LinkedReferenceItem> for FfiLinkedReferenceItem {
    fn from(item: LinkedReferenceItem) -> Self {
        Self {
            block_id: item.block_id.to_string(),
            kind: item.kind,
            ancestors: item
                .ancestors
                .into_iter()
                .map(|c| FfiCrumb {
                    block_id: c.block_id.map(|id| id.to_string()),
                    label: c.label,
                })
                .collect(),
            rows: item.rows.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiLinkedReferenceGroup {
    pub page_id: String,
    pub page_title: String,
    pub journal_day: Option<i32>,
    pub items: Vec<FfiLinkedReferenceItem>,
}

impl From<LinkedReferenceGroup> for FfiLinkedReferenceGroup {
    fn from(group: LinkedReferenceGroup) -> Self {
        Self {
            page_id: group.page_id.to_string(),
            page_title: group.page_title,
            journal_day: group.journal_day,
            items: group.items.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FfiSpan {
    Text {
        text: String,
    },
    Code {
        text: String,
    },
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
        page_id: Option<String>,
        title: String,
        source: String,
        deleted: bool,
    },
    Tag {
        page_id: Option<String>,
        title: String,
        source: String,
        deleted: bool,
    },
    BlockRef {
        block_id: String,
        text: String,
        source: String,
    },
}

impl From<RenderedSpan> for FfiSpan {
    fn from(span: RenderedSpan) -> Self {
        match span {
            RenderedSpan::Text(text) => Self::Text { text },
            RenderedSpan::Code(text) => Self::Code { text },
            RenderedSpan::Bold { text, source } => Self::Bold { text, source },
            RenderedSpan::Italic { text, source } => Self::Italic { text, source },
            RenderedSpan::Strike { text, source } => Self::Strike { text, source },
            RenderedSpan::Highlight { text, source } => Self::Highlight { text, source },
            RenderedSpan::ExternalLink { label, url, source } => {
                Self::ExternalLink { label, url, source }
            }
            RenderedSpan::Task { state, source } => Self::Task { state, source },
            RenderedSpan::PageLink {
                page_id,
                title,
                source,
                deleted,
            } => Self::PageLink {
                page_id: page_id.map(|id| id.to_string()),
                title,
                source,
                deleted,
            },
            RenderedSpan::Tag {
                page_id,
                title,
                source,
                deleted,
            } => Self::Tag {
                page_id: page_id.map(|id| id.to_string()),
                title,
                source,
                deleted,
            },
            RenderedSpan::BlockRef {
                block_id,
                text,
                source,
            } => Self::BlockRef {
                block_id: block_id.to_string(),
                text,
                source,
            },
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiEditOutcome {
    pub txn_id: Option<String>,
    pub focus_block_id: String,
    pub cursor: Option<u32>,
}

impl From<EditOutcome> for FfiEditOutcome {
    fn from(outcome: EditOutcome) -> Self {
        Self {
            txn_id: outcome.result.txn_id.map(|id| id.to_string()),
            focus_block_id: outcome.focus_block.to_string(),
            cursor: outcome.cursor,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiChangeEntry {
    pub seq: i64,
    pub txn_id: String,
    pub ts: i64,
    pub origin: FfiOrigin,
    pub actor: String,
    pub summary: String,
    pub undoes: Option<String>,
    pub touched_ids: Vec<String>,
}

impl From<ChangeEntry> for FfiChangeEntry {
    fn from(entry: ChangeEntry) -> Self {
        Self {
            seq: entry.seq,
            txn_id: entry.txn_id.to_string(),
            ts: entry.ts,
            origin: entry.origin.into(),
            actor: entry.actor,
            summary: entry.summary,
            undoes: entry.undoes.map(|id| id.to_string()),
            touched_ids: entry
                .touched_ids
                .into_iter()
                .map(|id| id.to_string())
                .collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiChangeFeed {
    pub data_version: i64,
    pub latest_seq: i64,
    pub entries: Vec<FfiChangeEntry>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct FfiChangeCursor {
    pub txn_seq: i64,
    pub view_seq: i64,
    pub rebase_epoch: i64,
}

impl From<ChangeCursor> for FfiChangeCursor {
    fn from(cursor: ChangeCursor) -> Self {
        Self {
            txn_seq: cursor.txn_seq,
            view_seq: cursor.view_seq,
            rebase_epoch: cursor.rebase_epoch,
        }
    }
}

impl From<FfiChangeCursor> for ChangeCursor {
    fn from(cursor: FfiChangeCursor) -> Self {
        Self {
            txn_seq: cursor.txn_seq,
            view_seq: cursor.view_seq,
            rebase_epoch: cursor.rebase_epoch,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiGraphChanges {
    pub cursor: FfiChangeCursor,
    pub reload_all: bool,
    pub pages: Vec<String>,
    pub restructured_pages: Vec<String>,
    pub stale_blocks: Vec<String>,
    pub tasks_changed: bool,
}

impl From<GraphChanges> for FfiGraphChanges {
    fn from(changes: GraphChanges) -> Self {
        let strings = |ids: Vec<Id>| ids.into_iter().map(|id| id.to_string()).collect();
        Self {
            cursor: changes.cursor.into(),
            reload_all: changes.reload_all,
            pages: strings(changes.pages),
            restructured_pages: strings(changes.restructured_pages),
            stale_blocks: strings(changes.stale_blocks),
            tasks_changed: changes.tasks_changed,
        }
    }
}

impl From<ChangeFeed> for FfiChangeFeed {
    fn from(feed: ChangeFeed) -> Self {
        Self {
            data_version: feed.data_version,
            latest_seq: feed.latest_seq,
            entries: feed.entries.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiSkippedCounts {
    pub built_in_or_hidden: u64,
    pub recycled_or_deleted: u64,
    pub views: u64,
    pub assets: u64,
    pub whiteboards: u64,
    pub properties: u64,
    pub history: u64,
    pub files: u64,
    pub kv: u64,
    pub other: u64,
}

impl From<pith_md::SkippedCounts> for FfiSkippedCounts {
    fn from(s: pith_md::SkippedCounts) -> Self {
        Self {
            built_in_or_hidden: s.built_in_or_hidden as u64,
            recycled_or_deleted: s.recycled_or_deleted as u64,
            views: s.views as u64,
            assets: s.assets as u64,
            whiteboards: s.whiteboards as u64,
            properties: s.properties as u64,
            history: s.history as u64,
            files: s.files as u64,
            kv: s.kv as u64,
            other: s.other as u64,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiUnresolvedRef {
    pub source_block: String,
    pub kind: String,
    pub target: String,
}

impl From<pith_md::UnresolvedRef> for FfiUnresolvedRef {
    fn from(r: pith_md::UnresolvedRef) -> Self {
        Self {
            source_block: r.source_block,
            kind: r.kind,
            target: r.target,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDowngradeSample {
    pub kind: String,
    pub count: u64,
    pub samples: Vec<String>,
}

impl From<pith_md::DowngradeSample> for FfiDowngradeSample {
    fn from(d: pith_md::DowngradeSample) -> Self {
        Self {
            kind: d.kind,
            count: d.count as u64,
            samples: d.samples,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDocumentRun {
    pub start: u32,
    pub len: u32,
    pub style: FfiRunStyle,
    pub hidden_when_inactive: bool,
}

impl From<DocumentRun> for FfiDocumentRun {
    fn from(r: DocumentRun) -> Self {
        Self {
            start: r.start,
            len: r.len,
            style: r.style.into(),
            hidden_when_inactive: r.hidden_when_inactive,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FfiColumnAlign {
    Default,
    Left,
    Center,
    Right,
}

impl From<ColumnAlign> for FfiColumnAlign {
    fn from(align: ColumnAlign) -> Self {
        match align {
            ColumnAlign::Default => Self::Default,
            ColumnAlign::Left => Self::Left,
            ColumnAlign::Center => Self::Center,
            ColumnAlign::Right => Self::Right,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDocumentTable {
    pub start: u32,
    pub len: u32,
    pub alignments: Vec<FfiColumnAlign>,
    pub rows: Vec<Vec<String>>,
}

impl From<DocumentTable> for FfiDocumentTable {
    fn from(table: DocumentTable) -> Self {
        Self {
            start: table.start,
            len: table.len,
            alignments: table.alignments.into_iter().map(Into::into).collect(),
            rows: table.rows,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDocumentDiagram {
    pub start: u32,
    pub len: u32,
    pub language: String,
    pub source: String,
}

impl From<DocumentDiagram> for FfiDocumentDiagram {
    fn from(diagram: DocumentDiagram) -> Self {
        Self {
            start: diagram.start,
            len: diagram.len,
            language: diagram.language,
            source: diagram.source,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDocumentImage {
    pub start: u32,
    pub len: u32,
    pub alt: String,
    pub src: String,
}

impl From<DocumentImage> for FfiDocumentImage {
    fn from(image: DocumentImage) -> Self {
        Self {
            start: image.start,
            len: image.len,
            alt: image.alt,
            src: image.src,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FfiLineKind {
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

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDocumentLine {
    pub start: u32,
    pub len: u32,
    pub kind: FfiLineKind,
}

impl From<DocumentLine> for FfiDocumentLine {
    fn from(line: DocumentLine) -> Self {
        Self {
            start: line.start,
            len: line.len,
            kind: match line.kind {
                LineKind::Heading { level } => FfiLineKind::Heading { level },
                LineKind::Quote => FfiLineKind::Quote,
                LineKind::ListItem {
                    level,
                    indent,
                    marker,
                    ordered,
                    checked,
                } => FfiLineKind::ListItem {
                    level,
                    indent,
                    marker,
                    ordered,
                    checked,
                },
            },
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDocumentParagraph {
    pub block_id: String,
    pub depth: u32,
    pub version: i64,
    pub start: u32,
    pub end: u32,
    pub prefix_len: u32,
    pub text_hash: u64,
    pub kind: FfiBlockKind,
    pub task_state: Option<String>,
    pub runs: Vec<FfiDocumentRun>,
    pub lines: Vec<FfiDocumentLine>,
    pub tables: Vec<FfiDocumentTable>,
    pub diagrams: Vec<FfiDocumentDiagram>,
    pub images: Vec<FfiDocumentImage>,
}

impl From<DocumentParagraph> for FfiDocumentParagraph {
    fn from(p: DocumentParagraph) -> Self {
        Self {
            block_id: p.block_id.to_string(),
            depth: p.depth,
            version: p.version,
            start: p.start,
            end: p.end,
            prefix_len: p.prefix_len,
            text_hash: p.text_hash,
            kind: p.kind.into(),
            task_state: p.task_state,
            runs: p.runs.into_iter().map(Into::into).collect(),
            lines: p.lines.into_iter().map(Into::into).collect(),
            tables: p.tables.into_iter().map(Into::into).collect(),
            diagrams: p.diagrams.into_iter().map(Into::into).collect(),
            images: p.images.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDocumentView {
    pub page: FfiPage,
    pub properties: Vec<FfiBlockProp>,
    pub text: String,
    pub paragraphs: Vec<FfiDocumentParagraph>,
}

impl From<DocumentView> for FfiDocumentView {
    fn from(v: DocumentView) -> Self {
        Self {
            page: v.page.into(),
            properties: v.properties.into_iter().map(Into::into).collect(),
            text: v.text,
            paragraphs: v.paragraphs.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiDocumentParagraphStyle {
    pub kind: FfiBlockKind,
    pub task_state: Option<String>,
    pub depth: u32,
    pub prefix_len: u32,
    pub runs: Vec<FfiDocumentRun>,
    pub lines: Vec<FfiDocumentLine>,
    pub tables: Vec<FfiDocumentTable>,
    pub diagrams: Vec<FfiDocumentDiagram>,
    pub images: Vec<FfiDocumentImage>,
}

impl From<DocumentParagraphStyle> for FfiDocumentParagraphStyle {
    fn from(s: DocumentParagraphStyle) -> Self {
        Self {
            kind: s.kind.into(),
            task_state: s.task_state,
            depth: s.depth,
            prefix_len: s.prefix_len,
            runs: s.runs.into_iter().map(Into::into).collect(),
            lines: s.lines.into_iter().map(Into::into).collect(),
            tables: s.tables.into_iter().map(Into::into).collect(),
            diagrams: s.diagrams.into_iter().map(Into::into).collect(),
            images: s.images.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiMarkdownParagraph {
    pub start: u32,
    pub end: u32,
    pub style: FfiDocumentParagraphStyle,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiMarkdownHeading {
    pub level: u8,
    pub title: String,
    pub slug: String,
    pub offset: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiMarkdownFile {
    pub properties: Vec<FfiBlockProp>,
    pub text: String,
    pub paragraphs: Vec<FfiMarkdownParagraph>,
    pub headings: Vec<FfiMarkdownHeading>,
}

impl From<pith_md::MarkdownFile> for FfiMarkdownFile {
    fn from(file: pith_md::MarkdownFile) -> Self {
        Self {
            properties: file.properties.into_iter().map(Into::into).collect(),
            text: file.view.text,
            paragraphs: file
                .view
                .paragraphs
                .into_iter()
                .map(|paragraph| FfiMarkdownParagraph {
                    start: paragraph.start,
                    end: paragraph.end,
                    style: paragraph.style.into(),
                })
                .collect(),
            headings: file
                .view
                .headings
                .into_iter()
                .map(|heading| FfiMarkdownHeading {
                    level: heading.level,
                    title: heading.title,
                    slug: heading.slug,
                    offset: heading.offset,
                })
                .collect(),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct FfiTextMatch {
    pub start: u32,
    pub len: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiMarkdownImportReport {
    pub files_scanned: u64,
    pub pages_imported: u64,
    pub pages_already_present: u64,
    pub blocks_imported: u64,
    pub txns_written: u64,
    pub skipped_files: u64,
    pub title_collisions: Vec<String>,
    pub frontmatter_warnings: Vec<String>,
    pub rewritten_links: Vec<String>,
    pub dry_run: bool,
}

impl From<pith_md::MarkdownImportReport> for FfiMarkdownImportReport {
    fn from(r: pith_md::MarkdownImportReport) -> Self {
        Self {
            files_scanned: r.files_scanned as u64,
            pages_imported: r.pages_imported as u64,
            pages_already_present: r.pages_already_present as u64,
            blocks_imported: r.blocks_imported as u64,
            txns_written: r.txns_written as u64,
            skipped_files: r.skipped_files as u64,
            title_collisions: r.title_collisions,
            frontmatter_warnings: r.frontmatter_warnings,
            rewritten_links: r.rewritten_links,
            dry_run: r.dry_run,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiImportReport {
    pub schema_major: i64,
    pub schema_minor: i64,
    pub dry_run: bool,
    pub pages_imported: u64,
    pub journals_imported: u64,
    pub blocks_imported: u64,
    pub collapsed_applied: u64,
    pub favorites_applied: u64,
    pub pages_already_present: u64,
    pub blocks_already_present: u64,
    pub txns_written: u64,
    pub skipped: FfiSkippedCounts,
    pub unresolved_refs: Vec<FfiUnresolvedRef>,
    pub downgraded: Vec<FfiDowngradeSample>,
}

impl From<pith_md::ImportReport> for FfiImportReport {
    fn from(r: pith_md::ImportReport) -> Self {
        Self {
            schema_major: r.schema_major,
            schema_minor: r.schema_minor,
            dry_run: r.dry_run,
            pages_imported: r.pages_imported as u64,
            journals_imported: r.journals_imported as u64,
            blocks_imported: r.blocks_imported as u64,
            collapsed_applied: r.collapsed_applied as u64,
            favorites_applied: r.favorites_applied as u64,
            pages_already_present: r.pages_already_present as u64,
            blocks_already_present: r.blocks_already_present as u64,
            txns_written: r.txns_written as u64,
            skipped: r.skipped.into(),
            unresolved_refs: r.unresolved_refs.into_iter().map(Into::into).collect(),
            downgraded: r.downgraded.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiExportReport {
    pub pages_exported: u64,
    pub journals_exported: u64,
    pub blocks_exported: u64,
    pub files_written: u64,
}

impl From<pith_md::ExportReport> for FfiExportReport {
    fn from(r: pith_md::ExportReport) -> Self {
        Self {
            pages_exported: r.pages_exported as u64,
            journals_exported: r.journals_exported as u64,
            blocks_exported: r.blocks_exported as u64,
            files_written: r.files_written as u64,
        }
    }
}

#[uniffi::export(callback_interface)]
pub trait FfiProgressCallback: Send + Sync {
    fn on_progress(&self, done: u64, total: u64) -> bool;
}

#[derive(uniffi::Object)]
pub struct PithGraph {
    store: Mutex<Store>,
    backoff: Mutex<pith_sync::BackoffState>,
}

#[uniffi::export]
impl PithGraph {
    #[uniffi::constructor]
    pub fn open(path: String) -> Result<Arc<Self>, FfiError> {
        let store = Store::open(path)?;
        Ok(Arc::new(Self {
            store: Mutex::new(store),
            backoff: Mutex::new(pith_sync::BackoffState::new()),
        }))
    }

    #[uniffi::constructor]
    pub fn open_in_memory() -> Result<Arc<Self>, FfiError> {
        let store = Store::open_in_memory()?;
        Ok(Arc::new(Self {
            store: Mutex::new(store),
            backoff: Mutex::new(pith_sync::BackoffState::new()),
        }))
    }

    pub fn sync_status(&self) -> Result<FfiSyncStatus, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        let Some(state) = store.sync_state()? else {
            return Ok(FfiSyncStatus {
                enabled: false,
                graph_id: None,
                device_id: None,
                pulled_seq: 0,
                snapshot_seq: 0,
                pending_count: 0,
                conflict_count: 0,
            });
        };
        let pending_count = store.pending_entries(10_000)?.len() as u64;
        let conflict_count = store.sync_conflicts()?.len() as u64;
        Ok(FfiSyncStatus {
            enabled: true,
            graph_id: Some(state.graph_id.to_string()),
            device_id: Some(state.device_id.to_string()),
            pulled_seq: state.pulled_seq,
            snapshot_seq: state.snapshot_seq,
            pending_count,
            conflict_count,
        })
    }

    pub fn sync_conflicts(&self) -> Result<Vec<FfiSyncConflict>, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        let conflicts = store.sync_conflicts()?;
        let mut out = Vec::with_capacity(conflicts.len());
        for c in conflicts {
            let target = c.copy_id.unwrap_or(c.entity_id);
            let preview = match store.get_block(target)? {
                Some(block) => {
                    let rendered = store.render_content(&block.content)?;
                    rendered.lines().next().unwrap_or_default().to_string()
                }
                None => String::new(),
            };
            out.push(FfiSyncConflict {
                seq: c.seq,
                ts: c.ts,
                txn_id: c.txn_id.to_string(),
                kind: c.kind,
                entity_id: c.entity_id.to_string(),
                copy_id: c.copy_id.map(|id| id.to_string()),
                target_block_id: target.to_string(),
                preview,
            });
        }
        Ok(out)
    }

    pub fn sync_init(
        &self,
        server_url: String,
        token: String,
        key_base32: String,
        graph_id: Option<String>,
    ) -> Result<FfiSyncStatus, FfiError> {
        let key = pith_sync::GraphKey::from_grouped_base32(&key_base32)?;
        let gid = match graph_id {
            Some(raw) if !raw.trim().is_empty() => parse_id(&raw)?,
            _ => Id::new(),
        };
        let device_id = Id::new();
        let transport = pith_sync::HttpTransport::new(server_url, token);
        {
            let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
            pith_sync::init_sync(&mut store, &transport, &key, gid, device_id)?;
        }
        self.sync_status()
    }

    pub fn sync_join(
        &self,
        server_url: String,
        token: String,
        key_base32: String,
        graph_id: String,
    ) -> Result<FfiSyncStatus, FfiError> {
        let key = pith_sync::GraphKey::from_grouped_base32(&key_base32)?;
        let gid = parse_id(&graph_id)?;
        let device_id = Id::new();
        let transport = pith_sync::HttpTransport::new(server_url, token);
        {
            let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
            pith_sync::join_sync(&mut store, &transport, &key, gid, device_id)?;
        }
        self.sync_status()
    }

    pub fn sync_cycle(
        &self,
        server_url: String,
        token: String,
        key_base32: String,
    ) -> Result<FfiSyncOutcome, FfiError> {
        let key = pith_sync::GraphKey::from_grouped_base32(&key_base32)?;
        let transport = pith_sync::HttpTransport::new(server_url, token);
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        let mut backoff = self.backoff.lock().map_err(|_| FfiError::LockPoisoned)?;
        let outcome = pith_sync::cycle(
            &mut store,
            &transport,
            &key,
            &pith_sync::SyncConfig::default(),
            &pith_sync::SystemClock,
            &mut backoff,
        )?;
        Ok(outcome.into())
    }

    pub fn import_logseq_db(
        &self,
        source_path: String,
        dry_run: bool,
        actor: String,
        progress: Box<dyn FfiProgressCallback>,
    ) -> Result<FfiImportReport, FfiError> {
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        let options = pith_md::ImportOptions {
            dry_run,
            actor,
            ..pith_md::ImportOptions::default()
        };
        let report = pith_md::import_logseq_db_with_progress(
            std::path::Path::new(&source_path),
            &mut store,
            &options,
            |done, total| progress.on_progress(done as u64, total as u64),
        )?;
        Ok(report.into())
    }

    pub fn export_markdown(
        &self,
        out_dir: String,
        progress: Box<dyn FfiProgressCallback>,
    ) -> Result<FfiExportReport, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        let report = pith_md::export_markdown_with_progress(
            &store,
            std::path::Path::new(&out_dir),
            |done, total| progress.on_progress(done as u64, total as u64),
        )?;
        Ok(report.into())
    }

    pub fn import_markdown(
        &self,
        source_path: String,
        dry_run: bool,
        actor: String,
        progress: Box<dyn FfiProgressCallback>,
    ) -> Result<FfiMarkdownImportReport, FfiError> {
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        let options = pith_md::MarkdownImportOptions {
            dry_run,
            actor,
            session: None,
        };
        let report = pith_md::import_markdown_with_progress(
            &mut store,
            std::path::Path::new(&source_path),
            &options,
            |done, total| progress.on_progress(done as u64, total as u64),
        )?;
        Ok(report.into())
    }

    pub fn read_markdown_file(&self, path: String) -> Result<FfiMarkdownFile, FfiError> {
        let source = pith_md::load_markdown_source(std::path::Path::new(&path))?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(pith_md::view_markdown_source(&store, &source)?.into())
    }

    pub fn view_markdown(&self, markdown: String) -> Result<FfiMarkdownFile, FfiError> {
        let source = pith_md::prepare_markdown(&markdown);
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(pith_md::view_markdown_source(&store, &source)?.into())
    }

    pub fn set_page_document_mode(
        &self,
        page_id: String,
        document_mode: bool,
        meta: FfiTxMeta,
    ) -> Result<FfiApplyResult, FfiError> {
        let parsed = parse_id(&page_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .set_page_document_mode(parsed, document_mode, &meta.into())?
            .into())
    }

    pub fn read_document(&self, page_id: String) -> Result<FfiDocumentView, FfiError> {
        let parsed = parse_id(&page_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.read_document(parsed)?.into())
    }

    pub fn style_document_paragraph(
        &self,
        segment: String,
        depth: u32,
    ) -> Result<FfiDocumentParagraphStyle, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.style_document_paragraph(&segment, depth)?.into())
    }

    pub fn apply_document_edit(
        &self,
        page_id: String,
        base: Vec<FfiDocumentParagraph>,
        edit: FfiDocumentEdit,
        meta: FfiTxMeta,
        with_patch: bool,
    ) -> Result<FfiDocumentEditResult, FfiError> {
        let parsed = parse_id(&page_id)?;
        let base = base
            .iter()
            .map(|p| {
                Ok(DocumentBaseParagraph {
                    block_id: parse_id(&p.block_id)?,
                    version: p.version,
                    start: p.start,
                    end: p.end,
                    depth: p.depth,
                    prefix_len: p.prefix_len,
                    text_hash: p.text_hash,
                })
            })
            .collect::<Result<Vec<_>, FfiError>>()?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        let base_text_len = base.last().map_or(0, |p| p.end);
        let edited = store.apply_document_edit(
            parsed,
            &base,
            edit.start,
            edit.end,
            &edit.replacement,
            &meta.into(),
        )?;
        let edited_caret = edited.caret;
        let mut result: FfiDocumentEditResult = edited.into();
        if with_patch {
            if result.applied.txn_id.is_some() {
                let view = store.read_document(parsed)?;
                result.caret_offset = edited_caret.and_then(|c| view.caret_offset(c));
                result.patch =
                    Some(pith_core::document::document_patch(&base, base_text_len, &view).into());
            } else if let Some(caret) = edited_caret {
                result.caret_offset = store.caret_offset_in_base(&base, caret)?;
            }
        }
        Ok(result)
    }

    pub fn find_in_document(
        &self,
        page_id: String,
        query: String,
    ) -> Result<Vec<FfiPageMatch>, FfiError> {
        let parsed = parse_id(&page_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .find_in_document(parsed, &query)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn list_pages(&self) -> Result<Vec<FfiPage>, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .list_live_pages()?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn get_page(&self, id: String) -> Result<Option<FfiPage>, FfiError> {
        let parsed = parse_id(&id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .get_page(parsed)?
            .filter(|p| p.deleted_at.is_none())
            .map(Into::into))
    }

    pub fn get_page_by_title(&self, title: String) -> Result<Option<FfiPage>, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.get_page_by_title(&title)?.map(Into::into))
    }

    pub fn journal_page(&self, date: Option<String>) -> Result<Option<FfiPage>, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.journal_page(date.as_deref())?.map(Into::into))
    }

    pub fn start_journal(
        &self,
        date: Option<String>,
        meta: FfiTxMeta,
    ) -> Result<FfiEditOutcome, FfiError> {
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.start_journal(date.as_deref(), &meta.into())?.into())
    }

    pub fn start_page(&self, title: String, meta: FfiTxMeta) -> Result<FfiEditOutcome, FfiError> {
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.start_page(&title, &meta.into())?.into())
    }

    pub fn next_untitled_title(&self) -> Result<String, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.next_untitled_title()?)
    }

    pub fn append_block(
        &self,
        page_id: String,
        text: String,
        meta: FfiTxMeta,
    ) -> Result<FfiEditOutcome, FfiError> {
        let page_id = parse_id(&page_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.append_block(page_id, &text, &meta.into())?.into())
    }

    pub fn split_block(
        &self,
        block_id: String,
        base_version: i64,
        before: String,
        after: String,
        meta: FfiTxMeta,
    ) -> Result<FfiEditOutcome, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .split_block(block_id, base_version, &before, &after, &meta.into())?
            .into())
    }

    pub fn split_block_as_child(
        &self,
        block_id: String,
        base_version: i64,
        before: String,
        after: String,
        meta: FfiTxMeta,
    ) -> Result<FfiEditOutcome, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .split_block_as_child(block_id, base_version, &before, &after, &meta.into())?
            .into())
    }

    pub fn merge_into_previous(
        &self,
        block_id: String,
        base_version: i64,
        text: String,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiEditOutcome>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .merge_into_previous(block_id, base_version, &text, &meta.into())?
            .map(Into::into))
    }

    pub fn move_block_up(
        &self,
        block_id: String,
        base_version: i64,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiEditOutcome>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .move_block_up(block_id, base_version, &meta.into())?
            .map(Into::into))
    }

    pub fn move_block_down(
        &self,
        block_id: String,
        base_version: i64,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiEditOutcome>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .move_block_down(block_id, base_version, &meta.into())?
            .map(Into::into))
    }

    pub fn reveal_block(&self, block_id: String, meta: FfiTxMeta) -> Result<u64, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.reveal_block(block_id, &meta.into())?)
    }

    pub fn reveal_block_location(
        &self,
        block_id: String,
        meta: FfiTxMeta,
    ) -> Result<FfiBlockLocation, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.reveal_block_location(block_id, &meta.into())?.into())
    }

    pub fn set_all_collapsed(
        &self,
        page_id: String,
        root_block_id: Option<String>,
        collapsed: bool,
        meta: FfiTxMeta,
    ) -> Result<u32, FfiError> {
        let page_id = parse_id(&page_id)?;
        let root_block_id = root_block_id.as_deref().map(parse_id).transpose()?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.set_all_collapsed(page_id, root_block_id, collapsed, &meta.into())?)
    }

    pub fn find_in_page(
        &self,
        page_id: String,
        root_block_id: Option<String>,
        query: String,
    ) -> Result<Vec<FfiPageMatch>, FfiError> {
        let page_id = parse_id(&page_id)?;
        let root_block_id = root_block_id.as_deref().map(parse_id).transpose()?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .find_in_page(page_id, root_block_id, &query)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn preview_page(
        &self,
        page_id: String,
        max_lines: u32,
    ) -> Result<Option<FfiLinkPreview>, FfiError> {
        let page_id = parse_id(&page_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .preview_page(page_id, max_lines as usize)?
            .map(Into::into))
    }

    pub fn search_context(
        &self,
        block_id: String,
        before: u32,
        after: u32,
    ) -> Result<Option<FfiBlockContext>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .search_context(block_id, before as usize, after as usize)?
            .map(Into::into))
    }

    pub fn preview_block(
        &self,
        block_id: String,
        max_lines: u32,
    ) -> Result<Option<FfiLinkPreview>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .preview_block(block_id, max_lines as usize)?
            .map(Into::into))
    }

    pub fn unlinked_references(
        &self,
        page_id: String,
        limit: u32,
    ) -> Result<Vec<FfiUnlinkedRef>, FfiError> {
        let page_id = parse_id(&page_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .unlinked_references(page_id, limit as usize)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn link_unlinked_reference(
        &self,
        block_id: String,
        target_page_id: String,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiApplyResult>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let target_page_id = parse_id(&target_page_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .link_unlinked_reference(block_id, target_page_id, &meta.into())?
            .map(Into::into))
    }

    pub fn read_block_window(
        &self,
        block_id: String,
        offset: u64,
        limit: u64,
    ) -> Result<FfiPageWindow, FfiError> {
        let block_id = parse_id(&block_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.read_block_window(block_id, offset, limit)?.into())
    }

    pub fn block_breadcrumb(&self, block_id: String) -> Result<Vec<FfiCrumb>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .block_breadcrumb(block_id)?
            .into_iter()
            .map(|c| FfiCrumb {
                block_id: c.block_id.map(|id| id.to_string()),
                label: c.label,
            })
            .collect())
    }

    pub fn suggest_pages(&self, query: String, limit: u32) -> Result<Vec<FfiPage>, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .suggest_pages(&query, limit as usize)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn suggest_tags(&self, query: String, limit: u32) -> Result<Vec<FfiPage>, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .suggest_tags(&query, limit as usize)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn journals_before(&self, date: String, limit: u32) -> Result<Vec<FfiPage>, FfiError> {
        let (journal_day, _) = parse_iso_date(&date)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .journals_before(journal_day, limit as usize)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn journal_activity(&self) -> Result<Vec<FfiJournalDay>, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .journal_activity(i32::MIN..=i32::MAX)?
            .into_iter()
            .map(|day| FfiJournalDay {
                date: format_journal_day(day.journal_day),
                page_id: day.page_id.to_string(),
                block_count: day.block_count,
            })
            .collect())
    }

    pub fn list_journals(&self, limit: u32) -> Result<Vec<FfiPage>, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .list_journals(limit as usize)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn list_page_summaries(&self) -> Result<Vec<FfiPageSummary>, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .list_page_summaries()?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn paste_text(
        &self,
        block_id: String,
        base_version: i64,
        before: String,
        after: String,
        pasted: String,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiEditOutcome>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .paste_text(
                block_id,
                base_version,
                &before,
                &after,
                &pasted,
                &meta.into(),
            )?
            .map(Into::into))
    }

    pub fn subtree_markdown(&self, block_id: String) -> Result<String, FfiError> {
        let block_id = parse_id(&block_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.subtree_markdown(block_id)?)
    }

    pub fn run_slash_command(
        &self,
        block_id: String,
        base_version: i64,
        text: String,
        caret: u32,
        command: FfiSlashCommand,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiEditOutcome>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let clock = LocalClock::now()?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .run_slash_command(
                block_id,
                base_version,
                &text,
                caret as usize,
                command.into(),
                &clock.borrow(),
                &meta.into(),
            )?
            .map(Into::into))
    }

    pub fn blocks_markdown(&self, block_ids: Vec<String>) -> Result<String, FfiError> {
        let ids = parse_ids(&block_ids)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.blocks_markdown(&ids)?)
    }

    pub fn delete_blocks(
        &self,
        block_ids: Vec<String>,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiApplyResult>, FfiError> {
        let ids = parse_ids(&block_ids)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.delete_blocks(&ids, &meta.into())?.map(Into::into))
    }

    pub fn indent_blocks(
        &self,
        block_ids: Vec<String>,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiApplyResult>, FfiError> {
        let ids = parse_ids(&block_ids)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.indent_blocks(&ids, &meta.into())?.map(Into::into))
    }

    pub fn outdent_blocks(
        &self,
        block_ids: Vec<String>,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiApplyResult>, FfiError> {
        let ids = parse_ids(&block_ids)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.outdent_blocks(&ids, &meta.into())?.map(Into::into))
    }

    pub fn move_blocks_up(
        &self,
        block_ids: Vec<String>,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiApplyResult>, FfiError> {
        let ids = parse_ids(&block_ids)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.move_blocks_up(&ids, &meta.into())?.map(Into::into))
    }

    pub fn move_blocks_down(
        &self,
        block_ids: Vec<String>,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiApplyResult>, FfiError> {
        let ids = parse_ids(&block_ids)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.move_blocks_down(&ids, &meta.into())?.map(Into::into))
    }

    pub fn move_blocks_to_target(
        &self,
        block_ids: Vec<String>,
        target_id: String,
        placement: FfiDropPlacement,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiApplyResult>, FfiError> {
        let ids = parse_ids(&block_ids)?;
        let target_id = parse_id(&target_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .move_blocks_to_target(&ids, target_id, placement.into(), &meta.into())?
            .map(Into::into))
    }

    pub fn cycle_tasks(
        &self,
        block_ids: Vec<String>,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiApplyResult>, FfiError> {
        let ids = parse_ids(&block_ids)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.cycle_tasks(&ids, &meta.into())?.map(Into::into))
    }

    pub fn cycle_task(
        &self,
        block_id: String,
        base_version: i64,
        meta: FfiTxMeta,
    ) -> Result<FfiEditOutcome, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .cycle_task(block_id, base_version, &meta.into())?
            .into())
    }

    pub fn task_overview(&self) -> Result<FfiTaskOverview, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        let overview = store.task_overview()?;
        Ok(FfiTaskOverview {
            tags: overview.tags.into_iter().map(Into::into).collect(),
            counts: overview.counts.into(),
        })
    }

    pub fn task_list(
        &self,
        tag_id: Option<String>,
        state: Option<FfiTaskState>,
        open_only: bool,
    ) -> Result<Vec<FfiTaskItem>, FfiError> {
        let filter = TaskFilter {
            tag: tag_id.as_deref().map(parse_id).transpose()?,
            state: state.map(Into::into),
            open_only,
        };
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .task_list(filter)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn task_page(
        &self,
        tag_id: Option<String>,
        state: Option<FfiTaskState>,
        open_only: bool,
        offset: u32,
        limit: u32,
    ) -> Result<FfiTaskPage, FfiError> {
        let filter = TaskFilter {
            tag: tag_id.as_deref().map(parse_id).transpose()?,
            state: state.map(Into::into),
            open_only,
        };
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        let page = store.task_page(filter, offset as usize, limit as usize)?;
        Ok(FfiTaskPage {
            items: page.items.into_iter().map(Into::into).collect(),
            total: page.total as u32,
        })
    }

    pub fn task_tags(&self, block_id: String) -> Result<Option<FfiTaskTags>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        let strings = |ids: Vec<Id>| ids.into_iter().map(|id| id.to_string()).collect();
        Ok(store.task_tags(block_id)?.map(|tags| FfiTaskTags {
            own: strings(tags.own),
            inherited: strings(tags.inherited),
            fallback: tags.fallback.map(|id| id.to_string()),
        }))
    }

    pub fn set_tag_tracked(
        &self,
        page_id: String,
        tracked: bool,
        meta: FfiTxMeta,
    ) -> Result<FfiApplyResult, FfiError> {
        let page_id = parse_id(&page_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .set_tag_tracked(page_id, tracked, &meta.into())?
            .into())
    }

    pub fn track_tag_named(&self, name: String, meta: FfiTxMeta) -> Result<String, FfiError> {
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        let (id, _) = store.track_tag_named(&name, &meta.into())?;
        Ok(id.to_string())
    }

    pub fn tag_suggestions(
        &self,
        query: String,
        limit: u32,
    ) -> Result<Vec<FfiTagSuggestion>, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .tag_suggestions(&query, limit as usize)?
            .into_iter()
            .map(|suggestion| FfiTagSuggestion {
                page: suggestion.page.into(),
                uses: suggestion.uses,
            })
            .collect())
    }

    pub fn set_default_tag(
        &self,
        page_id: String,
        meta: FfiTxMeta,
    ) -> Result<FfiApplyResult, FfiError> {
        let page_id = parse_id(&page_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.set_default_tag(page_id, &meta.into())?.into())
    }

    pub fn expand_block_selection(
        &self,
        page_id: String,
        block_ids: Vec<String>,
    ) -> Result<Vec<String>, FfiError> {
        let page_id = parse_id(&page_id)?;
        let ids = block_ids
            .iter()
            .map(|id| parse_id(id))
            .collect::<Result<Vec<_>, _>>()?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .expand_block_selection(page_id, &ids)?
            .into_iter()
            .map(|id| id.to_string())
            .collect())
    }

    pub fn add_task_tag(
        &self,
        block_id: String,
        base_version: i64,
        tag_id: String,
        meta: FfiTxMeta,
    ) -> Result<FfiEditOutcome, FfiError> {
        let block_id = parse_id(&block_id)?;
        let tag_id = parse_id(&tag_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .add_task_tag(block_id, base_version, tag_id, &meta.into())?
            .into())
    }

    pub fn remove_task_tag(
        &self,
        block_id: String,
        base_version: i64,
        tag_id: String,
        meta: FfiTxMeta,
    ) -> Result<FfiEditOutcome, FfiError> {
        let block_id = parse_id(&block_id)?;
        let tag_id = parse_id(&tag_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .remove_task_tag(block_id, base_version, tag_id, &meta.into())?
            .into())
    }

    pub fn set_task_state(
        &self,
        block_id: String,
        base_version: i64,
        state: Option<FfiTaskState>,
        meta: FfiTxMeta,
    ) -> Result<FfiEditOutcome, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .set_task_state(block_id, base_version, state.map(Into::into), &meta.into())?
            .into())
    }

    pub fn backspace_at_start(
        &self,
        block_id: String,
        base_version: i64,
        content: String,
        text: String,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiEditOutcome>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .backspace_at_start(block_id, base_version, &content, &text, &meta.into())?
            .map(Into::into))
    }

    pub fn delete_forward_at_end(
        &self,
        block_id: String,
        base_version: i64,
        content: String,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiEditOutcome>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .delete_forward_at_end(block_id, base_version, &content, &meta.into())?
            .map(Into::into))
    }

    pub fn toggle_task_done(
        &self,
        block_id: String,
        base_version: i64,
        meta: FfiTxMeta,
    ) -> Result<FfiEditOutcome, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .toggle_task_done(block_id, base_version, &meta.into())?
            .into())
    }

    pub fn indent_block(
        &self,
        block_id: String,
        base_version: i64,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiEditOutcome>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .indent_block(block_id, base_version, &meta.into())?
            .map(Into::into))
    }

    pub fn outdent_block(
        &self,
        block_id: String,
        base_version: i64,
        meta: FfiTxMeta,
    ) -> Result<Option<FfiEditOutcome>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .outdent_block(block_id, base_version, &meta.into())?
            .map(Into::into))
    }

    pub fn block_row(&self, block_id: String) -> Result<Option<FfiFlatBlockRow>, FfiError> {
        let block_id = parse_id(&block_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.block_row(block_id)?.map(Into::into))
    }

    pub fn read_page_window(
        &self,
        page_id: String,
        offset: u64,
        limit: u64,
    ) -> Result<FfiPageWindow, FfiError> {
        let parsed = parse_id(&page_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.read_page_window(parsed, offset, limit)?.into())
    }

    pub fn apply_ops(&self, ops: Vec<FfiOp>, meta: FfiTxMeta) -> Result<FfiApplyResult, FfiError> {
        let core_ops: Vec<Op> = ops
            .into_iter()
            .map(TryInto::try_into)
            .collect::<Result<_, _>>()?;
        let core_meta: TxMeta = meta.into();
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.apply_ops(&core_ops, &core_meta)?.into())
    }

    pub fn undo(
        &self,
        txn_id: String,
        actor: String,
        force: bool,
    ) -> Result<FfiApplyResult, FfiError> {
        let parsed = parse_id(&txn_id)?;
        let meta = TxMeta::new(Origin::User, actor, "undo");
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.undo(parsed, &meta, force)?.into())
    }

    pub fn undo_last(
        &self,
        actor: String,
        force: bool,
    ) -> Result<Option<FfiApplyResult>, FfiError> {
        let meta = TxMeta::new(Origin::User, actor, "undo");
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.undo_last(&meta, force)?.map(Into::into))
    }

    pub fn redo_last(
        &self,
        actor: String,
        force: bool,
    ) -> Result<Option<FfiApplyResult>, FfiError> {
        let meta = TxMeta::new(Origin::User, actor, "redo");
        let mut store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.redo_last(&meta, force)?.map(Into::into))
    }

    pub fn search(&self, query: String, limit: u32) -> Result<Vec<FfiSearchHit>, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .search(&query, limit as usize)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn backlinks(&self, target_id: String) -> Result<Vec<FfiBacklink>, FfiError> {
        let parsed = parse_id(&target_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .backlinks(parsed)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn linked_references(
        &self,
        target_id: String,
    ) -> Result<Vec<FfiLinkedReferenceGroup>, FfiError> {
        let parsed = parse_id(&target_id)?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .linked_references(parsed)?
            .into_iter()
            .map(Into::into)
            .collect())
    }

    pub fn data_version(&self) -> Result<i64, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.data_version()?)
    }

    pub fn changes_since(&self, after_seq: i64, limit: u32) -> Result<FfiChangeFeed, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.changes_since(after_seq, limit as usize)?.into())
    }

    pub fn change_cursor(&self) -> Result<FfiChangeCursor, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.change_cursor()?.into())
    }

    pub fn changes_after(&self, cursor: FfiChangeCursor) -> Result<FfiGraphChanges, FfiError> {
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store.changes_after(cursor.into())?.into())
    }

    pub fn block_rows(
        &self,
        block_ids: Vec<String>,
        root_block_id: Option<String>,
    ) -> Result<Vec<FfiFlatBlockRow>, FfiError> {
        let ids = parse_ids(&block_ids)?;
        let root = root_block_id.map(|id| parse_id(&id)).transpose()?;
        let store = self.store.lock().map_err(|_| FfiError::LockPoisoned)?;
        Ok(store
            .block_rows_from(&ids, root)?
            .into_iter()
            .map(Into::into)
            .collect())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FfiHighlightKind {
    Bracket,
    Link,
    Tag,
    Code,
    BlockRef,
    Bold,
    Italic,
    Strike,
    Highlight,
    ExternalLink,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FfiInlineFormat {
    Bold,
    Italic,
    Strike,
    Highlight,
}

impl From<FfiInlineFormat> for InlineFormat {
    fn from(format: FfiInlineFormat) -> Self {
        match format {
            FfiInlineFormat::Bold => Self::Bold,
            FfiInlineFormat::Italic => Self::Italic,
            FfiInlineFormat::Strike => Self::Strike,
            FfiInlineFormat::Highlight => Self::Highlight,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiRangeEdit {
    pub text: String,
    pub start: u32,
    pub end: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiHighlight {
    pub start: u32,
    pub len: u32,
    pub kind: FfiHighlightKind,
}

#[uniffi::export]
pub fn document_table_insertion(paragraph: String, caret: u32) -> String {
    pith_core::document::document_table_insertion(&paragraph, caret)
}

#[uniffi::export]
pub fn document_list_indent(
    paragraph: String,
    start: u32,
    end: u32,
    outdent: bool,
) -> Option<FfiRangeEdit> {
    pith_core::document::document_list_indent(&paragraph, start, end, outdent)
        .map(|(text, start, end)| FfiRangeEdit { text, start, end })
}

#[uniffi::export]
pub fn find_in_markdown(text: String, query: String) -> Vec<FfiTextMatch> {
    pith_core::document::find_in_markdown(&text, &query)
        .into_iter()
        .map(|(start, len)| FfiTextMatch { start, len })
        .collect()
}

#[uniffi::export]
pub fn document_newline(paragraph: String, caret: u32) -> String {
    pith_core::document::document_newline(&paragraph, caret)
}

#[uniffi::export]
pub fn document_gap_insertion(typed: String) -> String {
    pith_core::document::document_gap_insertion(&typed)
}

#[uniffi::export]
pub fn document_edit_is_local(
    segment: String,
    depth: u32,
    start: u32,
    end: u32,
    replacement: String,
) -> bool {
    pith_core::document::document_edit_is_local(&segment, depth, start, end, &replacement)
}

#[uniffi::export]
pub fn document_text_offset(
    segment: String,
    depth: u32,
    prefix_len: u32,
    content_offset: u32,
) -> u32 {
    pith_core::document::document_text_offset(&segment, depth, prefix_len, content_offset)
}

#[uniffi::export]
pub fn highlight(text: String) -> Vec<FfiHighlight> {
    highlight_ranges(&text)
        .into_iter()
        .map(|h| FfiHighlight {
            start: h.start as u32,
            len: h.len as u32,
            kind: match h.kind {
                HighlightKind::Bracket => FfiHighlightKind::Bracket,
                HighlightKind::Link => FfiHighlightKind::Link,
                HighlightKind::Tag => FfiHighlightKind::Tag,
                HighlightKind::Code => FfiHighlightKind::Code,
                HighlightKind::BlockRef => FfiHighlightKind::BlockRef,
                HighlightKind::Bold => FfiHighlightKind::Bold,
                HighlightKind::Italic => FfiHighlightKind::Italic,
                HighlightKind::Strike => FfiHighlightKind::Strike,
                HighlightKind::Highlight => FfiHighlightKind::Highlight,
                HighlightKind::ExternalLink => FfiHighlightKind::ExternalLink,
            },
        })
        .collect()
}

#[uniffi::export]
pub fn toggle_inline_format(
    text: String,
    start: u32,
    end: u32,
    format: FfiInlineFormat,
) -> FfiRangeEdit {
    let (text, start, end) =
        parser::toggle_inline_format(&text, start as usize, end as usize, format.into());
    FfiRangeEdit {
        text,
        start: start as u32,
        end: end as u32,
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiCrumb {
    pub block_id: Option<String>,
    pub label: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FfiCompletionKind {
    Page,
    Tag,
    Block,
    Slash,
    Emoji,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiCompletionContext {
    pub kind: FfiCompletionKind,
    pub query: String,
    pub start: u32,
    pub end: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiTextEdit {
    pub text: String,
    pub caret: u32,
}

impl From<CompletionContext> for FfiCompletionContext {
    fn from(c: CompletionContext) -> Self {
        Self {
            kind: match c.kind {
                CompletionKind::Page => FfiCompletionKind::Page,
                CompletionKind::Tag => FfiCompletionKind::Tag,
                CompletionKind::Block => FfiCompletionKind::Block,
                CompletionKind::Slash => FfiCompletionKind::Slash,
                CompletionKind::Emoji => FfiCompletionKind::Emoji,
            },
            query: c.query,
            start: c.start as u32,
            end: c.end as u32,
        }
    }
}

impl From<FfiCompletionContext> for CompletionContext {
    fn from(c: FfiCompletionContext) -> Self {
        Self {
            kind: match c.kind {
                FfiCompletionKind::Page => CompletionKind::Page,
                FfiCompletionKind::Tag => CompletionKind::Tag,
                FfiCompletionKind::Block => CompletionKind::Block,
                FfiCompletionKind::Slash => CompletionKind::Slash,
                FfiCompletionKind::Emoji => CompletionKind::Emoji,
            },
            query: c.query,
            start: c.start as usize,
            end: c.end as usize,
        }
    }
}

#[uniffi::export]
pub fn completion_context(text: String, caret: u32) -> Option<FfiCompletionContext> {
    parser::completion_context(&text, caret as usize).map(Into::into)
}

#[uniffi::export]
pub fn apply_completion(text: String, context: FfiCompletionContext, value: String) -> FfiTextEdit {
    let (text, caret) = parser::apply_completion(&text, &context.into(), &value);
    FfiTextEdit {
        text,
        caret: caret as u32,
    }
}

#[uniffi::export]
pub fn command_score(title: String, keywords: String, query: String) -> Option<u32> {
    pith_core::ranking::command_score(&title, &keywords, &query)
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiEmoji {
    pub shortcode: String,
    pub glyph: String,
}

#[uniffi::export]
pub fn suggest_emojis(query: String, limit: u32) -> Vec<FfiEmoji> {
    pith_core::emoji::suggest(&query, limit as usize)
        .into_iter()
        .map(|entry| FfiEmoji {
            shortcode: entry.shortcode.to_string(),
            glyph: entry.glyph.to_string(),
        })
        .collect()
}

#[uniffi::export]
pub fn expand_emoji_shortcode(text: String, caret: u32) -> Option<FfiTextEdit> {
    let (text, caret) = parser::expand_emoji_shortcode(&text, caret as usize)?;
    Some(FfiTextEdit {
        text,
        caret: caret as u32,
    })
}

#[uniffi::export]
pub fn auto_pair(text: String, caret: u32) -> Option<String> {
    parser::auto_pair(&text, caret as usize)
}

#[uniffi::export]
pub fn journal_title(date: Option<String>) -> Result<String, FfiError> {
    Ok(resolve_journal_date(date.as_deref())?.1)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum FfiSlashCommand {
    Todo,
    Doing,
    Done,
    Today,
    Tomorrow,
    Yesterday,
    CurrentTime,
    CodeBlock,
}

impl From<SlashCommand> for FfiSlashCommand {
    fn from(command: SlashCommand) -> Self {
        match command {
            SlashCommand::Todo => Self::Todo,
            SlashCommand::Doing => Self::Doing,
            SlashCommand::Done => Self::Done,
            SlashCommand::Today => Self::Today,
            SlashCommand::Tomorrow => Self::Tomorrow,
            SlashCommand::Yesterday => Self::Yesterday,
            SlashCommand::CurrentTime => Self::CurrentTime,
            SlashCommand::CodeBlock => Self::CodeBlock,
        }
    }
}

impl From<FfiSlashCommand> for SlashCommand {
    fn from(command: FfiSlashCommand) -> Self {
        match command {
            FfiSlashCommand::Todo => Self::Todo,
            FfiSlashCommand::Doing => Self::Doing,
            FfiSlashCommand::Done => Self::Done,
            FfiSlashCommand::Today => Self::Today,
            FfiSlashCommand::Tomorrow => Self::Tomorrow,
            FfiSlashCommand::Yesterday => Self::Yesterday,
            FfiSlashCommand::CurrentTime => Self::CurrentTime,
            FfiSlashCommand::CodeBlock => Self::CodeBlock,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiSlashItem {
    pub command: FfiSlashCommand,
    pub label: String,
    pub detail: Option<String>,
}

struct LocalClock {
    today: String,
    tomorrow: String,
    yesterday: String,
    time: String,
}

impl LocalClock {
    fn now() -> Result<Self, FfiError> {
        Ok(Self {
            today: resolve_journal_date(None)?.1,
            tomorrow: shift_journal_date(None, 1)?,
            yesterday: shift_journal_date(None, -1)?,
            time: local_time_of_day(),
        })
    }

    fn borrow(&self) -> SlashClock<'_> {
        SlashClock {
            today: &self.today,
            tomorrow: &self.tomorrow,
            yesterday: &self.yesterday,
            time: &self.time,
        }
    }
}

#[uniffi::export]
pub fn slash_commands(query: String) -> Result<Vec<FfiSlashItem>, FfiError> {
    let clock = LocalClock::now()?;
    Ok(parser::slash_commands(&query)
        .into_iter()
        .map(|command| FfiSlashItem {
            command: command.into(),
            label: command.label().to_string(),
            detail: parser::slash_preview(command, &clock.borrow()),
        })
        .collect())
}

#[uniffi::export]
pub fn shift_journal_day(date: Option<String>, delta_days: i32) -> Result<String, FfiError> {
    Ok(shift_journal_date(date.as_deref(), delta_days)?)
}

#[uniffi::export]
pub fn new_id() -> String {
    Id::new().to_string()
}

#[uniffi::export]
pub fn order_key_between(lower: Option<String>, upper: Option<String>) -> Result<String, FfiError> {
    Ok(order::between(lower.as_deref(), upper.as_deref())?)
}

#[uniffi::export]
pub fn sync_generate_key() -> String {
    pith_sync::GraphKey::generate().to_grouped_base32()
}

#[uniffi::export]
pub fn sync_validate_key(raw: String) -> bool {
    pith_sync::GraphKey::from_grouped_base32(&raw).is_ok()
}

#[uniffi::export]
pub fn sync_long_poll(
    server_url: String,
    token: String,
    graph_id: String,
    after_seq: i64,
    wait_secs: u64,
) -> Result<bool, FfiError> {
    use pith_sync::Transport;
    let gid = parse_id(&graph_id)?;
    let transport = pith_sync::HttpTransport::new(server_url, token);
    let resp = transport.get_entries(gid, after_seq, 1, wait_secs)?;
    Ok(!resp.entries.is_empty())
}

fn parse_id(raw: &str) -> Result<Id, FfiError> {
    let uuid = Uuid::parse_str(raw.trim()).map_err(|_| FfiError::InvalidId(raw.to_string()))?;
    Ok(Id::from_uuid(uuid))
}

fn parse_ids(raw: &[String]) -> Result<Vec<Id>, FfiError> {
    raw.iter().map(|s| parse_id(s)).collect()
}
