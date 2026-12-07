use std::collections::{BTreeSet, HashSet};

use rusqlite::{Connection, OptionalExtension, params};

use crate::error::Result;
use crate::id::Id;
use crate::ops::Op;
use crate::parser::parse_task_state;
use crate::tasks::{own_tracked_tags, tracking};

pub const MAX_DIFFED_CHANGES: usize = 2000;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct ChangeCursor {
    pub txn_seq: i64,
    pub view_seq: i64,
    pub rebase_epoch: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct GraphChanges {
    pub cursor: ChangeCursor,
    pub reload_all: bool,
    pub pages: Vec<Id>,
    pub restructured_pages: Vec<Id>,
    pub stale_blocks: Vec<Id>,
    pub tasks_changed: bool,
}

impl GraphChanges {
    pub fn is_empty(&self) -> bool {
        !self.reload_all
            && self.pages.is_empty()
            && self.restructured_pages.is_empty()
            && self.stale_blocks.is_empty()
            && !self.tasks_changed
    }
}

#[derive(Default)]
struct Classified {
    pages: BTreeSet<Id>,
    restructured: BTreeSet<Id>,
    edited: BTreeSet<Id>,
    displayed_elsewhere: BTreeSet<Id>,
    tasks_changed: bool,
}

pub fn change_cursor(conn: &Connection) -> Result<ChangeCursor> {
    Ok(ChangeCursor {
        txn_seq: conn.query_row("SELECT COALESCE(MAX(seq), 0) FROM txns", [], |r| r.get(0))?,
        view_seq: conn.query_row("SELECT COALESCE(MAX(seq), 0) FROM view_log", [], |r| {
            r.get(0)
        })?,
        rebase_epoch: crate::sync::current_rebase_epoch(conn)?,
    })
}

pub fn changes_after(conn: &Connection, after: ChangeCursor) -> Result<GraphChanges> {
    let latest = change_cursor(conn)?;
    if latest == after {
        return Ok(GraphChanges {
            cursor: latest,
            ..GraphChanges::default()
        });
    }
    if latest.rebase_epoch != after.rebase_epoch
        || latest.txn_seq < after.txn_seq
        || latest.view_seq < after.view_seq
    {
        return Ok(reload_all(latest));
    }
    let content = content_ops_after(conn, after.txn_seq)?;
    let view = view_ops_after(conn, after.view_seq)?;
    if content.len() + view.len() > MAX_DIFFED_CHANGES {
        return Ok(reload_all(latest));
    }

    let tracked = tracking(conn)?.tracked;
    let mut classified = Classified::default();
    for (forward, inverse) in &content {
        classify(conn, forward, inverse, &tracked, &mut classified)?;
    }
    for op in &view {
        classify(conn, op, &[], &tracked, &mut classified)?;
    }

    let mut stale = classified.edited;
    stale.extend(blocks_displaying(conn, &classified.displayed_elsewhere)?);
    Ok(GraphChanges {
        cursor: latest,
        reload_all: false,
        pages: classified.pages.into_iter().collect(),
        restructured_pages: classified.restructured.into_iter().collect(),
        stale_blocks: stale.into_iter().collect(),
        tasks_changed: classified.tasks_changed,
    })
}

fn reload_all(cursor: ChangeCursor) -> GraphChanges {
    GraphChanges {
        cursor,
        reload_all: true,
        tasks_changed: true,
        ..GraphChanges::default()
    }
}

fn content_ops_after(conn: &Connection, after_seq: i64) -> Result<Vec<(Op, Vec<Op>)>> {
    let mut stmt = conn.prepare_cached(
        "SELECT o.forward, o.inverse
         FROM ops o JOIN txns t ON t.id = o.txn_id
         WHERE t.seq > ?1
         ORDER BY t.seq, o.seq
         LIMIT ?2",
    )?;
    let rows = stmt.query_map(params![after_seq, (MAX_DIFFED_CHANGES + 1) as i64], |r| {
        Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
    })?;
    let mut out = Vec::new();
    for row in rows {
        let (forward, inverse) = row?;
        out.push((
            serde_json::from_str(&forward)?,
            serde_json::from_str(&inverse)?,
        ));
    }
    Ok(out)
}

fn view_ops_after(conn: &Connection, after_seq: i64) -> Result<Vec<Op>> {
    let mut stmt =
        conn.prepare_cached("SELECT op FROM view_log WHERE seq > ?1 ORDER BY seq LIMIT ?2")?;
    let rows = stmt.query_map(params![after_seq, (MAX_DIFFED_CHANGES + 1) as i64], |r| {
        r.get::<_, String>(0)
    })?;
    let mut out = Vec::new();
    for row in rows {
        out.push(serde_json::from_str(&row?)?);
    }
    Ok(out)
}

fn classify(
    conn: &Connection,
    forward: &Op,
    inverse: &[Op],
    tracked: &HashSet<Id>,
    into: &mut Classified,
) -> Result<()> {
    match forward {
        Op::CreatePage { id, .. }
        | Op::SetPageFavorite { id, .. }
        | Op::SetPageShowLinkedRefs { id, .. }
        | Op::SetPageShowUnlinkedRefs { id, .. } => {
            into.pages.insert(*id);
        }
        Op::SetPageDocumentMode { id, .. } => {
            into.pages.insert(*id);
            into.restructured.insert(*id);
        }
        Op::SetPageTracked { id, .. } | Op::SetPageDefaultTag { id, .. } => {
            into.pages.insert(*id);
            for undo in inverse {
                if let Op::SetPageDefaultTag { id: other, .. } = undo {
                    into.pages.insert(*other);
                }
            }
            into.tasks_changed = true;
        }
        Op::RenamePage { id, .. } => {
            into.pages.insert(*id);
            into.displayed_elsewhere.insert(*id);
            into.tasks_changed |= tracked.contains(id) || page_shown_with_tasks(conn, *id)?;
        }
        Op::DeletePage { id, .. } | Op::RestorePage { id } => {
            into.pages.insert(*id);
            into.restructured.insert(*id);
            into.displayed_elsewhere.insert(*id);
            into.tasks_changed = true;
        }
        Op::InsertBlock {
            page_id, content, ..
        } => {
            into.restructured.insert(*page_id);
            into.tasks_changed |= affects_tasks(content, tracked);
        }
        Op::UpdateBlock { id, content, .. } => {
            into.edited.insert(*id);
            into.displayed_elsewhere.insert(*id);
            if touches_task(content, inverse) {
                into.edited.extend(ancestors_of(conn, *id)?);
            }
            into.tasks_changed |= affects_tasks(content, tracked)
                || inverse.iter().any(|op| {
                    matches!(op, Op::UpdateBlock { content, .. } if affects_tasks(content, tracked))
                })
                || has_task_below(conn, *id)?;
        }
        Op::MoveBlock { id, page_id, .. } => {
            into.restructured.insert(*page_id);
            for undo in inverse {
                if let Op::MoveBlock { page_id: from, .. } = undo {
                    into.restructured.insert(*from);
                }
            }
            into.tasks_changed |= subtree_affects_tasks(conn, *id, tracked)?;
        }
        Op::DeleteBlock { id, .. } | Op::RestoreBlock { id } => {
            into.restructured.extend(page_of_block(conn, *id)?);
            into.displayed_elsewhere.insert(*id);
            into.tasks_changed |= subtree_affects_tasks(conn, *id, tracked)?;
        }
        Op::SetCollapsed { id, .. } => {
            into.restructured.extend(page_of_block(conn, *id)?);
        }
    }
    Ok(())
}

fn affects_tasks(content: &str, tracked: &HashSet<Id>) -> bool {
    parse_task_state(content).is_some() || !own_tracked_tags(content, tracked).is_empty()
}

fn has_task_below(conn: &Connection, id: Id) -> Result<bool> {
    Ok(conn
        .prepare_cached(
            "WITH RECURSIVE below(id) AS (
                 SELECT id FROM blocks WHERE parent_id = ?1 AND deleted_at IS NULL
                 UNION ALL
                 SELECT b.id FROM blocks b JOIN below ON b.parent_id = below.id
                 WHERE b.deleted_at IS NULL
             )
             SELECT 1 FROM tasks t JOIN below ON t.block_id = below.id LIMIT 1",
        )?
        .query_row(params![id.as_bytes().as_slice()], |_| Ok(()))
        .optional()?
        .is_some())
}

fn page_shown_with_tasks(conn: &Connection, page_id: Id) -> Result<bool> {
    Ok(conn
        .prepare_cached(
            "SELECT 1 FROM tasks t JOIN blocks b ON b.id = t.block_id
             WHERE b.deleted_at IS NULL
               AND (b.page_id = ?1
                    OR EXISTS (SELECT 1 FROM refs r WHERE r.src_block = b.id AND r.target = ?1))
             LIMIT 1",
        )?
        .query_row(params![page_id.as_bytes().as_slice()], |_| Ok(()))
        .optional()?
        .is_some())
}

fn subtree_affects_tasks(conn: &Connection, id: Id, tracked: &HashSet<Id>) -> Result<bool> {
    let mut stmt = conn.prepare_cached(
        "WITH RECURSIVE sub(id) AS (
             SELECT ?1
             UNION ALL
             SELECT b.id FROM blocks b JOIN sub ON b.parent_id = sub.id
         )
         SELECT b.content FROM blocks b JOIN sub ON b.id = sub.id",
    )?;
    let rows = stmt.query_map(params![id.as_bytes().as_slice()], |r| r.get::<_, String>(0))?;
    for row in rows {
        if affects_tasks(&row?, tracked) {
            return Ok(true);
        }
    }
    Ok(false)
}

fn touches_task(content: &str, inverse: &[Op]) -> bool {
    parse_task_state(content).is_some()
        || inverse.iter().any(|op| {
            matches!(op, Op::UpdateBlock { content, .. } if parse_task_state(content).is_some())
        })
}

fn ancestors_of(conn: &Connection, id: Id) -> Result<Vec<Id>> {
    let mut stmt = conn.prepare_cached("SELECT parent_id FROM blocks WHERE id = ?1")?;
    let mut out = Vec::new();
    let mut current = id;
    while let Some(bytes) = stmt
        .query_row(params![current.as_bytes().as_slice()], |r| {
            r.get::<_, Option<Vec<u8>>>(0)
        })
        .optional()?
        .flatten()
    {
        let Some(parent) = Id::from_slice(&bytes) else {
            break;
        };
        out.push(parent);
        current = parent;
    }
    Ok(out)
}

fn page_of_block(conn: &Connection, id: Id) -> Result<Option<Id>> {
    let bytes: Option<Vec<u8>> = conn
        .prepare_cached("SELECT page_id FROM blocks WHERE id = ?1")?
        .query_row(params![id.as_bytes().as_slice()], |r| r.get(0))
        .optional()?;
    Ok(bytes.and_then(|b| Id::from_slice(&b)))
}

fn blocks_displaying(conn: &Connection, targets: &BTreeSet<Id>) -> Result<BTreeSet<Id>> {
    let mut stmt = conn.prepare_cached("SELECT DISTINCT src_block FROM refs WHERE target = ?1")?;
    let mut out = BTreeSet::new();
    for target in targets {
        let rows = stmt.query_map(params![target.as_bytes().as_slice()], |r| {
            r.get::<_, Vec<u8>>(0)
        })?;
        for row in rows {
            if let Some(id) = Id::from_slice(&row?) {
                out.insert(id);
            }
        }
    }
    Ok(out)
}
