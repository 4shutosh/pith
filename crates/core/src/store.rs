use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet, VecDeque};
use std::ops::RangeInclusive;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use rusqlite::{Connection, OptionalExtension, Row, Transaction, TransactionBehavior, params};

use crate::derive;
use crate::error::{Error, Result};
use crate::id::Id;
use crate::journal::resolve_journal_date;
use crate::ops::Op;
use crate::parser;
use crate::schema::configure_and_migrate;
use crate::tasks::{
    self, TagSuggestion, TaggedTask, TaskFilter, TaskItem, TaskOverview, TaskPage, TaskTags,
    TrackedTag,
};
use crate::types::{
    ApplyResult, Backlink, Block, ChangeEntry, ChangeFeed, Crumb, FlatBlockRow, JournalActivity,
    LinkedReferenceGroup, LinkedReferenceItem, OpRecord, Origin, Page, PageWindow, PropRecord,
    SearchHit, TxMeta, TxnRecord,
};

pub(crate) struct VisibleBlock {
    pub block: Block,
    pub depth: u32,
    pub has_children: bool,
}

pub struct Store {
    pub(crate) conn: Connection,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LivePageState {
    pub id: Id,
    pub title: String,
    pub journal_day: Option<i32>,
    pub document_mode: bool,
    pub tracked: bool,
    pub default_tag: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LiveBlockState {
    pub id: Id,
    pub page_id: Id,
    pub parent_id: Option<Id>,
    pub order_key: String,
    pub content: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LiveSnapshot {
    pub pages: BTreeMap<Id, LivePageState>,
    pub blocks: BTreeMap<Id, LiveBlockState>,
}

pub(crate) struct AppliedOp {
    pub(crate) forward: Op,
    pub(crate) inverse: Vec<Op>,
    pub(crate) touched: Vec<Id>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum ApplyMode {
    Local,
    Remote,
}

impl Store {
    pub fn open(path: impl AsRef<Path>) -> Result<Self> {
        let mut conn = Connection::open(path)?;
        configure_and_migrate(&mut conn)?;
        Ok(Self { conn })
    }

    pub fn open_in_memory() -> Result<Self> {
        let mut conn = Connection::open_in_memory()?;
        configure_and_migrate(&mut conn)?;
        Ok(Self { conn })
    }

    pub fn apply_ops(&mut self, ops: &[Op], meta: &TxMeta) -> Result<ApplyResult> {
        self.apply_ops_inner(ops, meta, false)
    }

    pub fn dry_run_ops(&mut self, ops: &[Op], meta: &TxMeta) -> Result<ApplyResult> {
        self.apply_ops_inner(ops, meta, true)
    }

    fn apply_ops_inner(&mut self, ops: &[Op], meta: &TxMeta, dry_run: bool) -> Result<ApplyResult> {
        if meta.origin == Origin::Undo {
            return Err(Error::ReservedOrigin(Origin::Undo));
        }
        if ops.is_empty() {
            return Ok(ApplyResult {
                txn_id: None,
                applied_ops: Vec::new(),
                inverse_ops: Vec::new(),
            });
        }
        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let result = apply_in_tx(&tx, ops, meta, None)?;
        if !dry_run {
            tx.commit()?;
        }
        Ok(result)
    }

    pub fn undo(&mut self, txn_id: Id, meta: &TxMeta, force: bool) -> Result<ApplyResult> {
        self.undo_inner(txn_id, meta, force, false)
    }

    pub fn dry_run_undo(&mut self, txn_id: Id, meta: &TxMeta, force: bool) -> Result<ApplyResult> {
        self.undo_inner(txn_id, meta, force, true)
    }

    fn undo_inner(
        &mut self,
        txn_id: Id,
        meta: &TxMeta,
        force: bool,
        dry_run: bool,
    ) -> Result<ApplyResult> {
        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let result = undo_in_tx(&tx, txn_id, meta, force)?;
        if !dry_run {
            tx.commit()?;
        }
        Ok(result)
    }

    pub fn get_page_by_journal_day(&self, journal_day: i32) -> Result<Option<Page>> {
        self.conn
            .query_row(
                "SELECT id, title, title_lower, journal_day, document_mode,
                        created_at, updated_at, created_by, updated_by, deleted_at, version, favorite, tracked, default_tag, show_linked_refs, show_unlinked_refs
                 FROM pages WHERE journal_day = ?1 AND deleted_at IS NULL",
                params![journal_day],
                row_to_page,
            )
            .optional()
            .map_err(Error::from)
    }

    pub fn short_id(&self, id: Id) -> Result<String> {
        let rev = id.reversed_hex();
        let mut max_common = 0usize;
        for (prev_sql, next_sql) in [
            (
                "SELECT id_rev FROM pages WHERE id_rev < ?1 ORDER BY id_rev DESC LIMIT 1",
                "SELECT id_rev FROM pages WHERE id_rev > ?1 ORDER BY id_rev ASC LIMIT 1",
            ),
            (
                "SELECT id_rev FROM blocks WHERE id_rev < ?1 ORDER BY id_rev DESC LIMIT 1",
                "SELECT id_rev FROM blocks WHERE id_rev > ?1 ORDER BY id_rev ASC LIMIT 1",
            ),
            (
                "SELECT id_rev FROM txns WHERE id_rev < ?1 ORDER BY id_rev DESC LIMIT 1",
                "SELECT id_rev FROM txns WHERE id_rev > ?1 ORDER BY id_rev ASC LIMIT 1",
            ),
        ] {
            for sql in [prev_sql, next_sql] {
                let mut stmt = self.conn.prepare_cached(sql)?;
                let neighbor: Option<String> =
                    stmt.query_row(params![rev], |r| r.get(0)).optional()?;
                if let Some(other) = neighbor {
                    let common = common_prefix_len(&rev, &other);
                    if common > max_common {
                        max_common = common;
                    }
                }
            }
        }
        let len = (max_common + 1).clamp(6, 32);
        Ok(id.short_suffix(len))
    }

    pub fn find_live_pages_by_suffix(&self, suffix: &str) -> Result<Vec<Id>> {
        let (lo, hi) = suffix_rev_bounds(suffix);
        let mut stmt = self.conn.prepare_cached(
            "SELECT id FROM pages
             WHERE id_rev >= ?1 AND id_rev <= ?2 AND deleted_at IS NULL",
        )?;
        collect_ids(stmt.query_map(params![lo, hi], |r| r.get::<_, Vec<u8>>(0))?)
    }

    pub fn find_live_blocks_by_suffix(&self, suffix: &str) -> Result<Vec<Id>> {
        let (lo, hi) = suffix_rev_bounds(suffix);
        let mut stmt = self.conn.prepare_cached(
            "SELECT id FROM blocks
             WHERE id_rev >= ?1 AND id_rev <= ?2 AND deleted_at IS NULL",
        )?;
        collect_ids(stmt.query_map(params![lo, hi], |r| r.get::<_, Vec<u8>>(0))?)
    }

    pub fn find_txns_by_suffix(&self, suffix: &str) -> Result<Vec<Id>> {
        let (lo, hi) = suffix_rev_bounds(suffix);
        let mut stmt = self
            .conn
            .prepare_cached("SELECT id FROM txns WHERE id_rev >= ?1 AND id_rev <= ?2")?;
        collect_ids(stmt.query_map(params![lo, hi], |r| r.get::<_, Vec<u8>>(0))?)
    }

    pub(crate) fn conn(&self) -> &Connection {
        &self.conn
    }

    pub fn is_undone(&self, txn_id: Id) -> Result<bool> {
        txn_is_undone(&self.conn, txn_id)
    }

    pub fn get_page(&self, id: Id) -> Result<Option<Page>> {
        self.conn
            .query_row(
                "SELECT id, title, title_lower, journal_day, document_mode,
                        created_at, updated_at, created_by, updated_by, deleted_at, version, favorite, tracked, default_tag, show_linked_refs, show_unlinked_refs
                 FROM pages WHERE id = ?1",
                params![id.as_bytes().as_slice()],
                row_to_page,
            )
            .optional()
            .map_err(Error::from)
    }

    pub fn get_page_by_title(&self, title: &str) -> Result<Option<Page>> {
        let lower = title.to_lowercase();
        self.conn
            .query_row(
                "SELECT id, title, title_lower, journal_day, document_mode,
                        created_at, updated_at, created_by, updated_by, deleted_at, version, favorite, tracked, default_tag, show_linked_refs, show_unlinked_refs
                 FROM pages WHERE title_lower = ?1 AND deleted_at IS NULL",
                params![lower],
                row_to_page,
            )
            .optional()
            .map_err(Error::from)
    }

    pub fn list_live_pages(&self) -> Result<Vec<Page>> {
        let mut stmt = self.conn.prepare(
            "SELECT id, title, title_lower, journal_day, document_mode,
                    created_at, updated_at, created_by, updated_by, deleted_at, version, favorite, tracked, default_tag, show_linked_refs, show_unlinked_refs
             FROM pages WHERE deleted_at IS NULL ORDER BY title_lower, id",
        )?;
        let rows = stmt.query_map([], row_to_page)?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }

    pub fn journals_before(&self, journal_day: i32, limit: usize) -> Result<Vec<Page>> {
        let sql = format!(
            "SELECT id, title, title_lower, journal_day, document_mode,
                    created_at, updated_at, created_by, updated_by, deleted_at, version, favorite, tracked, default_tag, show_linked_refs, show_unlinked_refs
             FROM pages
             WHERE deleted_at IS NULL AND journal_day IS NOT NULL AND journal_day < ?1
               AND EXISTS (SELECT 1 FROM blocks WHERE {WRITTEN_BLOCK})
             ORDER BY journal_day DESC
             LIMIT ?2"
        );
        let mut stmt = self.conn.prepare(&sql)?;
        let rows = stmt.query_map(params![journal_day, limit as i64], row_to_page)?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }

    pub fn journal_activity(&self, days: RangeInclusive<i32>) -> Result<Vec<JournalActivity>> {
        let sql = format!(
            "SELECT pages.id, pages.journal_day, COUNT(*)
             FROM pages JOIN blocks ON {WRITTEN_BLOCK}
             WHERE pages.deleted_at IS NULL AND pages.journal_day BETWEEN ?1 AND ?2
             GROUP BY pages.id
             ORDER BY pages.journal_day ASC"
        );
        let mut stmt = self.conn.prepare(&sql)?;
        let rows = stmt.query_map(params![days.start(), days.end()], |row| {
            let id_bytes: Vec<u8> = row.get(0)?;
            Ok(JournalActivity {
                page_id: Id::from_slice(&id_bytes).ok_or(rusqlite::Error::InvalidQuery)?,
                journal_day: row.get(1)?,
                block_count: row.get(2)?,
            })
        })?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }

    pub fn list_journals(&self, limit: usize) -> Result<Vec<Page>> {
        let mut stmt = self.conn.prepare(
            "SELECT id, title, title_lower, journal_day, document_mode,
                    created_at, updated_at, created_by, updated_by, deleted_at, version, favorite, tracked, default_tag, show_linked_refs, show_unlinked_refs
             FROM pages
             WHERE deleted_at IS NULL AND journal_day IS NOT NULL
             ORDER BY journal_day DESC
             LIMIT ?1",
        )?;
        let rows = stmt.query_map(params![limit as i64], row_to_page)?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }

    pub fn list_page_summaries(&self) -> Result<Vec<crate::types::PageSummary>> {
        let mut stmt = self.conn.prepare(
            "SELECT p.id, p.title, p.title_lower, p.journal_day, p.document_mode,
                    p.created_at, p.updated_at, p.created_by, p.updated_by, p.deleted_at,
                    p.version, p.favorite, p.tracked, p.default_tag, p.show_linked_refs, p.show_unlinked_refs,
                    (SELECT COUNT(*) FROM blocks b
                     WHERE b.page_id = p.id AND b.deleted_at IS NULL),
                    (SELECT COUNT(DISTINCT r.src_block) FROM refs r
                     WHERE r.target = p.id)
             FROM pages p
             WHERE p.deleted_at IS NULL
             ORDER BY p.updated_at DESC, p.title_lower, p.id",
        )?;
        let rows = stmt.query_map([], |row| {
            let page = row_to_page(row)?;
            let block_count: i64 = row.get(16)?;
            let backlink_count: i64 = row.get(17)?;
            Ok(crate::types::PageSummary {
                page,
                block_count: block_count.max(0) as u64,
                backlink_count: backlink_count.max(0) as u64,
            })
        })?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }

    pub fn get_block(&self, id: Id) -> Result<Option<Block>> {
        self.conn
            .query_row(
                "SELECT id, page_id, parent_id, order_key, content, collapsed,
                        created_at, updated_at, created_by, updated_by, deleted_at, version
                 FROM blocks WHERE id = ?1",
                params![id.as_bytes().as_slice()],
                row_to_block,
            )
            .optional()
            .map_err(Error::from)
    }

    pub fn list_children(&self, page_id: Id, parent_id: Option<Id>) -> Result<Vec<Block>> {
        let mut out = Vec::new();
        match parent_id {
            Some(pid) => {
                let mut stmt = self.conn.prepare(
                    "SELECT id, page_id, parent_id, order_key, content, collapsed,
                            created_at, updated_at, created_by, updated_by, deleted_at, version
                     FROM blocks
                     WHERE page_id = ?1 AND parent_id = ?2 AND deleted_at IS NULL
                     ORDER BY order_key, id",
                )?;
                let rows = stmt.query_map(
                    params![page_id.as_bytes().as_slice(), pid.as_bytes().as_slice()],
                    row_to_block,
                )?;
                for row in rows {
                    out.push(row?);
                }
            }
            None => {
                let mut stmt = self.conn.prepare(
                    "SELECT id, page_id, parent_id, order_key, content, collapsed,
                            created_at, updated_at, created_by, updated_by, deleted_at, version
                     FROM blocks
                     WHERE page_id = ?1 AND parent_id IS NULL AND deleted_at IS NULL
                     ORDER BY order_key, id",
                )?;
                let rows = stmt.query_map(params![page_id.as_bytes().as_slice()], row_to_block)?;
                for row in rows {
                    out.push(row?);
                }
            }
        }
        Ok(out)
    }

    pub fn pages_by_prop(&self, key: &str) -> Result<HashMap<String, Id>> {
        let mut stmt = self.conn.prepare(
            "SELECT pr.value, b.page_id
             FROM props pr
             JOIN blocks b ON b.id = pr.block_id
             JOIN pages p ON p.id = b.page_id
             WHERE pr.key = ?1 AND b.deleted_at IS NULL AND p.deleted_at IS NULL",
        )?;
        let rows = stmt.query_map(params![key], |row| {
            let value: String = row.get(0)?;
            let page_bytes: Vec<u8> = row.get(1)?;
            let page_id = Id::from_slice(&page_bytes).ok_or(rusqlite::Error::InvalidQuery)?;
            Ok((value, page_id))
        })?;
        let mut out = HashMap::new();
        for row in rows {
            let (value, page_id) = row?;
            out.insert(value, page_id);
        }
        Ok(out)
    }

    pub fn list_live_blocks(&self, page_id: Id) -> Result<Vec<Block>> {
        let mut stmt = self.conn.prepare(
            "SELECT id, page_id, parent_id, order_key, content, collapsed,
                    created_at, updated_at, created_by, updated_by, deleted_at, version
             FROM blocks
             WHERE page_id = ?1 AND deleted_at IS NULL
             ORDER BY order_key, id",
        )?;
        let rows = stmt.query_map(params![page_id.as_bytes().as_slice()], row_to_block)?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }

    pub fn list_txns(&self, actor: Option<&str>) -> Result<Vec<TxnRecord>> {
        let mut out = Vec::new();
        match actor {
            Some(actor_name) => {
                let mut stmt = self.conn.prepare(
                    "SELECT id, ts, origin, actor, session, summary, undoes
                     FROM txns WHERE actor = ?1 ORDER BY seq DESC",
                )?;
                let rows = stmt.query_map(params![actor_name], row_to_txn)?;
                for row in rows {
                    out.push(row?);
                }
            }
            None => {
                let mut stmt = self.conn.prepare(
                    "SELECT id, ts, origin, actor, session, summary, undoes
                     FROM txns ORDER BY seq DESC",
                )?;
                let rows = stmt.query_map([], row_to_txn)?;
                for row in rows {
                    out.push(row?);
                }
            }
        }
        Ok(out)
    }

    pub fn get_txn_ops(&self, txn_id: Id) -> Result<Vec<OpRecord>> {
        fetch_txn_ops(&self.conn, txn_id)
    }

    pub fn live_snapshot(&self) -> Result<LiveSnapshot> {
        let mut pages = BTreeMap::new();
        for page in self.list_live_pages()? {
            pages.insert(
                page.id,
                LivePageState {
                    id: page.id,
                    title: page.title,
                    journal_day: page.journal_day,
                    document_mode: page.document_mode,
                    tracked: page.tracked,
                    default_tag: page.default_tag,
                },
            );
        }

        let mut stmt = self.conn.prepare(
            "SELECT id, page_id, parent_id, order_key, content, collapsed,
                    created_at, updated_at, created_by, updated_by, deleted_at, version
             FROM blocks WHERE deleted_at IS NULL",
        )?;
        let rows = stmt.query_map([], row_to_block)?;
        let mut blocks = BTreeMap::new();
        for row in rows {
            let block = row?;
            blocks.insert(
                block.id,
                LiveBlockState {
                    id: block.id,
                    page_id: block.page_id,
                    parent_id: block.parent_id,
                    order_key: block.order_key,
                    content: block.content,
                },
            );
        }

        Ok(LiveSnapshot { pages, blocks })
    }

    pub fn referenced_block_ids(&self) -> Result<std::collections::HashSet<Id>> {
        let mut stmt = self
            .conn
            .prepare("SELECT DISTINCT target FROM refs WHERE kind = 'block'")?;
        let rows = stmt.query_map([], |row| {
            let bytes: Vec<u8> = row.get(0)?;
            Ok(bytes)
        })?;
        let mut out = std::collections::HashSet::new();
        for row in rows {
            let bytes = row?;
            if let Some(id) = Id::from_slice(&bytes) {
                out.insert(id);
            }
        }
        Ok(out)
    }

    pub fn render_content(&self, content: &str) -> Result<String> {
        let mut cache = HashMap::new();
        derive::render_content_with_cache(&self.conn, &mut cache, content)
    }

    pub fn search(&self, query: &str, limit: usize) -> Result<Vec<SearchHit>> {
        derive::search_blocks(&self.conn, query, limit, now_millis())
    }

    pub fn backlinks(&self, target: Id) -> Result<Vec<Backlink>> {
        derive::query_backlinks(&self.conn, target)
    }

    pub fn linked_references(&self, target: Id) -> Result<Vec<LinkedReferenceGroup>> {
        let mut stmt = self.conn.prepare(
            "SELECT r.src_block, b.page_id, p.title, p.journal_day, r.kind
             FROM refs r
             JOIN blocks b ON b.id = r.src_block
             JOIN pages p ON p.id = b.page_id
             WHERE r.target = ?1 AND b.deleted_at IS NULL AND p.deleted_at IS NULL
             ORDER BY
               CASE WHEN p.journal_day IS NOT NULL THEN 0 ELSE 1 END,
               p.journal_day DESC,
               p.title_lower ASC,
               p.id ASC,
               r.kind ASC",
        )?;
        let rows = stmt.query_map(params![target.as_bytes().as_slice()], |r| {
            Ok((
                r.get::<_, Vec<u8>>(0)?,
                r.get::<_, Vec<u8>>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, Option<i32>>(3)?,
                r.get::<_, String>(4)?,
            ))
        })?;

        let mut page_order: Vec<(Id, String, Option<i32>)> = Vec::new();
        let mut page_matches: HashMap<Id, HashMap<Id, String>> = HashMap::new();
        for row in rows {
            let (bid_b, pid_b, page_title, journal_day, kind) = row?;
            let block_id = Id::from_slice(&bid_b)
                .ok_or_else(|| Error::InvariantViolation("invalid block id bytes".to_string()))?;
            let page_id = Id::from_slice(&pid_b)
                .ok_or_else(|| Error::InvariantViolation("invalid page id bytes".to_string()))?;
            let entry = page_matches.entry(page_id).or_insert_with(|| {
                page_order.push((page_id, page_title, journal_day));
                HashMap::new()
            });
            entry.entry(block_id).or_insert(kind);
        }

        let mut title_cache: HashMap<Id, Option<derive::PageLookup>> = HashMap::new();
        let mut groups = Vec::with_capacity(page_order.len());
        for (page_id, page_title, journal_day) in page_order {
            let Some(matched) = page_matches.get(&page_id) else {
                continue;
            };
            let items = self.linked_reference_items_in_page(page_id, matched, &mut title_cache)?;
            if !items.is_empty() {
                groups.push(LinkedReferenceGroup {
                    page_id,
                    page_title,
                    journal_day,
                    items,
                });
            }
        }
        Ok(groups)
    }

    fn linked_reference_items_in_page(
        &self,
        page_id: Id,
        matched: &HashMap<Id, String>,
        title_cache: &mut HashMap<Id, Option<derive::PageLookup>>,
    ) -> Result<Vec<LinkedReferenceItem>> {
        let live_blocks = self.list_live_blocks(page_id)?;
        let mut by_parent: HashMap<Option<Id>, Vec<&Block>> = HashMap::new();
        for block in &live_blocks {
            by_parent.entry(block.parent_id).or_default().push(block);
        }
        let rollups = tasks::page_rollups(&self.conn, page_id)?;
        let mut items = Vec::new();
        let mut ancestors: Vec<&Block> = Vec::new();
        let mut stack: Vec<(&Block, usize)> = Vec::new();
        if let Some(roots) = by_parent.get(&None) {
            for &root in roots.iter().rev() {
                stack.push((root, 0));
            }
        }

        while let Some((block, depth)) = stack.pop() {
            ancestors.truncate(depth);
            if let Some(kind) = matched.get(&block.id) {
                let mut crumbs = Vec::with_capacity(ancestors.len());
                for ancestor in &ancestors {
                    let rendered = derive::render_content_with_cache(
                        &self.conn,
                        title_cache,
                        &ancestor.content,
                    )?;
                    crumbs.push(Crumb {
                        block_id: Some(ancestor.id),
                        label: crate::snippet::crumb(&rendered),
                    });
                }
                let rows =
                    self.linked_reference_subtree(block, &by_parent, &rollups, title_cache)?;
                items.push(LinkedReferenceItem {
                    block_id: block.id,
                    kind: kind.clone(),
                    ancestors: crumbs,
                    rows,
                });
                continue;
            }
            if let Some(kids) = by_parent.get(&Some(block.id)) {
                ancestors.push(block);
                for &child in kids.iter().rev() {
                    stack.push((child, depth + 1));
                }
            }
        }
        Ok(items)
    }

    fn linked_reference_subtree(
        &self,
        root: &Block,
        by_parent: &HashMap<Option<Id>, Vec<&Block>>,
        rollups: &HashMap<Id, tasks::TaskRollup>,
        title_cache: &mut HashMap<Id, Option<derive::PageLookup>>,
    ) -> Result<Vec<FlatBlockRow>> {
        let mut rows = Vec::new();
        let mut stack: Vec<(&Block, u32)> = vec![(root, 0)];
        while let Some((block, depth)) = stack.pop() {
            let children = by_parent.get(&Some(block.id));
            let has_children = children.is_some_and(|c| !c.is_empty());
            rows.push(self.flat_row(
                block,
                None,
                depth,
                has_children,
                rollups.get(&block.id).copied(),
                title_cache,
            )?);
            if !block.collapsed
                && let Some(kids) = children
            {
                for &child in kids.iter().rev() {
                    stack.push((child, depth + 1));
                }
            }
        }
        Ok(rows)
    }

    pub fn find_props(&self, key: &str, value: Option<&str>) -> Result<Vec<PropRecord>> {
        derive::query_props(&self.conn, key, value)
    }

    pub fn list_tasks(&self, state: Option<&str>) -> Result<Vec<Block>> {
        let mut out = Vec::new();
        match state {
            Some(s) => {
                let mut stmt = self.conn.prepare(
                    "SELECT b.id, b.page_id, b.parent_id, b.order_key, b.content, b.collapsed,
                            b.created_at, b.updated_at, b.created_by, b.updated_by, b.deleted_at, b.version
                     FROM tasks t
                     JOIN blocks b ON b.id = t.block_id
                     JOIN pages p ON p.id = b.page_id
                     WHERE t.state = ?1 AND b.deleted_at IS NULL AND p.deleted_at IS NULL
                     ORDER BY p.title_lower, b.order_key, b.id",
                )?;
                let rows = stmt.query_map(params![s], row_to_block)?;
                for row in rows {
                    out.push(row?);
                }
            }
            None => {
                let mut stmt = self.conn.prepare(
                    "SELECT b.id, b.page_id, b.parent_id, b.order_key, b.content, b.collapsed,
                            b.created_at, b.updated_at, b.created_by, b.updated_by, b.deleted_at, b.version
                     FROM tasks t
                     JOIN blocks b ON b.id = t.block_id
                     JOIN pages p ON p.id = b.page_id
                     WHERE b.deleted_at IS NULL AND p.deleted_at IS NULL
                     ORDER BY p.title_lower, b.order_key, b.id",
                )?;
                let rows = stmt.query_map([], row_to_block)?;
                for row in rows {
                    out.push(row?);
                }
            }
        }
        Ok(out)
    }

    pub fn task_overview(&self) -> Result<TaskOverview> {
        let tagged = tasks::tagged_tasks(&self.conn)?;
        let by_tag = tasks::counts_by_tag(&tagged);
        let mut stmt = self.conn.prepare(
            "SELECT id, title, title_lower, journal_day, document_mode,
                    created_at, updated_at, created_by, updated_by, deleted_at, version, favorite, tracked, default_tag, show_linked_refs, show_unlinked_refs
             FROM pages WHERE tracked = 1 AND deleted_at IS NULL ORDER BY title_lower, id",
        )?;
        let rows = stmt.query_map([], row_to_page)?;
        let mut tags = Vec::new();
        for row in rows {
            let page = row?;
            let counts = by_tag.get(&page.id).copied().unwrap_or_default();
            tags.push(TrackedTag { page, counts });
        }
        Ok(TaskOverview {
            tags,
            counts: tasks::overall_counts(&tagged),
        })
    }

    pub fn task_tags(&self, block_id: Id) -> Result<Option<TaskTags>> {
        tasks::task_tags(&self.conn, block_id)
    }

    pub fn task_list(&self, filter: TaskFilter) -> Result<Vec<TaskItem>> {
        Ok(self.task_page(filter, 0, usize::MAX)?.items)
    }

    pub fn task_page(&self, filter: TaskFilter, offset: usize, limit: usize) -> Result<TaskPage> {
        let mut by_page: HashMap<Id, Vec<TaggedTask>> = HashMap::new();
        for task in tasks::tagged_tasks(&self.conn)? {
            let tag_matches = filter.tag.is_none_or(|tag| task.tags.contains(&tag));
            let state_matches = filter.state.is_none_or(|state| task.state == state)
                && (!filter.open_only || task.state.is_open());
            if tag_matches && state_matches {
                by_page.entry(task.page_id).or_default().push(task);
            }
        }
        let mut pages = Vec::with_capacity(by_page.len());
        for (page_id, picked) in &by_page {
            let page = self.get_page(*page_id)?.ok_or(Error::NotFound(*page_id))?;
            let newest = picked.iter().map(|t| t.updated_at).max().unwrap_or(0);
            pages.push((newest, page));
        }
        pages.sort_by(|(a_newest, a), (b_newest, b)| {
            b_newest
                .cmp(a_newest)
                .then_with(|| a.title_lower.cmp(&b.title_lower))
                .then(a.id.cmp(&b.id))
        });

        let total = by_page.values().map(Vec::len).sum();
        let mut title_cache: HashMap<Id, Option<derive::PageLookup>> = HashMap::new();
        let mut items = Vec::new();
        let mut skip = offset;
        for (_, page) in pages {
            if items.len() >= limit {
                break;
            }
            let picked = by_page.remove(&page.id).unwrap_or_default();
            if skip >= picked.len() {
                skip -= picked.len();
                continue;
            }
            let mut out = Vec::new();
            let wanted: HashMap<Id, TaggedTask> =
                picked.into_iter().map(|t| (t.block_id, t)).collect();
            let tree = self.walk_tree(page.id, None, true)?;
            let parents: HashMap<Id, Option<Id>> = tree
                .iter()
                .map(|item| (item.block.id, item.block.parent_id))
                .collect();
            let states: Vec<(Id, tasks::TaskState)> = tree
                .iter()
                .filter_map(|item| {
                    parser::parse_task_state(&item.block.content)
                        .and_then(|keyword| tasks::TaskState::from_keyword(&keyword))
                        .map(|state| (item.block.id, state))
                })
                .collect();
            let rollups = tasks::rollups(&states, |id| Ok(parents.get(&id).copied().flatten()))?;
            let mut labels: HashMap<Id, String> = HashMap::new();
            let mut ancestors: Vec<&Block> = Vec::new();
            for item in &tree {
                ancestors.truncate(item.depth as usize);
                if let Some(task) = wanted.get(&item.block.id) {
                    let mut crumbs = vec![Crumb {
                        block_id: None,
                        label: page.title.clone(),
                    }];
                    for ancestor in &ancestors {
                        let label = match labels.get(&ancestor.id) {
                            Some(label) => label.clone(),
                            None => {
                                let rendered = crate::snippet::plain_crumb(
                                    &self.render_content(&ancestor.content)?,
                                );
                                let label = parser::set_task_state_in_content(&rendered, None);
                                labels.insert(ancestor.id, label.clone());
                                label
                            }
                        };
                        crumbs.push(Crumb {
                            block_id: Some(ancestor.id),
                            label,
                        });
                    }
                    let row = self.flat_row(
                        &item.block,
                        None,
                        0,
                        item.has_children,
                        rollups.get(&item.block.id).copied(),
                        &mut title_cache,
                    )?;
                    out.push(TaskItem {
                        row,
                        state: task.state,
                        tags: task.tags.clone(),
                        own_tags: task.own_tags.clone(),
                        crumbs,
                        updated_at: item.block.updated_at,
                        page_journal_day: page.journal_day,
                    });
                }
                ancestors.push(&item.block);
            }
            let wanted_here = limit - items.len();
            items.extend(out.into_iter().skip(skip).take(wanted_here));
            skip = 0;
        }
        Ok(TaskPage { items, total })
    }

    pub fn set_tag_tracked(
        &mut self,
        page_id: Id,
        tracked: bool,
        meta: &TxMeta,
    ) -> Result<ApplyResult> {
        let ops = self.tag_tracked_ops(page_id, tracked)?;
        self.apply_ops(&ops, meta)
    }

    pub fn set_default_tag(&mut self, page_id: Id, meta: &TxMeta) -> Result<ApplyResult> {
        let ops = self.default_tag_ops(page_id)?;
        self.apply_ops(&ops, meta)
    }

    pub fn tag_tracked_ops(&self, page_id: Id, tracked: bool) -> Result<Vec<Op>> {
        let page = self.get_page(page_id)?.ok_or(Error::NotFound(page_id))?;
        let mut ops = Vec::new();
        if !tracked && page.default_tag {
            ops.push(Op::SetPageDefaultTag {
                id: page_id,
                is_default: false,
            });
        }
        if page.tracked != tracked {
            ops.push(Op::SetPageTracked {
                id: page_id,
                tracked,
            });
        }
        Ok(ops)
    }

    pub fn track_tag_named(&mut self, name: &str, meta: &TxMeta) -> Result<(Id, ApplyResult)> {
        let (id, ops) = self.tag_named_ops(name)?;
        Ok((id, self.apply_ops(&ops, meta)?))
    }

    pub fn tag_named_ops(&self, name: &str) -> Result<(Id, Vec<Op>)> {
        let title = tasks::tag_title(name);
        if title.is_empty() {
            return Err(Error::EmptyInput);
        }
        if let Some(page) = self.get_page_by_title(title)? {
            if page.journal_day.is_some() {
                return Err(Error::JournalCannotBeTag(page.id));
            }
            return Ok((page.id, self.tag_tracked_ops(page.id, true)?));
        }
        let id = Id::new();
        Ok((
            id,
            vec![
                Op::CreatePage {
                    id,
                    title: title.to_string(),
                    journal_day: None,
                    document_mode: false,
                },
                Op::SetPageTracked { id, tracked: true },
            ],
        ))
    }

    pub fn tag_suggestions(&self, query: &str, limit: usize) -> Result<Vec<TagSuggestion>> {
        let needle = tasks::tag_title(query).to_lowercase();
        let mut stmt = self.conn.prepare(
            "SELECT p.id, p.title, p.title_lower, p.journal_day, p.document_mode,
                    p.created_at, p.updated_at, p.created_by, p.updated_by, p.deleted_at, p.version,
                    p.favorite, p.tracked, p.default_tag, p.show_linked_refs, p.show_unlinked_refs, COUNT(DISTINCT r.src_block)
             FROM pages p
             JOIN refs r ON r.target = p.id AND r.kind = 'tag'
             JOIN blocks b ON b.id = r.src_block AND b.deleted_at IS NULL
             WHERE p.deleted_at IS NULL AND p.tracked = 0 AND p.journal_day IS NULL
               AND instr(p.title_lower, ?1) > 0
             GROUP BY p.id
             ORDER BY COUNT(DISTINCT r.src_block) DESC, p.title_lower, p.id
             LIMIT ?2",
        )?;
        let rows = stmt.query_map(params![needle, limit as i64], |row| {
            let uses: i64 = row.get(16)?;
            Ok(TagSuggestion {
                page: row_to_page(row)?,
                uses: uses.max(0) as u32,
            })
        })?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }

    pub fn suggest_tags(&self, query: &str, limit: usize) -> Result<Vec<Page>> {
        let needle = tasks::tag_title(query).to_lowercase();
        let mut stmt = self.conn.prepare_cached(
            "SELECT p.id, p.title, p.title_lower, p.journal_day, p.document_mode,
                    p.created_at, p.updated_at, p.created_by, p.updated_by, p.deleted_at, p.version,
                    p.favorite, p.tracked, p.default_tag, p.show_linked_refs, p.show_unlinked_refs
             FROM pages p
             WHERE p.deleted_at IS NULL AND p.journal_day IS NULL
               AND instr(p.title_lower, ?1) > 0
             ORDER BY p.title_lower = ?1 DESC,
                      substr(p.title_lower, 1, length(?1)) = ?1 DESC,
                      p.tracked DESC,
                      (SELECT COUNT(DISTINCT r.src_block)
                         FROM refs r JOIN blocks b ON b.id = r.src_block AND b.deleted_at IS NULL
                        WHERE r.target = p.id AND r.kind = 'tag') DESC,
                      p.title_lower, p.id
             LIMIT ?2",
        )?;
        let rows = stmt.query_map(params![needle, limit as i64], row_to_page)?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    }

    pub fn default_tag_ops(&self, page_id: Id) -> Result<Vec<Op>> {
        let page = self.get_page(page_id)?.ok_or(Error::NotFound(page_id))?;
        let mut ops = Vec::new();
        if !page.tracked {
            ops.push(Op::SetPageTracked {
                id: page_id,
                tracked: true,
            });
        }
        if !page.default_tag {
            ops.push(Op::SetPageDefaultTag {
                id: page_id,
                is_default: true,
            });
        }
        Ok(ops)
    }

    pub(crate) fn tag_tracking(&self) -> Result<tasks::Tracking> {
        tasks::tracking(&self.conn)
    }

    pub fn rebuild_derived(&mut self) -> Result<()> {
        derive::rebuild_all(&mut self.conn)
    }

    pub fn read_page_window(&self, page_id: Id, offset: u64, limit: u64) -> Result<PageWindow> {
        let page = self.get_page(page_id)?.ok_or(Error::NotFound(page_id))?;
        if page.deleted_at.is_some() {
            return Err(Error::DeletedEntity(page_id));
        }

        let visible = self.visible_blocks(page_id)?;
        let total_visible = visible.len() as u64;
        let start = (offset as usize).min(visible.len());
        let end = start.saturating_add(limit as usize).min(visible.len());
        let mut title_cache: HashMap<Id, Option<derive::PageLookup>> = HashMap::new();
        let mut rows = Vec::with_capacity(end - start);

        let rollups = tasks::page_rollups(&self.conn, page.id)?;
        for item in &visible[start..end] {
            rows.push(self.flat_row(
                &item.block,
                None,
                item.depth,
                item.has_children,
                rollups.get(&item.block.id).copied(),
                &mut title_cache,
            )?);
        }

        Ok(PageWindow {
            page,
            total_visible,
            offset: start as u64,
            rows,
        })
    }

    pub fn block_row(&self, id: Id) -> Result<Option<FlatBlockRow>> {
        self.block_row_from(id, None)
    }

    pub fn block_row_from(&self, id: Id, root_id: Option<Id>) -> Result<Option<FlatBlockRow>> {
        let Some(block) = self.get_block(id)? else {
            return Ok(None);
        };
        if block.deleted_at.is_some() {
            return Ok(None);
        }
        let Some(depth) = self.depth_below(&block, root_id)? else {
            return Ok(None);
        };
        let has_children = !self.list_children(block.page_id, Some(id))?.is_empty();
        let mut title_cache = HashMap::new();
        let rollup = tasks::block_rollup(&self.conn, id)?;
        Ok(Some(self.flat_row(
            &block,
            root_id,
            depth,
            has_children,
            rollup,
            &mut title_cache,
        )?))
    }

    fn depth_below(&self, block: &Block, root_id: Option<Id>) -> Result<Option<u32>> {
        if root_id == Some(block.id) {
            return Ok(Some(0));
        }
        let mut depth = 0;
        let mut parent = block.parent_id;
        while let Some(parent_id) = parent {
            depth += 1;
            if root_id == Some(parent_id) {
                return Ok(Some(depth));
            }
            parent = self.get_block(parent_id)?.and_then(|b| b.parent_id);
        }
        Ok(root_id.is_none().then_some(depth))
    }

    fn flat_row(
        &self,
        block: &Block,
        view_root: Option<Id>,
        depth: u32,
        has_children: bool,
        task_rollup: Option<tasks::TaskRollup>,
        title_cache: &mut HashMap<Id, Option<derive::PageLookup>>,
    ) -> Result<FlatBlockRow> {
        let rendered_content =
            derive::render_content_with_cache(&self.conn, title_cache, &block.content)?;
        let spans = derive::render_spans(&self.conn, title_cache, &block.content)?;
        let kind = parser::classify_block(&rendered_content);
        let (props, body_spans) =
            derive::render_block_props_and_body(&self.conn, title_cache, &block.content)?;
        let display = crate::display::block_display(body_spans.as_ref().unwrap_or(&spans), &kind);
        Ok(FlatBlockRow {
            id: block.id,
            page_id: block.page_id,
            parent_id: block.parent_id,
            order_key: block.order_key.clone(),
            depth,
            raw_content: block.content.clone(),
            rendered_content,
            spans,
            kind,
            props,
            body_spans,
            display,
            collapsed: block.collapsed && view_root != Some(block.id),
            has_children,
            task_rollup,
            version: block.version,
        })
    }

    pub fn find_in_page(
        &self,
        page_id: Id,
        root_block_id: Option<Id>,
        query: &str,
    ) -> Result<Vec<crate::types::PageMatch>> {
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }
        let blocks = self.walk_tree(page_id, root_block_id, true)?;
        let mut title_cache: HashMap<Id, Option<derive::PageLookup>> = HashMap::new();
        let mut out = Vec::new();
        for item in blocks {
            let row = self.flat_row(
                &item.block,
                root_block_id,
                item.depth,
                item.has_children,
                None,
                &mut title_cache,
            )?;
            for (start, len) in parser::find_case_insensitive_matches(&row.display.text(), trimmed)
            {
                out.push(crate::types::PageMatch {
                    block_id: item.block.id,
                    start,
                    len,
                });
            }
        }
        Ok(out)
    }

    pub fn preview_page(
        &self,
        page_id: Id,
        max_lines: usize,
    ) -> Result<Option<crate::types::LinkPreview>> {
        let Some(page) = self.get_page(page_id)? else {
            return Ok(None);
        };
        if page.deleted_at.is_some() {
            return Ok(Some(crate::types::LinkPreview {
                title: page.title,
                deleted: true,
                lines: Vec::new(),
                total_blocks: 0,
                backlink_count: 0,
                parent_path: Vec::new(),
            }));
        }
        let visible = self.visible_blocks(page_id)?;
        let total_blocks = visible.len() as u64;
        let backlink_count: i64 = self.conn.query_row(
            "SELECT COUNT(DISTINCT r.src_block)
             FROM refs r
             JOIN blocks b ON b.id = r.src_block
             JOIN pages p ON p.id = b.page_id
             WHERE r.target = ?1 AND b.deleted_at IS NULL AND p.deleted_at IS NULL",
            params![page_id.as_bytes().as_slice()],
            |r| r.get(0),
        )?;
        let mut title_cache: HashMap<Id, Option<derive::PageLookup>> = HashMap::new();
        let mut lines = Vec::new();
        for item in visible.iter().take(max_lines) {
            lines.push(crate::types::PreviewLine {
                depth: item.depth,
                spans: derive::render_spans(&self.conn, &mut title_cache, &item.block.content)?,
            });
        }
        Ok(Some(crate::types::LinkPreview {
            title: page.title,
            deleted: false,
            lines,
            total_blocks,
            backlink_count: backlink_count.max(0) as u64,
            parent_path: Vec::new(),
        }))
    }

    pub fn preview_block(
        &self,
        block_id: Id,
        max_lines: usize,
    ) -> Result<Option<crate::types::LinkPreview>> {
        let Some(block) = self.get_block(block_id)? else {
            return Ok(None);
        };
        if block.deleted_at.is_some() {
            return Ok(Some(crate::types::LinkPreview {
                title: String::new(),
                deleted: true,
                lines: Vec::new(),
                total_blocks: 0,
                backlink_count: 0,
                parent_path: Vec::new(),
            }));
        }
        let page = self
            .get_page(block.page_id)?
            .ok_or(Error::NotFound(block.page_id))?;
        let visible = self.visible_from(block.page_id, Some(block_id))?;
        let total_blocks = visible.len() as u64;
        let mut title_cache: HashMap<Id, Option<derive::PageLookup>> = HashMap::new();
        let mut lines = Vec::new();
        for item in visible.iter().take(max_lines.max(1)) {
            lines.push(crate::types::PreviewLine {
                depth: item.depth,
                spans: derive::render_spans(&self.conn, &mut title_cache, &item.block.content)?,
            });
        }
        let crumbs = self.block_breadcrumb(block_id)?;
        let parent_path: Vec<String> = crumbs
            .iter()
            .skip(1)
            .take(crumbs.len().saturating_sub(2))
            .map(|c| c.label.clone())
            .collect();
        Ok(Some(crate::types::LinkPreview {
            title: page.title,
            deleted: false,
            lines,
            total_blocks,
            backlink_count: 0,
            parent_path,
        }))
    }

    pub fn search_context(
        &self,
        block_id: Id,
        before: usize,
        after: usize,
    ) -> Result<Option<crate::types::BlockContext>> {
        let Some(block) = self.get_block(block_id)? else {
            return Ok(None);
        };
        if block.deleted_at.is_some() {
            return Ok(None);
        }
        let page = self
            .get_page(block.page_id)?
            .ok_or(Error::NotFound(block.page_id))?;
        if page.deleted_at.is_some() {
            return Ok(None);
        }
        let all = self.walk_tree(block.page_id, None, true)?;
        let Some(target) = all.iter().position(|v| v.block.id == block_id) else {
            return Ok(None);
        };
        let start = target.saturating_sub(before);
        let end = target
            .saturating_add(after)
            .saturating_add(1)
            .min(all.len());
        let window = &all[start..end];
        let base_depth = window.iter().map(|v| v.depth).min().unwrap_or(0);
        let mut title_cache: HashMap<Id, Option<derive::PageLookup>> = HashMap::new();
        let mut lines = Vec::with_capacity(window.len());
        for item in window {
            lines.push(crate::types::ContextLine {
                depth: item.depth - base_depth,
                spans: derive::render_spans(&self.conn, &mut title_cache, &item.block.content)?,
                is_target: item.block.id == block_id,
            });
        }
        let crumbs = self.block_breadcrumb(block_id)?;
        let parents = crumbs
            .iter()
            .skip(1)
            .take(crumbs.len().saturating_sub(2))
            .map(|c| c.label.clone())
            .collect();
        Ok(Some(crate::types::BlockContext {
            page_id: page.id,
            page_title: page.title,
            journal_day: page.journal_day,
            crumbs: parents,
            lines,
            updated_at: block.updated_at,
        }))
    }

    pub fn unlinked_references(
        &self,
        page_id: Id,
        limit: usize,
    ) -> Result<Vec<crate::types::UnlinkedRef>> {
        let Some(page) = self.get_page(page_id)? else {
            return Ok(Vec::new());
        };
        if page.deleted_at.is_some() {
            return Ok(Vec::new());
        }
        derive::query_unlinked_references(&self.conn, page_id, &page.title, limit)
    }

    pub(crate) fn visible_blocks(&self, page_id: Id) -> Result<Vec<VisibleBlock>> {
        self.visible_from(page_id, None)
    }

    fn visible_from(&self, page_id: Id, root: Option<Id>) -> Result<Vec<VisibleBlock>> {
        self.walk_tree(page_id, root, false)
    }

    pub(crate) fn walk_tree(
        &self,
        page_id: Id,
        root: Option<Id>,
        include_collapsed: bool,
    ) -> Result<Vec<VisibleBlock>> {
        let live_blocks = self.list_live_blocks(page_id)?;
        let mut by_parent: HashMap<Option<Id>, Vec<&Block>> = HashMap::new();
        for block in &live_blocks {
            by_parent.entry(block.parent_id).or_default().push(block);
        }

        let mut visible = Vec::new();
        let mut stack: Vec<(&Block, u32)> = Vec::new();
        match root {
            Some(root_id) => {
                if let Some(block) = live_blocks.iter().find(|b| b.id == root_id) {
                    stack.push((block, 0));
                }
            }
            None => {
                if let Some(roots) = by_parent.get(&None) {
                    for &root in roots.iter().rev() {
                        stack.push((root, 0));
                    }
                }
            }
        }

        while let Some((block, depth)) = stack.pop() {
            let children = by_parent.get(&Some(block.id));
            visible.push(VisibleBlock {
                block: block.clone(),
                depth,
                has_children: children.is_some_and(|c| !c.is_empty()),
            });
            if (include_collapsed || !block.collapsed || root == Some(block.id))
                && let Some(kids) = children
            {
                for &child in kids.iter().rev() {
                    stack.push((child, depth + 1));
                }
            }
        }
        Ok(visible)
    }

    pub fn read_block_window(&self, root_id: Id, offset: u64, limit: u64) -> Result<PageWindow> {
        let root = self.get_block(root_id)?.ok_or(Error::NotFound(root_id))?;
        if root.deleted_at.is_some() {
            return Err(Error::DeletedEntity(root_id));
        }
        let page = self
            .get_page(root.page_id)?
            .ok_or(Error::NotFound(root.page_id))?;
        let visible = self.visible_from(root.page_id, Some(root_id))?;
        let total_visible = visible.len() as u64;
        let start = (offset as usize).min(visible.len());
        let end = start.saturating_add(limit as usize).min(visible.len());
        let mut title_cache: HashMap<Id, Option<derive::PageLookup>> = HashMap::new();
        let mut rows = Vec::with_capacity(end - start);
        let rollups = tasks::page_rollups(&self.conn, page.id)?;
        for item in &visible[start..end] {
            rows.push(self.flat_row(
                &item.block,
                Some(root_id),
                item.depth,
                item.has_children,
                rollups.get(&item.block.id).copied(),
                &mut title_cache,
            )?);
        }
        Ok(PageWindow {
            page,
            total_visible,
            offset: start as u64,
            rows,
        })
    }

    pub fn block_breadcrumb(&self, block_id: Id) -> Result<Vec<Crumb>> {
        let block = self.get_block(block_id)?.ok_or(Error::NotFound(block_id))?;
        let page = self
            .get_page(block.page_id)?
            .ok_or(Error::NotFound(block.page_id))?;
        let mut chain = Vec::new();
        let mut current = Some(block);
        while let Some(b) = current {
            chain.push(Crumb {
                block_id: Some(b.id),
                label: crate::snippet::crumb(&self.render_content(&b.content)?),
            });
            current = match b.parent_id {
                Some(parent) => self.get_block(parent)?,
                None => None,
            };
        }
        chain.push(Crumb {
            block_id: None,
            label: page.title,
        });
        chain.reverse();
        Ok(chain)
    }

    pub fn visible_index(&self, block_id: Id) -> Result<Option<u64>> {
        let block = self.get_block(block_id)?.ok_or(Error::NotFound(block_id))?;
        Ok(self
            .visible_blocks(block.page_id)?
            .iter()
            .position(|v| v.block.id == block_id)
            .map(|i| i as u64))
    }

    pub fn suggest_pages(&self, query: &str, limit: usize) -> Result<Vec<Page>> {
        let trimmed = query.trim();
        let mut out: Vec<Page> = Vec::new();
        if trimmed.is_empty() {
            let mut stmt = self.conn.prepare_cached(
                "SELECT id, title, title_lower, journal_day, document_mode,
                        created_at, updated_at, created_by, updated_by, deleted_at, version, favorite, tracked, default_tag, show_linked_refs, show_unlinked_refs
                 FROM pages WHERE deleted_at IS NULL
                 ORDER BY updated_at DESC, title_lower LIMIT ?1",
            )?;
            for row in stmt.query_map(params![limit as i64], row_to_page)? {
                out.push(row?);
            }
            return Ok(out);
        }
        let lower = trimmed.to_lowercase();
        let upper = format!("{lower}\u{10FFFF}");
        let mut stmt = self.conn.prepare_cached(
            "SELECT id, title, title_lower, journal_day, document_mode,
                    created_at, updated_at, created_by, updated_by, deleted_at, version, favorite, tracked, default_tag, show_linked_refs, show_unlinked_refs
             FROM pages
             WHERE deleted_at IS NULL AND title_lower >= ?1 AND title_lower <= ?2
             ORDER BY title_lower LIMIT ?3",
        )?;
        for row in stmt.query_map(params![lower, upper, limit as i64], row_to_page)? {
            out.push(row?);
        }
        if out.len() < limit && trimmed.chars().count() >= 3 {
            for hit in self.search(trimmed, limit)? {
                if let SearchHit::Page { page_id, .. } = hit
                    && !out.iter().any(|p| p.id == page_id)
                    && let Some(page) = self.get_page(page_id)?
                {
                    out.push(page);
                }
            }
        }
        out.truncate(limit);
        Ok(out)
    }

    pub fn journal_page(&self, date: Option<&str>) -> Result<Option<Page>> {
        let (journal_day, title) = resolve_journal_date(date)?;
        match self.get_page_by_journal_day(journal_day)? {
            Some(page) => Ok(Some(page)),
            None => self.get_page_by_title(&title),
        }
    }

    pub fn data_version(&self) -> Result<i64> {
        self.conn
            .query_row("PRAGMA data_version", [], |row| row.get(0))
            .map_err(Error::from)
    }

    pub fn latest_txn_seq(&self) -> Result<i64> {
        self.conn
            .query_row("SELECT COALESCE(MAX(seq), 0) FROM txns", [], |row| {
                row.get(0)
            })
            .map_err(Error::from)
    }

    pub fn change_cursor(&self) -> Result<crate::changes::ChangeCursor> {
        crate::changes::change_cursor(&self.conn)
    }

    pub fn changes_after(
        &self,
        cursor: crate::changes::ChangeCursor,
    ) -> Result<crate::changes::GraphChanges> {
        crate::changes::changes_after(&self.conn, cursor)
    }

    pub fn block_rows(&self, ids: &[Id]) -> Result<Vec<FlatBlockRow>> {
        self.block_rows_from(ids, None)
    }

    pub fn block_rows_from(&self, ids: &[Id], root_id: Option<Id>) -> Result<Vec<FlatBlockRow>> {
        let mut rows = Vec::with_capacity(ids.len());
        for &id in ids {
            if let Some(row) = self.block_row_from(id, root_id)? {
                rows.push(row);
            }
        }
        Ok(rows)
    }

    pub fn changes_since(&self, after_seq: i64, limit: usize) -> Result<ChangeFeed> {
        let data_version = self.data_version()?;
        let latest_seq = self.latest_txn_seq()?;
        let mut stmt = self.conn.prepare_cached(
            "SELECT seq, id, ts, origin, actor, session, summary, undoes
             FROM txns
             WHERE seq > ?1
             ORDER BY seq ASC
             LIMIT ?2",
        )?;
        let rows = stmt.query_map(params![after_seq, limit as i64], |row| {
            let seq: i64 = row.get(0)?;
            let txn = row_to_txn_offset(row, 1)?;
            Ok((seq, txn))
        })?;

        let mut entries = Vec::new();
        let mut touched_stmt = self
            .conn
            .prepare_cached("SELECT block_id FROM txn_blocks WHERE txn_id = ?1")?;

        for row in rows {
            let (seq, txn) = row?;
            let touched_ids = collect_ids(
                touched_stmt.query_map(params![txn.id.as_bytes().as_slice()], |r| {
                    r.get::<_, Vec<u8>>(0)
                })?,
            )?;
            entries.push(ChangeEntry {
                seq,
                txn_id: txn.id,
                ts: txn.ts,
                origin: txn.origin,
                actor: txn.actor,
                summary: txn.summary,
                undoes: txn.undoes,
                touched_ids,
            });
        }

        Ok(ChangeFeed {
            data_version,
            latest_seq,
            entries,
        })
    }

    pub fn undo_last(&mut self, meta: &TxMeta, force: bool) -> Result<Option<ApplyResult>> {
        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let local_device = crate::sync::local_device_id(&tx)?;
        let Some(newest) = latest_undoable_edit(&tx, &meta.actor, local_device)? else {
            return Ok(None);
        };
        let targets = undo_step_members(&tx, newest, &meta.actor, local_device)?;
        let result = undo_step_in_tx(&tx, &targets, meta, force)?;
        tx.commit()?;
        Ok(Some(result))
    }

    pub fn redo_last(&mut self, meta: &TxMeta, force: bool) -> Result<Option<ApplyResult>> {
        let tx = self
            .conn
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let local_device = crate::sync::local_device_id(&tx)?;
        let Some(newest) = latest_redoable_undo(&tx, &meta.actor, local_device)? else {
            return Ok(None);
        };
        let targets = undo_step_members(&tx, newest, &meta.actor, local_device)?;
        let result = undo_step_in_tx(&tx, &targets, meta, force)?;
        tx.commit()?;
        Ok(Some(result))
    }

    pub fn check_invariants(&self) -> Result<()> {
        verify_invariants_conn(&self.conn)?;
        verify_id_rev(&self.conn)?;
        derive::verify_derived_invariants(&self.conn)
    }
}

fn verify_id_rev(conn: &Connection) -> Result<()> {
    for table in ["pages", "blocks", "txns"] {
        let mut stmt = conn.prepare(&format!("SELECT id, id_rev FROM {table}"))?;
        for row in stmt.query_map([], |r| {
            Ok((r.get::<_, Vec<u8>>(0)?, r.get::<_, String>(1)?))
        })? {
            let (bytes, id_rev) = row?;
            let id = Id::from_slice(&bytes)
                .ok_or_else(|| Error::InvariantViolation(format!("invalid id bytes in {table}")))?;
            if id.reversed_hex() != id_rev {
                return Err(Error::InvariantViolation(format!(
                    "{table}.id_rev does not match id {id}"
                )));
            }
        }
    }
    Ok(())
}

pub(crate) fn known_links(conn: &Connection, block_ids: &[Id]) -> Result<HashMap<String, Id>> {
    let mut stmt = conn.prepare_cached(
        "SELECT DISTINCT p.title_lower, p.id FROM refs r
         JOIN pages p ON p.id = r.target
         WHERE r.src_block = ?1",
    )?;
    let mut known = HashMap::new();
    for &block_id in block_ids {
        let rows = stmt.query_map(params![block_id.as_bytes().as_slice()], |r| {
            Ok((r.get::<_, String>(0)?, r.get::<_, Vec<u8>>(1)?))
        })?;
        for row in rows {
            let (title_lower, id_bytes) = row?;
            if let Some(id) = Id::from_slice(&id_bytes) {
                known.entry(title_lower).or_insert(id);
            }
        }
    }
    Ok(known)
}

fn canonicalize_content_in_tx(
    tx: &Transaction<'_>,
    content: &str,
    meta: &TxMeta,
    now: i64,
    known: &HashMap<String, Id>,
    applied_content: &mut Vec<AppliedOp>,
    all_touched: &mut BTreeSet<Id>,
) -> Result<String> {
    parser::rewrite_page_refs(content, |title| {
        let lower = title.to_lowercase();
        if let Some(&id) = known.get(&lower) {
            return Ok(id);
        }
        let existing: Option<Vec<u8>> = tx
            .query_row(
                "SELECT id FROM pages WHERE title_lower = ?1 AND deleted_at IS NULL",
                params![lower],
                |row| row.get(0),
            )
            .optional()?;
        if let Some(bytes) = existing {
            return Id::from_slice(&bytes)
                .ok_or_else(|| Error::InvariantViolation("invalid page id bytes".to_string()));
        }
        let new_id = Id::new();
        let create_op = Op::CreatePage {
            id: new_id,
            title: title.to_string(),
            journal_day: None,
            document_mode: false,
        };
        let applied = apply_single_op(tx, &create_op, meta, now)?;
        all_touched.extend(applied.touched.iter().copied());
        applied_content.push(applied);
        Ok(new_id)
    })
}

fn apply_in_tx(
    tx: &Transaction<'_>,
    ops: &[Op],
    meta: &TxMeta,
    undoes: Option<Id>,
) -> Result<ApplyResult> {
    let now = now_millis();
    let mut applied_content = Vec::new();
    let mut all_touched = BTreeSet::new();
    let mut renamed_pages = BTreeSet::new();

    for op in ops {
        let resolved_op = match op {
            Op::InsertBlock {
                id,
                page_id,
                parent_id,
                order_key,
                content,
            } => {
                let canonical = canonicalize_content_in_tx(
                    tx,
                    content,
                    meta,
                    now,
                    &HashMap::new(),
                    &mut applied_content,
                    &mut all_touched,
                )?;
                Op::InsertBlock {
                    id: *id,
                    page_id: *page_id,
                    parent_id: *parent_id,
                    order_key: order_key.clone(),
                    content: canonical,
                }
            }
            Op::UpdateBlock {
                id,
                content,
                expected_version,
            } => {
                let canonical = canonicalize_content_in_tx(
                    tx,
                    content,
                    meta,
                    now,
                    &known_links(tx, &[*id])?,
                    &mut applied_content,
                    &mut all_touched,
                )?;
                Op::UpdateBlock {
                    id: *id,
                    content: canonical,
                    expected_version: *expected_version,
                }
            }
            other => other.clone(),
        };

        let applied = apply_single_op(tx, &resolved_op, meta, now)?;
        if resolved_op.is_view_state() {
            record_view_change(tx, &resolved_op, meta, now)?;
        } else {
            if let Op::RenamePage { id, .. } = &resolved_op {
                renamed_pages.insert(*id);
            }
            all_touched.extend(applied.touched.iter().copied());
            applied_content.push(applied);
        }
    }

    derive::sync_derived_in_tx(tx, &all_touched, &renamed_pages)?;
    verify_touched_invariants(tx, &all_touched)?;

    if applied_content.is_empty() {
        return Ok(ApplyResult {
            txn_id: None,
            applied_ops: Vec::new(),
            inverse_ops: Vec::new(),
        });
    }

    let applied_ops: Vec<Op> = applied_content
        .iter()
        .map(|item| item.forward.clone())
        .collect();

    let txn_id = Id::new();
    let txn_id_rev = txn_id.reversed_hex();
    let local_device = crate::sync::local_device_id(tx)?;
    tx.execute(
        "INSERT INTO txns (id, id_rev, ts, origin, actor, session, summary, undoes, undo_group, device_id)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
        params![
            txn_id.as_bytes().as_slice(),
            txn_id_rev,
            now,
            meta.origin.as_str(),
            meta.actor,
            meta.session,
            meta.summary,
            undoes.map(|id| id.as_bytes().to_vec()),
            meta.undo_group,
            local_device.map(|id| id.as_bytes().to_vec()),
        ],
    )?;

    for (seq, item) in applied_content.iter().enumerate() {
        tx.execute(
            "INSERT INTO ops (txn_id, seq, forward, inverse)
             VALUES (?1, ?2, ?3, ?4)",
            params![
                txn_id.as_bytes().as_slice(),
                seq as i64,
                serde_json::to_string(&item.forward)?,
                serde_json::to_string(&item.inverse)?,
            ],
        )?;
    }

    for entity_id in &all_touched {
        tx.execute(
            "INSERT INTO txn_blocks (txn_id, block_id) VALUES (?1, ?2)",
            params![
                txn_id.as_bytes().as_slice(),
                entity_id.as_bytes().as_slice(),
            ],
        )?;
    }

    let inverse_ops = applied_content
        .iter()
        .rev()
        .flat_map(|item| item.inverse.iter().cloned())
        .collect();

    Ok(ApplyResult {
        txn_id: Some(txn_id),
        applied_ops,
        inverse_ops,
    })
}

fn undo_in_tx(tx: &Transaction<'_>, txn_id: Id, meta: &TxMeta, force: bool) -> Result<ApplyResult> {
    let (target_seq, target_txn, target_device) = fetch_txn_with_seq_and_device(tx, txn_id)?;
    if txn_is_undone(tx, txn_id)? {
        return Err(Error::AlreadyUndone(txn_id));
    }
    if !force {
        let local_device = crate::sync::local_device_id(tx)?;
        ensure_no_later_foreign_edits(
            tx,
            txn_id,
            target_seq,
            &target_txn.actor,
            target_device,
            local_device,
        )?;
    }

    let inverse_ops: Vec<Op> = fetch_txn_ops(tx, txn_id)?
        .into_iter()
        .rev()
        .flat_map(|record| record.inverse)
        .collect();

    let undo_meta = TxMeta {
        origin: Origin::Undo,
        actor: meta.actor.clone(),
        session: meta.session.clone(),
        summary: if meta.summary.is_empty() {
            format!("undo {txn_id}")
        } else {
            meta.summary.clone()
        },
        undo_group: meta.undo_group.clone(),
    };

    apply_in_tx(tx, &inverse_ops, &undo_meta, Some(txn_id))
        .map_err(|err| as_undo_conflict(txn_id, err))
}

fn undo_step_members(
    conn: &Connection,
    newest: Id,
    actor: &str,
    local_device: Option<Id>,
) -> Result<Vec<Id>> {
    let group: Option<String> = conn
        .prepare_cached("SELECT undo_group FROM txns WHERE id = ?1")?
        .query_row(params![newest.as_bytes().as_slice()], |r| r.get(0))?;
    let Some(group) = group else {
        return Ok(vec![newest]);
    };
    let ids = match local_device {
        Some(dev) => {
            let mut stmt = conn.prepare_cached(
                "SELECT id FROM txns
                 WHERE actor = ?1 AND undo_group = ?2
                   AND (device_id IS NULL OR device_id = ?3)
                 ORDER BY seq DESC",
            )?;
            collect_ids(
                stmt.query_map(params![actor, group, dev.as_bytes().as_slice()], |r| {
                    r.get::<_, Vec<u8>>(0)
                })?,
            )?
        }
        None => {
            let mut stmt = conn.prepare_cached(
                "SELECT id FROM txns
                 WHERE actor = ?1 AND undo_group = ?2 AND device_id IS NULL
                 ORDER BY seq DESC",
            )?;
            collect_ids(stmt.query_map(params![actor, group], |r| r.get::<_, Vec<u8>>(0))?)?
        }
    };
    let mut members = Vec::new();
    for id in ids {
        if !txn_is_undone(conn, id)? {
            members.push(id);
        }
    }
    Ok(members)
}

fn undo_step_in_tx(
    tx: &Transaction<'_>,
    targets: &[Id],
    meta: &TxMeta,
    force: bool,
) -> Result<ApplyResult> {
    let step_meta = TxMeta {
        undo_group: Some(Id::new().to_string()),
        ..meta.clone()
    };
    let mut combined = ApplyResult {
        txn_id: None,
        applied_ops: Vec::new(),
        inverse_ops: Vec::new(),
    };
    for &target in targets {
        let result = undo_in_tx(tx, target, &step_meta, force)?;
        combined.txn_id = result.txn_id.or(combined.txn_id);
        combined.applied_ops.extend(result.applied_ops);
        combined.inverse_ops.extend(result.inverse_ops);
    }
    Ok(combined)
}

fn latest_undoable_edit(
    conn: &Connection,
    actor: &str,
    local_device: Option<Id>,
) -> Result<Option<Id>> {
    let ids = match local_device {
        Some(dev) => {
            let mut stmt = conn.prepare_cached(
                "SELECT id FROM txns
                 WHERE actor = ?1 AND origin != 'undo'
                   AND (device_id IS NULL OR device_id = ?2)
                 ORDER BY seq DESC",
            )?;
            collect_ids(
                stmt.query_map(params![actor, dev.as_bytes().as_slice()], |r| {
                    r.get::<_, Vec<u8>>(0)
                })?,
            )?
        }
        None => {
            let mut stmt = conn.prepare_cached(
                "SELECT id FROM txns
                 WHERE actor = ?1 AND origin != 'undo' AND device_id IS NULL
                 ORDER BY seq DESC",
            )?;
            collect_ids(stmt.query_map(params![actor], |r| r.get::<_, Vec<u8>>(0))?)?
        }
    };
    for id in ids {
        if !txn_is_undone(conn, id)? {
            return Ok(Some(id));
        }
    }
    Ok(None)
}

fn latest_redoable_undo(
    conn: &Connection,
    actor: &str,
    local_device: Option<Id>,
) -> Result<Option<Id>> {
    let last_edit_seq: i64 = match local_device {
        Some(dev) => conn.query_row(
            "SELECT COALESCE(MAX(seq), 0) FROM txns
             WHERE actor = ?1 AND origin != 'undo'
               AND (device_id IS NULL OR device_id = ?2)",
            params![actor, dev.as_bytes().as_slice()],
            |r| r.get(0),
        )?,
        None => conn.query_row(
            "SELECT COALESCE(MAX(seq), 0) FROM txns
             WHERE actor = ?1 AND origin != 'undo' AND device_id IS NULL",
            params![actor],
            |r| r.get(0),
        )?,
    };
    let ids = match local_device {
        Some(dev) => {
            let mut stmt = conn.prepare_cached(
                "SELECT u.id FROM txns u
                 JOIN txns target ON target.id = u.undoes
                 WHERE u.actor = ?1
                   AND u.origin = 'undo'
                   AND target.origin != 'undo'
                   AND u.seq > ?2
                   AND (u.device_id IS NULL OR u.device_id = ?3)
                 ORDER BY u.seq DESC",
            )?;
            collect_ids(stmt.query_map(
                params![actor, last_edit_seq, dev.as_bytes().as_slice()],
                |r| r.get::<_, Vec<u8>>(0),
            )?)?
        }
        None => {
            let mut stmt = conn.prepare_cached(
                "SELECT u.id FROM txns u
                 JOIN txns target ON target.id = u.undoes
                 WHERE u.actor = ?1
                   AND u.origin = 'undo'
                   AND target.origin != 'undo'
                   AND u.seq > ?2
                   AND u.device_id IS NULL
                 ORDER BY u.seq DESC",
            )?;
            collect_ids(stmt.query_map(params![actor, last_edit_seq], |r| r.get::<_, Vec<u8>>(0))?)?
        }
    };
    for id in ids {
        if !txn_is_undone(conn, id)? {
            return Ok(Some(id));
        }
    }
    Ok(None)
}

fn as_undo_conflict(txn_id: Id, err: Error) -> Error {
    match err {
        Error::PageTitleExists { id, title } => Error::UndoConflict {
            txn_id,
            entity_id: id,
            reason: format!("page title already in use: {title}"),
        },
        Error::JournalDayExists { id, journal_day } => Error::UndoConflict {
            txn_id,
            entity_id: id,
            reason: format!("journal day already in use: {journal_day}"),
        },
        other => other,
    }
}

fn fetch_txn_with_seq_and_device(
    conn: &Connection,
    txn_id: Id,
) -> Result<(i64, TxnRecord, Option<Id>)> {
    let row = conn
        .query_row(
            "SELECT seq, id, ts, origin, actor, session, summary, undoes, device_id
             FROM txns WHERE id = ?1",
            params![txn_id.as_bytes().as_slice()],
            |row| {
                let seq: i64 = row.get(0)?;
                let txn = row_to_txn_offset(row, 1)?;
                let dev_bytes: Option<Vec<u8>> = row.get(8)?;
                Ok((seq, txn, dev_bytes))
            },
        )
        .optional()?
        .ok_or(Error::TxnNotFound(txn_id))?;
    let device_id = row
        .2
        .map(|b| {
            Id::from_slice(&b)
                .ok_or_else(|| Error::InvariantViolation("invalid device_id in txns".to_string()))
        })
        .transpose()?;
    Ok((row.0, row.1, device_id))
}

fn fetch_txn_ops(conn: &Connection, txn_id: Id) -> Result<Vec<OpRecord>> {
    let mut stmt = conn.prepare(
        "SELECT seq, forward, inverse
         FROM ops WHERE txn_id = ?1 ORDER BY seq ASC",
    )?;
    let rows = stmt.query_map(params![txn_id.as_bytes().as_slice()], |row| {
        Ok((
            row.get::<_, i64>(0)?,
            row.get::<_, String>(1)?,
            row.get::<_, String>(2)?,
        ))
    })?;

    let mut out = Vec::new();
    for row in rows {
        let (seq, forward, inverse) = row?;
        out.push(OpRecord {
            txn_id,
            seq,
            forward: serde_json::from_str(&forward)?,
            inverse: serde_json::from_str(&inverse)?,
        });
    }
    Ok(out)
}

fn txn_is_undone(conn: &Connection, txn_id: Id) -> Result<bool> {
    let mut stmt = conn.prepare("SELECT id FROM txns WHERE undoes = ?1")?;
    let undoers = stmt
        .query_map(params![txn_id.as_bytes().as_slice()], |row| {
            row.get::<_, Vec<u8>>(0)
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    for bytes in undoers {
        let undoer = Id::from_slice(&bytes)
            .ok_or_else(|| Error::InvariantViolation("invalid txn id bytes".to_string()))?;
        if !txn_is_undone(conn, undoer)? {
            return Ok(true);
        }
    }
    Ok(false)
}

fn ensure_no_later_foreign_edits(
    conn: &Connection,
    txn_id: Id,
    target_seq: i64,
    original_actor: &str,
    original_device: Option<Id>,
    local_device: Option<Id>,
) -> Result<()> {
    let orig_effective_device = original_device.or(local_device);
    let mut stmt = conn.prepare(
        "SELECT tb_later.block_id, t_later.actor, t_later.device_id
         FROM txn_blocks tb_orig
         JOIN txn_blocks tb_later ON tb_orig.block_id = tb_later.block_id
         JOIN txns t_later ON tb_later.txn_id = t_later.id
         WHERE tb_orig.txn_id = ?1
           AND t_later.seq > ?2
         ORDER BY t_later.seq ASC",
    )?;
    let rows = stmt.query_map(params![txn_id.as_bytes().as_slice(), target_seq], |row| {
        Ok((
            row.get::<_, Vec<u8>>(0)?,
            row.get::<_, String>(1)?,
            row.get::<_, Option<Vec<u8>>>(2)?,
        ))
    })?;

    for row in rows {
        let (entity_bytes, other_actor, other_dev_bytes) = row?;
        let other_device = other_dev_bytes
            .map(|b| {
                Id::from_slice(&b).ok_or_else(|| {
                    Error::InvariantViolation("invalid device_id in txns".to_string())
                })
            })
            .transpose()?;
        let later_effective_device = other_device.or(local_device);
        let actor_differs = other_actor != original_actor;
        let device_differs = later_effective_device != orig_effective_device;
        if actor_differs || device_differs {
            let entity_id = Id::from_slice(&entity_bytes).ok_or_else(|| {
                Error::InvariantViolation("invalid entity id in txn_blocks".to_string())
            })?;
            let reason = if device_differs && !actor_differs {
                format!("modified later on another device by actor {other_actor}")
            } else {
                format!("modified later by actor {other_actor}")
            };
            return Err(Error::UndoConflict {
                txn_id,
                entity_id,
                reason,
            });
        }
    }

    Ok(())
}

fn record_view_change(tx: &Transaction<'_>, op: &Op, meta: &TxMeta, now: i64) -> Result<()> {
    let view_id = Id::new();
    let local_device = crate::sync::local_device_id(tx)?;
    tx.prepare_cached(
        "INSERT INTO view_log (ts, actor, op, id, device_id) VALUES (?1, ?2, ?3, ?4, ?5)",
    )?
    .execute(params![
        now,
        meta.actor,
        serde_json::to_string(op)?,
        view_id.as_bytes().as_slice(),
        local_device.map(|id| id.as_bytes().to_vec()),
    ])?;
    Ok(())
}

fn apply_single_op(tx: &Transaction<'_>, op: &Op, meta: &TxMeta, now: i64) -> Result<AppliedOp> {
    apply_single_op_with_mode(tx, op, meta, now, ApplyMode::Local)
}

pub(crate) fn apply_single_op_with_mode(
    tx: &Connection,
    op: &Op,
    meta: &TxMeta,
    now: i64,
    mode: ApplyMode,
) -> Result<AppliedOp> {
    match op {
        Op::CreatePage {
            id,
            title,
            journal_day,
            document_mode,
        } => {
            if fetch_page(tx, *id)?.is_some() {
                return Err(Error::AlreadyExists(*id));
            }
            let title_lower = title.to_lowercase();
            ensure_page_title_available(tx, *id, &title_lower, None, title)?;
            if let Some(day) = journal_day {
                if *document_mode {
                    return Err(Error::JournalCannotBeDocument(*id));
                }
                ensure_journal_day_available(tx, *id, *day, None)?;
            }

            let id_rev = id.reversed_hex();
            tx.prepare_cached(
                "INSERT INTO pages (
                    id, id_rev, title, title_lower, journal_day, document_mode,
                    created_at, updated_at, created_by, updated_by, deleted_at, version
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, NULL, 1)",
            )?
            .execute(params![
                id.as_bytes().as_slice(),
                id_rev,
                title,
                title_lower,
                journal_day,
                i64::from(*document_mode),
                now,
                now,
                meta.actor,
                meta.actor,
            ])?;

            Ok(AppliedOp {
                forward: op.clone(),
                inverse: vec![Op::DeletePage {
                    id: *id,
                    expected_version: None,
                }],
                touched: vec![*id],
            })
        }

        Op::RenamePage {
            id,
            title,
            expected_version,
        } => {
            let page = require_live_page(tx, *id)?;
            check_version(*id, *expected_version, page.version)?;

            let title_lower = title.to_lowercase();
            ensure_page_title_available(tx, *id, &title_lower, Some(*id), title)?;

            tx.prepare_cached(
                "UPDATE pages
                 SET title = ?1, title_lower = ?2, updated_at = ?3, updated_by = ?4, version = version + 1
                 WHERE id = ?5",
            )?
            .execute(params![
                title,
                title_lower,
                now,
                meta.actor,
                id.as_bytes().as_slice()
            ])?;

            Ok(AppliedOp {
                forward: op.clone(),
                inverse: vec![Op::RenamePage {
                    id: *id,
                    title: page.title,
                    expected_version: None,
                }],
                touched: vec![*id],
            })
        }

        Op::DeletePage {
            id,
            expected_version,
        } => {
            let page = require_live_page(tx, *id)?;
            check_version(*id, *expected_version, page.version)?;

            let live_blocks = collect_page_live_blocks_top_down(tx, *id)?;

            tx.prepare_cached(
                "UPDATE pages
                 SET deleted_at = ?1, updated_at = ?1, updated_by = ?2, version = version + 1
                 WHERE id = ?3",
            )?
            .execute(params![now, meta.actor, id.as_bytes().as_slice()])?;

            let mut inverse = Vec::with_capacity(2 + live_blocks.len());
            inverse.push(Op::RestorePage { id: *id });
            if page.default_tag {
                tx.prepare_cached("UPDATE pages SET default_tag = 0 WHERE id = ?1")?
                    .execute(params![id.as_bytes().as_slice()])?;
                inverse.push(Op::SetPageDefaultTag {
                    id: *id,
                    is_default: true,
                });
            }

            let mut touched = Vec::with_capacity(1 + live_blocks.len());
            touched.push(*id);

            for block_id in live_blocks {
                tx.prepare_cached(
                    "UPDATE blocks
                     SET deleted_at = ?1, updated_at = ?1, updated_by = ?2, version = version + 1
                     WHERE id = ?3",
                )?
                .execute(params![
                    now,
                    meta.actor,
                    block_id.as_bytes().as_slice()
                ])?;
                inverse.push(Op::RestoreBlock { id: block_id });
                touched.push(block_id);
            }

            Ok(AppliedOp {
                forward: op.clone(),
                inverse,
                touched,
            })
        }

        Op::RestorePage { id } => {
            let page = fetch_page(tx, *id)?.ok_or(Error::NotFound(*id))?;
            if page.deleted_at.is_none() {
                return Err(Error::AlreadyExists(*id));
            }
            ensure_page_title_available(tx, *id, &page.title_lower, Some(*id), &page.title)?;
            if let Some(day) = page.journal_day {
                ensure_journal_day_available(tx, *id, day, Some(*id))?;
            }

            tx.prepare_cached(
                "UPDATE pages
                 SET deleted_at = NULL, updated_at = ?1, updated_by = ?2, version = version + 1
                 WHERE id = ?3",
            )?
            .execute(params![now, meta.actor, id.as_bytes().as_slice()])?;

            Ok(AppliedOp {
                forward: op.clone(),
                inverse: vec![Op::DeletePage {
                    id: *id,
                    expected_version: None,
                }],
                touched: vec![*id],
            })
        }

        Op::InsertBlock {
            id,
            page_id,
            parent_id,
            order_key,
            content,
        } => {
            if fetch_block(tx, *id)?.is_some() {
                return Err(Error::AlreadyExists(*id));
            }
            require_live_page(tx, *page_id)?;
            if let Some(pid) = parent_id {
                let parent = require_live_block(tx, *pid)?;
                if parent.page_id != *page_id {
                    return Err(Error::ParentPageMismatch {
                        parent_id: *pid,
                        page_id: *page_id,
                    });
                }
            }

            let id_rev = id.reversed_hex();
            tx.prepare_cached(
                "INSERT INTO blocks (
                    id, id_rev, page_id, parent_id, order_key, content, collapsed,
                    created_at, updated_at, created_by, updated_by, deleted_at, version
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, 0, ?7, ?8, ?9, ?10, NULL, 1)",
            )?
            .execute(params![
                id.as_bytes().as_slice(),
                id_rev,
                page_id.as_bytes().as_slice(),
                parent_id.as_ref().map(|p| p.as_bytes().as_slice()),
                order_key,
                content,
                now,
                now,
                meta.actor,
                meta.actor,
            ])?;

            Ok(AppliedOp {
                forward: op.clone(),
                inverse: vec![Op::DeleteBlock {
                    id: *id,
                    expected_version: None,
                }],
                touched: vec![*id],
            })
        }

        Op::UpdateBlock {
            id,
            content,
            expected_version,
        } => {
            let block = require_live_block(tx, *id)?;
            check_version(*id, *expected_version, block.version)?;

            tx.prepare_cached(
                "UPDATE blocks
                 SET content = ?1, updated_at = ?2, updated_by = ?3, version = version + 1
                 WHERE id = ?4",
            )?
            .execute(params![content, now, meta.actor, id.as_bytes().as_slice()])?;

            Ok(AppliedOp {
                forward: op.clone(),
                inverse: vec![Op::UpdateBlock {
                    id: *id,
                    content: block.content,
                    expected_version: None,
                }],
                touched: vec![*id],
            })
        }

        Op::MoveBlock {
            id,
            page_id,
            parent_id,
            order_key,
            expected_version,
        } => {
            let block = require_live_block(tx, *id)?;
            check_version(*id, *expected_version, block.version)?;
            require_live_page(tx, *page_id)?;

            if let Some(pid) = parent_id {
                if *pid == *id {
                    return Err(Error::CycleDetected(*id));
                }
                let parent = require_live_block(tx, *pid)?;
                if parent.page_id != *page_id {
                    return Err(Error::ParentPageMismatch {
                        parent_id: *pid,
                        page_id: *page_id,
                    });
                }
                ensure_not_ancestor(tx, *id, *pid)?;
            }

            tx.prepare_cached(
                "UPDATE blocks
                 SET page_id = ?1, parent_id = ?2, order_key = ?3,
                     updated_at = ?4, updated_by = ?5, version = version + 1
                 WHERE id = ?6",
            )?
            .execute(params![
                page_id.as_bytes().as_slice(),
                parent_id.as_ref().map(|p| p.as_bytes().as_slice()),
                order_key,
                now,
                meta.actor,
                id.as_bytes().as_slice(),
            ])?;

            let mut touched = vec![*id];
            if *page_id != block.page_id {
                let descendants = collect_all_descendants(tx, *id)?;
                for desc_id in descendants {
                    tx.prepare_cached(
                        "UPDATE blocks
                         SET page_id = ?1, updated_at = ?2, updated_by = ?3, version = version + 1
                         WHERE id = ?4",
                    )?
                    .execute(params![
                        page_id.as_bytes().as_slice(),
                        now,
                        meta.actor,
                        desc_id.as_bytes().as_slice(),
                    ])?;
                    touched.push(desc_id);
                }
            }

            Ok(AppliedOp {
                forward: op.clone(),
                inverse: vec![Op::MoveBlock {
                    id: *id,
                    page_id: block.page_id,
                    parent_id: block.parent_id,
                    order_key: block.order_key,
                    expected_version: None,
                }],
                touched,
            })
        }

        Op::DeleteBlock {
            id,
            expected_version,
        } => {
            let block = require_live_block(tx, *id)?;
            check_version(*id, *expected_version, block.version)?;

            let mut to_delete = vec![*id];
            to_delete.extend(collect_live_descendants(tx, *id)?);

            let mut inverse = Vec::with_capacity(to_delete.len());
            for bid in &to_delete {
                tx.prepare_cached(
                    "UPDATE blocks
                     SET deleted_at = ?1, updated_at = ?1, updated_by = ?2, version = version + 1
                     WHERE id = ?3",
                )?
                .execute(params![now, meta.actor, bid.as_bytes().as_slice()])?;
                inverse.push(Op::RestoreBlock { id: *bid });
            }

            Ok(AppliedOp {
                forward: op.clone(),
                inverse,
                touched: to_delete,
            })
        }

        Op::RestoreBlock { id } => {
            let block = fetch_block(tx, *id)?.ok_or(Error::NotFound(*id))?;
            if block.deleted_at.is_none() {
                return Err(Error::AlreadyExists(*id));
            }
            require_live_page(tx, block.page_id)?;
            if let Some(pid) = block.parent_id {
                let parent = require_live_block(tx, pid)?;
                if parent.page_id != block.page_id {
                    return Err(Error::ParentPageMismatch {
                        parent_id: pid,
                        page_id: block.page_id,
                    });
                }
            }

            tx.prepare_cached(
                "UPDATE blocks
                 SET deleted_at = NULL, updated_at = ?1, updated_by = ?2, version = version + 1
                 WHERE id = ?3",
            )?
            .execute(params![now, meta.actor, id.as_bytes().as_slice()])?;

            Ok(AppliedOp {
                forward: op.clone(),
                inverse: vec![Op::DeleteBlock {
                    id: *id,
                    expected_version: None,
                }],
                touched: vec![*id],
            })
        }

        Op::SetCollapsed { id, collapsed } => {
            match mode {
                ApplyMode::Local => {
                    require_live_block(tx, *id)?;
                }
                ApplyMode::Remote => {
                    fetch_block(tx, *id)?.ok_or(Error::NotFound(*id))?;
                }
            }
            tx.prepare_cached("UPDATE blocks SET collapsed = ?1 WHERE id = ?2")?
                .execute(params![i64::from(*collapsed), id.as_bytes().as_slice()])?;

            Ok(AppliedOp {
                forward: op.clone(),
                inverse: Vec::new(),
                touched: Vec::new(),
            })
        }

        Op::SetPageTracked { id, tracked } => {
            let page = require_live_page(tx, *id)?;
            if *tracked && page.journal_day.is_some() {
                return Err(Error::JournalCannotBeTag(*id));
            }
            if !*tracked && page.default_tag {
                return Err(Error::TagNotTracked(*id));
            }
            tx.prepare_cached("UPDATE pages SET tracked = ?1 WHERE id = ?2")?
                .execute(params![i64::from(*tracked), id.as_bytes().as_slice()])?;
            Ok(AppliedOp {
                forward: op.clone(),
                inverse: vec![Op::SetPageTracked {
                    id: *id,
                    tracked: page.tracked,
                }],
                touched: vec![*id],
            })
        }

        Op::SetPageDefaultTag { id, is_default } => {
            let page = if *is_default {
                require_live_page(tx, *id)?
            } else {
                fetch_page(tx, *id)?.ok_or(Error::NotFound(*id))?
            };
            if *is_default && !page.tracked {
                return Err(Error::TagNotTracked(*id));
            }
            let previous = if *is_default {
                live_default_tag_other_than(tx, *id)?
            } else {
                None
            };
            if let Some(previous) = previous {
                tx.prepare_cached("UPDATE pages SET default_tag = 0 WHERE id = ?1")?
                    .execute(params![previous.as_bytes().as_slice()])?;
            }
            tx.prepare_cached("UPDATE pages SET default_tag = ?1 WHERE id = ?2")?
                .execute(params![i64::from(*is_default), id.as_bytes().as_slice()])?;
            let mut inverse = vec![Op::SetPageDefaultTag {
                id: *id,
                is_default: page.default_tag,
            }];
            let mut touched = vec![*id];
            if let Some(previous) = previous {
                inverse.push(Op::SetPageDefaultTag {
                    id: previous,
                    is_default: true,
                });
                touched.push(previous);
            }
            Ok(AppliedOp {
                forward: op.clone(),
                inverse,
                touched,
            })
        }

        Op::SetPageDocumentMode { id, document_mode } => {
            let page = require_live_page(tx, *id)?;
            if *document_mode && page.journal_day.is_some() {
                return Err(Error::JournalCannotBeDocument(*id));
            }
            tx.prepare_cached("UPDATE pages SET document_mode = ?1 WHERE id = ?2")?
                .execute(params![i64::from(*document_mode), id.as_bytes().as_slice()])?;
            Ok(AppliedOp {
                forward: op.clone(),
                inverse: vec![Op::SetPageDocumentMode {
                    id: *id,
                    document_mode: page.document_mode,
                }],
                touched: vec![*id],
            })
        }

        Op::SetPageFavorite { id, favorite } => {
            match mode {
                ApplyMode::Local => {
                    require_live_page(tx, *id)?;
                }
                ApplyMode::Remote => {
                    fetch_page(tx, *id)?.ok_or(Error::NotFound(*id))?;
                }
            }
            tx.prepare_cached("UPDATE pages SET favorite = ?1 WHERE id = ?2")?
                .execute(params![i64::from(*favorite), id.as_bytes().as_slice()])?;

            Ok(AppliedOp {
                forward: op.clone(),
                inverse: Vec::new(),
                touched: Vec::new(),
            })
        }

        Op::SetPageShowLinkedRefs { id, show } => {
            match mode {
                ApplyMode::Local => {
                    require_live_page(tx, *id)?;
                }
                ApplyMode::Remote => {
                    fetch_page(tx, *id)?.ok_or(Error::NotFound(*id))?;
                }
            }
            tx.prepare_cached("UPDATE pages SET show_linked_refs = ?1 WHERE id = ?2")?
                .execute(params![i64::from(*show), id.as_bytes().as_slice()])?;

            Ok(AppliedOp {
                forward: op.clone(),
                inverse: Vec::new(),
                touched: Vec::new(),
            })
        }

        Op::SetPageShowUnlinkedRefs { id, show } => {
            match mode {
                ApplyMode::Local => {
                    require_live_page(tx, *id)?;
                }
                ApplyMode::Remote => {
                    fetch_page(tx, *id)?.ok_or(Error::NotFound(*id))?;
                }
            }
            tx.prepare_cached("UPDATE pages SET show_unlinked_refs = ?1 WHERE id = ?2")?
                .execute(params![i64::from(*show), id.as_bytes().as_slice()])?;

            Ok(AppliedOp {
                forward: op.clone(),
                inverse: Vec::new(),
                touched: Vec::new(),
            })
        }
    }
}

pub(crate) fn verify_touched_invariants(
    tx: &Transaction<'_>,
    touched: &BTreeSet<Id>,
) -> Result<()> {
    verify_tag_flags(tx)?;
    let mut verified_live_pages: HashSet<Id> = HashSet::new();
    for &entity_id in touched {
        if let Some(block) = fetch_block(tx, entity_id)? {
            if block.deleted_at.is_none() {
                if !verified_live_pages.contains(&block.page_id) {
                    let page = fetch_page(tx, block.page_id)?.ok_or_else(|| {
                        Error::InvariantViolation(format!(
                            "live block {} references missing page {}",
                            block.id, block.page_id
                        ))
                    })?;
                    if page.deleted_at.is_some() {
                        return Err(Error::InvariantViolation(format!(
                            "live block {} references deleted page {}",
                            block.id, block.page_id
                        )));
                    }
                    verified_live_pages.insert(block.page_id);
                }
                if let Some(pid) = block.parent_id {
                    if pid == block.id {
                        return Err(Error::InvariantViolation(format!(
                            "cycle detected involving block {}",
                            block.id
                        )));
                    }
                    let parent = fetch_block(tx, pid)?.ok_or_else(|| {
                        Error::InvariantViolation(format!(
                            "live block {} references missing parent {pid}",
                            block.id
                        ))
                    })?;
                    if parent.deleted_at.is_some() {
                        return Err(Error::InvariantViolation(format!(
                            "live block {} references deleted parent {pid}",
                            block.id
                        )));
                    }
                    if parent.page_id != block.page_id {
                        return Err(Error::InvariantViolation(format!(
                            "live block {} page {} differs from parent {pid} page {}",
                            block.id, block.page_id, parent.page_id
                        )));
                    }
                    if let Some(mut cur) = parent.parent_id {
                        let mut seen = HashSet::new();
                        seen.insert(block.id);
                        seen.insert(pid);
                        loop {
                            if !seen.insert(cur) {
                                return Err(Error::InvariantViolation(format!(
                                    "cycle detected involving block {cur}"
                                )));
                            }
                            let next_bytes: Option<Vec<u8>> = tx
                                .prepare_cached("SELECT parent_id FROM blocks WHERE id = ?1")?
                                .query_row(params![cur.as_bytes().as_slice()], |row| row.get(0))
                                .optional()?
                                .flatten();
                            let Some(b) = next_bytes else {
                                break;
                            };
                            cur = Id::from_slice(&b).ok_or_else(|| {
                                Error::InvariantViolation("invalid parent_id bytes".to_string())
                            })?;
                        }
                    }
                }
            } else {
                if let Some(pid) = block.parent_id
                    && let Some(parent) = fetch_block(tx, pid)?
                    && parent.page_id != block.page_id
                {
                    return Err(Error::InvariantViolation(format!(
                        "deleted block {} page {} differs from parent {pid} page {}",
                        block.id, block.page_id, parent.page_id
                    )));
                }
                let has_live_child: Option<i64> = tx
                    .prepare_cached(
                        "SELECT 1 FROM blocks WHERE parent_id = ?1 AND deleted_at IS NULL LIMIT 1",
                    )?
                    .query_row(params![block.id.as_bytes().as_slice()], |row| row.get(0))
                    .optional()?;
                if has_live_child.is_some() {
                    return Err(Error::InvariantViolation(format!(
                        "deleted block {} still has live children",
                        block.id
                    )));
                }
            }
        } else if let Some(page) = fetch_page(tx, entity_id)?
            && page.deleted_at.is_some()
        {
            let has_live_block: Option<i64> = tx
                .prepare_cached(
                    "SELECT 1 FROM blocks WHERE page_id = ?1 AND deleted_at IS NULL LIMIT 1",
                )?
                .query_row(params![page.id.as_bytes().as_slice()], |row| row.get(0))
                .optional()?;
            if has_live_block.is_some() {
                return Err(Error::InvariantViolation(format!(
                    "deleted page {} still has live blocks",
                    page.id
                )));
            }
        }
    }
    Ok(())
}

fn verify_tag_flags(conn: &Connection) -> Result<()> {
    let (misplaced, live_defaults, tracked_journals): (i64, i64, i64) = conn.query_row(
        "SELECT
             COUNT(*) FILTER (WHERE default_tag = 1 AND (tracked = 0 OR deleted_at IS NOT NULL)),
             COUNT(*) FILTER (WHERE default_tag = 1 AND deleted_at IS NULL),
             COUNT(*) FILTER (WHERE tracked = 1 AND journal_day IS NOT NULL)
         FROM pages",
        [],
        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
    )?;
    if misplaced > 0 {
        return Err(Error::InvariantViolation(
            "the default tag must be a live tracked page".to_string(),
        ));
    }
    if live_defaults > 1 {
        return Err(Error::InvariantViolation(
            "more than one default tag".to_string(),
        ));
    }
    if tracked_journals > 0 {
        return Err(Error::InvariantViolation(
            "a journal page is tracked as a tag".to_string(),
        ));
    }
    Ok(())
}

pub(crate) fn verify_invariants_conn(conn: &Connection) -> Result<()> {
    verify_tag_flags(conn)?;
    let mut page_stmt = conn.prepare("SELECT id FROM pages WHERE deleted_at IS NULL")?;
    let mut live_pages = HashSet::new();
    for row in page_stmt.query_map([], |row| row.get::<_, Vec<u8>>(0))? {
        let bytes = row?;
        let id = Id::from_slice(&bytes)
            .ok_or_else(|| Error::InvariantViolation("invalid page id bytes".to_string()))?;
        live_pages.insert(id);
    }

    let mut all_blocks_stmt =
        conn.prepare("SELECT id, page_id, parent_id, deleted_at FROM blocks")?;
    let mut all_blocks: HashMap<Id, (Id, Option<Id>, bool)> = HashMap::new();
    for row in all_blocks_stmt.query_map([], |row| {
        Ok((
            row.get::<_, Vec<u8>>(0)?,
            row.get::<_, Vec<u8>>(1)?,
            row.get::<_, Option<Vec<u8>>>(2)?,
            row.get::<_, Option<i64>>(3)?,
        ))
    })? {
        let (id_b, page_b, parent_b, deleted_at) = row?;
        let id = Id::from_slice(&id_b)
            .ok_or_else(|| Error::InvariantViolation("invalid block id bytes".to_string()))?;
        let page_id = Id::from_slice(&page_b)
            .ok_or_else(|| Error::InvariantViolation("invalid block page_id bytes".to_string()))?;
        let parent_id = match parent_b {
            Some(pb) => Some(Id::from_slice(&pb).ok_or_else(|| {
                Error::InvariantViolation("invalid block parent_id bytes".to_string())
            })?),
            None => None,
        };
        all_blocks.insert(id, (page_id, parent_id, deleted_at.is_none()));
    }

    let mut verified_acyclic: HashSet<Id> = HashSet::with_capacity(all_blocks.len());
    let mut path: Vec<Id> = Vec::new();
    for (&block_id, &(page_id, parent_id, is_live)) in &all_blocks {
        if is_live {
            if !live_pages.contains(&page_id) {
                return Err(Error::InvariantViolation(format!(
                    "live block {block_id} references non-live page {page_id}"
                )));
            }
            if let Some(pid) = parent_id {
                let Some(&(parent_page_id, _, parent_live)) = all_blocks.get(&pid) else {
                    return Err(Error::InvariantViolation(format!(
                        "live block {block_id} references non-live parent {pid}"
                    )));
                };
                if !parent_live {
                    return Err(Error::InvariantViolation(format!(
                        "live block {block_id} references non-live parent {pid}"
                    )));
                }
                if parent_page_id != page_id {
                    return Err(Error::InvariantViolation(format!(
                        "live block {block_id} page {page_id} differs from parent {pid} page {parent_page_id}"
                    )));
                }
            }
            if !verified_acyclic.contains(&block_id) {
                path.clear();
                let mut cur = Some(block_id);
                while let Some(cid) = cur {
                    if verified_acyclic.contains(&cid) {
                        break;
                    }
                    if path.contains(&cid) {
                        return Err(Error::InvariantViolation(format!(
                            "cycle detected involving block {cid}"
                        )));
                    }
                    path.push(cid);
                    cur = all_blocks
                        .get(&cid)
                        .and_then(|&(_, p, live)| live.then_some(p).flatten());
                }
                verified_acyclic.extend(path.iter().copied());
            }
        } else if let Some(pid) = parent_id
            && let Some(&(parent_page_id, _, _)) = all_blocks.get(&pid)
            && parent_page_id != page_id
        {
            return Err(Error::InvariantViolation(format!(
                "block {block_id} page {page_id} differs from parent {pid} page {parent_page_id}"
            )));
        }
    }

    Ok(())
}

fn live_default_tag_other_than(tx: &Connection, id: Id) -> Result<Option<Id>> {
    let bytes: Option<Vec<u8>> = tx
        .prepare_cached(
            "SELECT id FROM pages WHERE default_tag = 1 AND deleted_at IS NULL AND id <> ?1",
        )?
        .query_row(params![id.as_bytes().as_slice()], |r| r.get(0))
        .optional()?;
    bytes
        .map(|b| {
            Id::from_slice(&b)
                .ok_or_else(|| Error::InvariantViolation("invalid page id".to_string()))
        })
        .transpose()
}

pub(crate) fn fetch_page(tx: &Connection, id: Id) -> Result<Option<Page>> {
    tx.prepare_cached(
        "SELECT id, title, title_lower, journal_day, document_mode,
                created_at, updated_at, created_by, updated_by, deleted_at, version, favorite, tracked, default_tag, show_linked_refs, show_unlinked_refs
         FROM pages WHERE id = ?1",
    )?
    .query_row(params![id.as_bytes().as_slice()], row_to_page)
    .optional()
    .map_err(Error::from)
}

fn require_live_page(tx: &Connection, id: Id) -> Result<Page> {
    let page = fetch_page(tx, id)?.ok_or(Error::NotFound(id))?;
    if page.deleted_at.is_some() {
        return Err(Error::DeletedEntity(id));
    }
    Ok(page)
}

pub(crate) fn fetch_block(tx: &Connection, id: Id) -> Result<Option<Block>> {
    tx.prepare_cached(
        "SELECT id, page_id, parent_id, order_key, content, collapsed,
                created_at, updated_at, created_by, updated_by, deleted_at, version
         FROM blocks WHERE id = ?1",
    )?
    .query_row(params![id.as_bytes().as_slice()], row_to_block)
    .optional()
    .map_err(Error::from)
}

fn require_live_block(tx: &Connection, id: Id) -> Result<Block> {
    let block = fetch_block(tx, id)?.ok_or(Error::NotFound(id))?;
    if block.deleted_at.is_some() {
        return Err(Error::DeletedEntity(id));
    }
    Ok(block)
}

fn check_version(id: Id, expected: Option<i64>, actual: i64) -> Result<()> {
    if let Some(exp) = expected
        && exp != actual
    {
        return Err(Error::VersionMismatch {
            id,
            expected: exp,
            actual,
        });
    }
    Ok(())
}

fn ensure_page_title_available(
    tx: &Connection,
    page_id: Id,
    title_lower: &str,
    exclude_id: Option<Id>,
    raw_title: &str,
) -> Result<()> {
    let existing: Option<Vec<u8>> = tx
        .prepare_cached("SELECT id FROM pages WHERE title_lower = ?1 AND deleted_at IS NULL")?
        .query_row(params![title_lower], |row| row.get(0))
        .optional()?;
    if let Some(bytes) = existing {
        let found_id = Id::from_slice(&bytes)
            .ok_or_else(|| Error::InvariantViolation("invalid page id bytes".to_string()))?;
        if exclude_id != Some(found_id) {
            return Err(Error::PageTitleExists {
                id: page_id,
                title: raw_title.to_string(),
            });
        }
    }
    Ok(())
}

fn ensure_journal_day_available(
    tx: &Connection,
    page_id: Id,
    journal_day: i32,
    exclude_id: Option<Id>,
) -> Result<()> {
    let existing: Option<Vec<u8>> = tx
        .prepare_cached("SELECT id FROM pages WHERE journal_day = ?1 AND deleted_at IS NULL")?
        .query_row(params![journal_day], |row| row.get(0))
        .optional()?;
    if let Some(bytes) = existing {
        let found_id = Id::from_slice(&bytes)
            .ok_or_else(|| Error::InvariantViolation("invalid page id bytes".to_string()))?;
        if exclude_id != Some(found_id) {
            return Err(Error::JournalDayExists {
                id: page_id,
                journal_day,
            });
        }
    }
    Ok(())
}

pub(crate) fn ensure_not_ancestor(
    tx: &Connection,
    candidate_ancestor: Id,
    start: Id,
) -> Result<()> {
    let mut cur = Some(start);
    let mut visited = HashSet::new();
    while let Some(cid) = cur {
        if cid == candidate_ancestor {
            return Err(Error::CycleDetected(candidate_ancestor));
        }
        if !visited.insert(cid) {
            return Err(Error::CycleDetected(cid));
        }
        let parent_bytes: Option<Vec<u8>> = tx
            .prepare_cached("SELECT parent_id FROM blocks WHERE id = ?1")?
            .query_row(params![cid.as_bytes().as_slice()], |row| row.get(0))
            .optional()?
            .flatten();
        cur =
            match parent_bytes {
                Some(b) => Some(Id::from_slice(&b).ok_or_else(|| {
                    Error::InvariantViolation("invalid parent_id bytes".to_string())
                })?),
                None => None,
            };
    }
    Ok(())
}

fn collect_live_descendants(tx: &Connection, root_id: Id) -> Result<Vec<Id>> {
    let mut result = Vec::new();
    let mut queue = VecDeque::new();
    queue.push_back(root_id);

    let mut stmt = tx.prepare(
        "SELECT id FROM blocks WHERE parent_id = ?1 AND deleted_at IS NULL ORDER BY order_key, id",
    )?;

    while let Some(current) = queue.pop_front() {
        let rows = stmt.query_map(params![current.as_bytes().as_slice()], |row| {
            row.get::<_, Vec<u8>>(0)
        })?;
        for row in rows {
            let bytes = row?;
            let child_id = Id::from_slice(&bytes)
                .ok_or_else(|| Error::InvariantViolation("invalid child id bytes".to_string()))?;
            result.push(child_id);
            queue.push_back(child_id);
        }
    }

    Ok(result)
}

fn collect_all_descendants(tx: &Connection, root_id: Id) -> Result<Vec<Id>> {
    let mut result = Vec::new();
    let mut visited = HashSet::new();
    visited.insert(root_id);
    let mut queue = VecDeque::new();
    queue.push_back(root_id);

    let mut stmt =
        tx.prepare("SELECT id FROM blocks WHERE parent_id = ?1 ORDER BY order_key, id")?;

    while let Some(current) = queue.pop_front() {
        let rows = stmt.query_map(params![current.as_bytes().as_slice()], |row| {
            row.get::<_, Vec<u8>>(0)
        })?;
        for row in rows {
            let bytes = row?;
            let child_id = Id::from_slice(&bytes)
                .ok_or_else(|| Error::InvariantViolation("invalid child id bytes".to_string()))?;
            if visited.insert(child_id) {
                result.push(child_id);
                queue.push_back(child_id);
            }
        }
    }

    Ok(result)
}

fn collect_page_live_blocks_top_down(tx: &Connection, page_id: Id) -> Result<Vec<Id>> {
    let mut result = Vec::new();
    let mut queue = VecDeque::new();

    {
        let mut root_stmt = tx.prepare(
            "SELECT id FROM blocks
             WHERE page_id = ?1 AND parent_id IS NULL AND deleted_at IS NULL
             ORDER BY order_key, id",
        )?;
        let rows = root_stmt.query_map(params![page_id.as_bytes().as_slice()], |row| {
            row.get::<_, Vec<u8>>(0)
        })?;
        for row in rows {
            let bytes = row?;
            let id = Id::from_slice(&bytes)
                .ok_or_else(|| Error::InvariantViolation("invalid block id bytes".to_string()))?;
            result.push(id);
            queue.push_back(id);
        }
    }

    let mut child_stmt = tx.prepare(
        "SELECT id FROM blocks WHERE parent_id = ?1 AND deleted_at IS NULL ORDER BY order_key, id",
    )?;

    while let Some(current) = queue.pop_front() {
        let rows = child_stmt.query_map(params![current.as_bytes().as_slice()], |row| {
            row.get::<_, Vec<u8>>(0)
        })?;
        for row in rows {
            let bytes = row?;
            let id = Id::from_slice(&bytes)
                .ok_or_else(|| Error::InvariantViolation("invalid block id bytes".to_string()))?;
            result.push(id);
            queue.push_back(id);
        }
    }

    Ok(result)
}

const WRITTEN_BLOCK: &str = "blocks.page_id = pages.id AND blocks.deleted_at IS NULL AND trim(blocks.content, ' ' || char(9) || char(10) || char(13)) <> ''";

fn row_to_page(row: &Row<'_>) -> rusqlite::Result<Page> {
    let id_bytes: Vec<u8> = row.get(0)?;
    let id = Id::from_slice(&id_bytes).ok_or(rusqlite::Error::InvalidQuery)?;
    let document_mode: i64 = row.get(4)?;
    let favorite: i64 = row.get(11)?;
    let tracked: i64 = row.get(12)?;
    let default_tag: i64 = row.get(13)?;
    let show_linked_refs: i64 = row.get(14)?;
    let show_unlinked_refs: i64 = row.get(15)?;
    Ok(Page {
        id,
        title: row.get(1)?,
        title_lower: row.get(2)?,
        journal_day: row.get(3)?,
        document_mode: document_mode != 0,
        favorite: favorite != 0,
        tracked: tracked != 0,
        default_tag: default_tag != 0,
        show_linked_refs: show_linked_refs != 0,
        show_unlinked_refs: show_unlinked_refs != 0,
        created_at: row.get(5)?,
        updated_at: row.get(6)?,
        created_by: row.get(7)?,
        updated_by: row.get(8)?,
        deleted_at: row.get(9)?,
        version: row.get(10)?,
    })
}

fn row_to_block(row: &Row<'_>) -> rusqlite::Result<Block> {
    let id_bytes: Vec<u8> = row.get(0)?;
    let page_bytes: Vec<u8> = row.get(1)?;
    let parent_bytes: Option<Vec<u8>> = row.get(2)?;
    let id = Id::from_slice(&id_bytes).ok_or(rusqlite::Error::InvalidQuery)?;
    let page_id = Id::from_slice(&page_bytes).ok_or(rusqlite::Error::InvalidQuery)?;
    let parent_id = match parent_bytes {
        Some(b) => Some(Id::from_slice(&b).ok_or(rusqlite::Error::InvalidQuery)?),
        None => None,
    };
    let collapsed: i64 = row.get(5)?;
    Ok(Block {
        id,
        page_id,
        parent_id,
        order_key: row.get(3)?,
        content: row.get(4)?,
        collapsed: collapsed != 0,
        created_at: row.get(6)?,
        updated_at: row.get(7)?,
        created_by: row.get(8)?,
        updated_by: row.get(9)?,
        deleted_at: row.get(10)?,
        version: row.get(11)?,
    })
}

fn row_to_txn(row: &Row<'_>) -> rusqlite::Result<TxnRecord> {
    row_to_txn_offset(row, 0)
}

fn row_to_txn_offset(row: &Row<'_>, offset: usize) -> rusqlite::Result<TxnRecord> {
    let id_bytes: Vec<u8> = row.get(offset)?;
    let id = Id::from_slice(&id_bytes).ok_or(rusqlite::Error::InvalidQuery)?;
    let origin_str: String = row.get(offset + 2)?;
    let origin = Origin::parse(&origin_str).ok_or(rusqlite::Error::InvalidQuery)?;
    let undoes_bytes: Option<Vec<u8>> = row.get(offset + 6)?;
    let undoes = match undoes_bytes {
        Some(b) => Some(Id::from_slice(&b).ok_or(rusqlite::Error::InvalidQuery)?),
        None => None,
    };
    Ok(TxnRecord {
        id,
        ts: row.get(offset + 1)?,
        origin,
        actor: row.get(offset + 3)?,
        session: row.get(offset + 4)?,
        summary: row.get(offset + 5)?,
        undoes,
    })
}

fn common_prefix_len(a: &str, b: &str) -> usize {
    a.bytes().zip(b.bytes()).take_while(|(x, y)| x == y).count()
}

fn suffix_rev_bounds(suffix: &str) -> (String, String) {
    let rev: String = suffix.to_ascii_lowercase().chars().rev().collect();
    let hi = format!("{rev}z");
    (rev, hi)
}

fn collect_ids(
    rows: rusqlite::MappedRows<'_, impl FnMut(&Row<'_>) -> rusqlite::Result<Vec<u8>>>,
) -> Result<Vec<Id>> {
    let mut out = Vec::new();
    for row in rows {
        let bytes = row?;
        if let Some(id) = Id::from_slice(&bytes) {
            out.push(id);
        }
    }
    Ok(out)
}

fn now_millis() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}
