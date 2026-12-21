use std::collections::{HashMap, HashSet};
use std::ops::Range;

use rusqlite::{Connection, OptionalExtension, params};

use crate::error::{Error, Result};
use crate::id::Id;
use crate::parser::{RefTarget, Span, tokenize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum TaskState {
    Todo,
    Doing,
    Waiting,
    Done,
    Canceled,
}

impl TaskState {
    pub fn is_open(self) -> bool {
        matches!(self, Self::Todo | Self::Doing | Self::Waiting)
    }

    pub fn from_keyword(keyword: &str) -> Option<Self> {
        match keyword {
            "TODO" | "LATER" => Some(Self::Todo),
            "DOING" | "NOW" => Some(Self::Doing),
            "WAITING" => Some(Self::Waiting),
            "DONE" => Some(Self::Done),
            "CANCELED" | "CANCELLED" => Some(Self::Canceled),
            _ => None,
        }
    }

    pub fn keyword(self) -> &'static str {
        match self {
            Self::Todo => "TODO",
            Self::Doing => "DOING",
            Self::Waiting => "WAITING",
            Self::Done => "DONE",
            Self::Canceled => "CANCELED",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct TaskCounts {
    pub todo: u32,
    pub doing: u32,
    pub waiting: u32,
    pub done: u32,
    pub canceled: u32,
}

impl TaskCounts {
    pub fn open(&self) -> u32 {
        self.todo + self.doing + self.waiting
    }

    fn add(&mut self, state: TaskState) {
        match state {
            TaskState::Todo => self.todo += 1,
            TaskState::Doing => self.doing += 1,
            TaskState::Waiting => self.waiting += 1,
            TaskState::Done => self.done += 1,
            TaskState::Canceled => self.canceled += 1,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TaskRollup {
    pub done: u32,
    pub total: u32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TaggedTask {
    pub block_id: Id,
    pub page_id: Id,
    pub state: TaskState,
    pub tags: Vec<Id>,
    pub own_tags: Vec<Id>,
    pub updated_at: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrackedTag {
    pub page: crate::types::Page,
    pub counts: TaskCounts,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TagSuggestion {
    pub page: crate::types::Page,
    pub uses: u32,
}

pub fn tag_title(input: &str) -> &str {
    let trimmed = input.trim();
    let without_hash = trimmed.strip_prefix('#').unwrap_or(trimmed);
    without_hash
        .strip_prefix("[[")
        .and_then(|rest| rest.strip_suffix("]]"))
        .unwrap_or(without_hash)
        .trim()
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TaskOverview {
    pub tags: Vec<TrackedTag>,
    pub counts: TaskCounts,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct TaskFilter {
    pub tag: Option<Id>,
    pub state: Option<TaskState>,
    pub open_only: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TaskItem {
    pub row: crate::types::FlatBlockRow,
    pub state: TaskState,
    pub tags: Vec<Id>,
    pub own_tags: Vec<Id>,
    pub crumbs: Vec<crate::types::Crumb>,
    pub updated_at: i64,
    pub page_journal_day: Option<i32>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TaskPage {
    pub items: Vec<TaskItem>,
    pub total: usize,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct TaskTags {
    pub own: Vec<Id>,
    pub inherited: Vec<Id>,
    pub fallback: Option<Id>,
}

impl TaskTags {
    pub fn effective(&self) -> Vec<Id> {
        let mut out = self.own.clone();
        out.extend(self.inherited.iter().copied());
        out.extend(self.fallback);
        out
    }

    pub fn has(&self, tag: Id) -> bool {
        self.own.contains(&tag) || self.inherited.contains(&tag)
    }
}

pub(crate) struct Tracking {
    pub tracked: HashSet<Id>,
    pub default_tag: Option<Id>,
}

impl Tracking {
    fn tags_for(&self, own: Vec<Id>, above: &[Id], page_id: Id) -> TaskTags {
        let mut inherited: Vec<Id> = Vec::new();
        let page = self.tracked.contains(&page_id).then_some(page_id);
        for tag in above.iter().copied().chain(page) {
            if !own.contains(&tag) && !inherited.contains(&tag) {
                inherited.push(tag);
            }
        }
        let fallback = self
            .default_tag
            .filter(|_| own.is_empty() && inherited.is_empty());
        TaskTags {
            own,
            inherited,
            fallback,
        }
    }
}

pub(crate) fn tracking(conn: &Connection) -> Result<Tracking> {
    let mut stmt = conn.prepare_cached(
        "SELECT id, default_tag FROM pages WHERE tracked = 1 AND deleted_at IS NULL",
    )?;
    let rows = stmt.query_map([], |r| Ok((r.get::<_, Vec<u8>>(0)?, r.get::<_, i64>(1)?)))?;
    let mut tracked = HashSet::new();
    let mut default_tag = None;
    for row in rows {
        let (bytes, is_default) = row?;
        let id = id_from(&bytes)?;
        tracked.insert(id);
        if is_default != 0 {
            default_tag = Some(id);
        }
    }
    Ok(Tracking {
        tracked,
        default_tag,
    })
}

pub fn own_tracked_tags(content: &str, tracked: &HashSet<Id>) -> Vec<Id> {
    let mut out = Vec::new();
    for (id, _) in tag_tokens(content, tracked) {
        if !out.contains(&id) {
            out.push(id);
        }
    }
    out
}

pub(crate) fn tag_tokens(content: &str, tracked: &HashSet<Id>) -> Vec<(Id, Range<usize>)> {
    let base = content.as_ptr() as usize;
    tokenize(content)
        .into_iter()
        .filter_map(|span| match span {
            Span::BracketTag {
                raw,
                target: RefTarget::Id(id),
            }
            | Span::SimpleTag {
                raw,
                target: RefTarget::Id(id),
            } if tracked.contains(&id) => {
                let start = raw.as_ptr() as usize - base;
                Some((id, start..start + raw.len()))
            }
            _ => None,
        })
        .collect()
}

enum ChainStart {
    EveryTask,
    Block(Id),
}

const CHAIN_FROM_EVERY_TASK: &str = "
    SELECT t.block_id, t.block_id, 0
    FROM tasks t JOIN blocks b ON b.id = t.block_id
    WHERE b.deleted_at IS NULL";

const CHAIN_FROM_ONE_BLOCK: &str = "SELECT ?1, ?1, 0";

const CHAIN_TAIL: &str = "
    UNION ALL
    SELECT c.start, b.parent_id, c.depth + 1
    FROM chain c JOIN blocks b ON b.id = c.node
    WHERE b.parent_id IS NOT NULL
)
SELECT DISTINCT c.start, c.depth, n.content
FROM chain c
JOIN blocks n ON n.id = c.node
JOIN refs r ON r.src_block = c.node AND r.kind = 'tag'
JOIN pages tp ON tp.id = r.target AND tp.tracked = 1 AND tp.deleted_at IS NULL";

#[derive(Default)]
struct PathTags {
    own: Vec<Id>,
    above: Vec<(i64, Vec<Id>)>,
}

impl PathTags {
    fn above_nearest_first(mut self) -> (Vec<Id>, Vec<Id>) {
        self.above.sort_by_key(|(depth, _)| *depth);
        let mut above = Vec::new();
        for (_, tags) in self.above {
            for tag in tags {
                if !above.contains(&tag) {
                    above.push(tag);
                }
            }
        }
        (self.own, above)
    }
}

fn path_tags(
    conn: &Connection,
    start: ChainStart,
    tracked: &HashSet<Id>,
) -> Result<HashMap<Id, PathTags>> {
    if tracked.is_empty() {
        return Ok(HashMap::new());
    }
    let base = match start {
        ChainStart::EveryTask => CHAIN_FROM_EVERY_TASK,
        ChainStart::Block(_) => CHAIN_FROM_ONE_BLOCK,
    };
    let sql = format!("WITH RECURSIVE chain(start, node, depth) AS ({base}{CHAIN_TAIL}");
    let mut stmt = conn.prepare_cached(&sql)?;
    let map_row = |r: &rusqlite::Row<'_>| {
        Ok((
            r.get::<_, Vec<u8>>(0)?,
            r.get::<_, i64>(1)?,
            r.get::<_, String>(2)?,
        ))
    };
    let rows = match start {
        ChainStart::EveryTask => stmt.query_map([], map_row)?.collect::<Vec<_>>(),
        ChainStart::Block(id) => stmt
            .query_map(params![id.as_bytes().as_slice()], map_row)?
            .collect::<Vec<_>>(),
    };
    let mut out: HashMap<Id, PathTags> = HashMap::new();
    for row in rows {
        let (start_bytes, depth, content) = row?;
        let tags = own_tracked_tags(&content, tracked);
        if tags.is_empty() {
            continue;
        }
        let entry = out.entry(id_from(&start_bytes)?).or_default();
        if depth == 0 {
            entry.own = tags;
        } else {
            entry.above.push((depth, tags));
        }
    }
    Ok(out)
}

pub(crate) fn tagged_tasks(conn: &Connection) -> Result<Vec<TaggedTask>> {
    let tracking = tracking(conn)?;
    let mut paths = path_tags(conn, ChainStart::EveryTask, &tracking.tracked)?;
    let mut stmt = conn.prepare_cached(
        "SELECT t.block_id, b.page_id, t.state, b.updated_at
         FROM tasks t
         JOIN blocks b ON b.id = t.block_id
         JOIN pages p ON p.id = b.page_id
         WHERE b.deleted_at IS NULL AND p.deleted_at IS NULL",
    )?;
    let rows = stmt.query_map([], |r| {
        Ok((
            r.get::<_, Vec<u8>>(0)?,
            r.get::<_, Vec<u8>>(1)?,
            r.get::<_, String>(2)?,
            r.get::<_, i64>(3)?,
        ))
    })?;
    let mut out = Vec::new();
    for row in rows {
        let (block_bytes, page_bytes, keyword, updated_at) = row?;
        let Some(state) = TaskState::from_keyword(&keyword) else {
            continue;
        };
        let block_id = id_from(&block_bytes)?;
        let page_id = id_from(&page_bytes)?;
        let (own, above) = paths
            .remove(&block_id)
            .unwrap_or_default()
            .above_nearest_first();
        let tags = tracking.tags_for(own, &above, page_id);
        out.push(TaggedTask {
            block_id,
            page_id,
            state,
            tags: tags.effective(),
            own_tags: tags.own,
            updated_at,
        });
    }
    Ok(out)
}

pub(crate) fn task_tags(conn: &Connection, block_id: Id) -> Result<Option<TaskTags>> {
    let row: Option<(Vec<u8>, String)> = conn
        .prepare_cached(
            "SELECT b.page_id, t.state FROM tasks t JOIN blocks b ON b.id = t.block_id
             WHERE t.block_id = ?1 AND b.deleted_at IS NULL",
        )?
        .query_row(params![block_id.as_bytes().as_slice()], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })
        .optional()?;
    let Some((page_bytes, keyword)) = row else {
        return Ok(None);
    };
    if TaskState::from_keyword(&keyword).is_none() {
        return Ok(None);
    }
    let tracking = tracking(conn)?;
    let (own, above) = path_tags(conn, ChainStart::Block(block_id), &tracking.tracked)?
        .remove(&block_id)
        .unwrap_or_default()
        .above_nearest_first();
    Ok(Some(tracking.tags_for(own, &above, id_from(&page_bytes)?)))
}

pub(crate) fn counts_by_tag(tasks: &[TaggedTask]) -> HashMap<Id, TaskCounts> {
    let mut out: HashMap<Id, TaskCounts> = HashMap::new();
    for task in tasks {
        for tag in &task.tags {
            out.entry(*tag).or_default().add(task.state);
        }
    }
    out
}

pub(crate) fn overall_counts(tasks: &[TaggedTask]) -> TaskCounts {
    let mut counts = TaskCounts::default();
    for task in tasks {
        counts.add(task.state);
    }
    counts
}

pub(crate) fn rollups(
    states: &[(Id, TaskState)],
    mut parent_of: impl FnMut(Id) -> Result<Option<Id>>,
) -> Result<HashMap<Id, TaskRollup>> {
    let mut out: HashMap<Id, TaskRollup> = HashMap::new();
    for &(id, state) in states {
        if state == TaskState::Canceled {
            continue;
        }
        let mut ancestor = parent_of(id)?;
        while let Some(current) = ancestor {
            let rollup = out
                .entry(current)
                .or_insert(TaskRollup { done: 0, total: 0 });
            rollup.total += 1;
            if state == TaskState::Done {
                rollup.done += 1;
            }
            ancestor = parent_of(current)?;
        }
    }
    Ok(out)
}

pub(crate) fn page_rollups(conn: &Connection, page_id: Id) -> Result<HashMap<Id, TaskRollup>> {
    let mut stmt = conn.prepare_cached(
        "SELECT t.block_id, t.state FROM tasks t JOIN blocks b ON b.id = t.block_id
         WHERE b.page_id = ?1 AND b.deleted_at IS NULL",
    )?;
    let rows = stmt.query_map(params![page_id.as_bytes().as_slice()], |r| {
        Ok((r.get::<_, Vec<u8>>(0)?, r.get::<_, String>(1)?))
    })?;
    let mut states = Vec::new();
    for row in rows {
        let (bytes, keyword) = row?;
        if let Some(state) = TaskState::from_keyword(&keyword) {
            states.push((id_from(&bytes)?, state));
        }
    }
    if states.is_empty() {
        return Ok(HashMap::new());
    }
    let mut parent_stmt = conn.prepare_cached("SELECT parent_id FROM blocks WHERE id = ?1")?;
    let mut parents: HashMap<Id, Option<Id>> = HashMap::new();
    rollups(&states, |id| {
        if let Some(known) = parents.get(&id) {
            return Ok(*known);
        }
        let bytes: Option<Vec<u8>> = parent_stmt
            .query_row(params![id.as_bytes().as_slice()], |r| r.get(0))
            .optional()?
            .flatten();
        let parent = bytes.as_deref().map(id_from).transpose()?;
        parents.insert(id, parent);
        Ok(parent)
    })
}

pub(crate) fn block_rollup(conn: &Connection, block_id: Id) -> Result<Option<TaskRollup>> {
    let mut stmt = conn.prepare_cached(
        "WITH RECURSIVE below(id) AS (
             SELECT id FROM blocks WHERE parent_id = ?1 AND deleted_at IS NULL
             UNION ALL
             SELECT b.id FROM blocks b JOIN below ON b.parent_id = below.id
             WHERE b.deleted_at IS NULL
         )
         SELECT t.state FROM tasks t JOIN below ON t.block_id = below.id",
    )?;
    let rows = stmt.query_map(params![block_id.as_bytes().as_slice()], |r| {
        r.get::<_, String>(0)
    })?;
    let mut rollup = TaskRollup { done: 0, total: 0 };
    for row in rows {
        match TaskState::from_keyword(&row?) {
            Some(TaskState::Canceled) | None => {}
            Some(state) => {
                rollup.total += 1;
                if state == TaskState::Done {
                    rollup.done += 1;
                }
            }
        }
    }
    Ok((rollup.total > 0).then_some(rollup))
}

pub(crate) fn with_tag_added(content: &str, tag: Id) -> String {
    let token = format!("#[[{tag}]]");
    let (first, rest) = match content.split_once('\n') {
        Some((first, rest)) => (first, Some(rest)),
        None => (content, None),
    };
    let first = first.trim_end();
    let tagged = if first.is_empty() {
        token
    } else {
        format!("{first} {token}")
    };
    match rest {
        Some(rest) => format!("{tagged}\n{rest}"),
        None => tagged,
    }
}

pub(crate) fn with_tag_removed(
    content: &str,
    tag: Id,
    title: &str,
    tracked: &HashSet<Id>,
) -> String {
    let mut out = content.to_string();
    let mut tokens: Vec<Range<usize>> = tag_tokens(content, tracked)
        .into_iter()
        .filter(|(id, _)| *id == tag)
        .map(|(_, range)| range)
        .collect();
    tokens.reverse();
    for range in tokens {
        let line_end = content[range.end..]
            .find('\n')
            .map_or(content.len(), |offset| range.end + offset);
        let rest_is_tags = content[range.end..line_end]
            .split_whitespace()
            .all(|word| word.starts_with('#'));
        if rest_is_tags {
            let start = content[..range.start].trim_end_matches([' ', '\t']).len();
            out.replace_range(start..range.end, "");
        } else {
            out.replace_range(range, title);
        }
    }
    out
}

fn id_from(bytes: &[u8]) -> Result<Id> {
    Id::from_slice(bytes).ok_or_else(|| Error::InvariantViolation("invalid id bytes".to_string()))
}
