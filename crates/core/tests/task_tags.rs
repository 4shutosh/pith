use anyhow::{Context, Result};
use pith_core::{
    Error, Id, Op, Origin, Store, TaskCounts, TaskFilter, TaskRollup, TaskState, TaskTags, TxMeta,
    order,
};

fn meta() -> TxMeta {
    TxMeta::new(Origin::User, "me", "test")
}

struct Graph {
    store: Store,
}

impl Graph {
    fn new() -> Result<Self> {
        Ok(Self {
            store: Store::open_in_memory()?,
        })
    }

    fn page(&mut self, title: &str) -> Result<Id> {
        let id = Id::new();
        self.store.apply_ops(
            &[Op::CreatePage {
                id,
                title: title.to_string(),
                journal_day: None,
                document_mode: false,
            }],
            &meta(),
        )?;
        Ok(id)
    }

    fn block(&mut self, page_id: Id, parent: Option<Id>, text: &str) -> Result<Id> {
        let id = Id::new();
        let last = self
            .store
            .list_children(page_id, parent)?
            .last()
            .map(|b| b.order_key.clone());
        self.store.apply_ops(
            &[Op::InsertBlock {
                id,
                page_id,
                parent_id: parent,
                order_key: order::between(last.as_deref(), None)?,
                content: text.to_string(),
            }],
            &meta(),
        )?;
        Ok(id)
    }

    fn track(&mut self, page_id: Id) -> Result<()> {
        self.store.set_tag_tracked(page_id, true, &meta())?;
        Ok(())
    }

    fn set_text(&mut self, id: Id, text: &str) -> Result<()> {
        let version = self.version(id)?;
        self.store.apply_ops(
            &[Op::UpdateBlock {
                id,
                content: text.to_string(),
                expected_version: Some(version),
            }],
            &meta(),
        )?;
        Ok(())
    }

    fn version(&self, id: Id) -> Result<i64> {
        Ok(self.store.get_block(id)?.context("block")?.version)
    }

    fn content(&self, id: Id) -> Result<String> {
        Ok(self.store.get_block(id)?.context("block")?.content)
    }

    fn round_trip(&mut self, ops: &[Op]) -> Result<()> {
        let before = self.store.live_snapshot()?;
        let applied = self.store.apply_ops(ops, &meta())?;
        let txn = applied.txn_id.context("txn id")?;
        assert_ne!(before, self.store.live_snapshot()?);
        self.store.undo(txn, &meta(), false)?;
        self.store.check_invariants()?;
        assert_eq!(before, self.store.live_snapshot()?);
        Ok(())
    }
}

#[test]
fn set_page_tracked_inverse_restores_state() -> Result<()> {
    let mut g = Graph::new()?;
    let pith = g.page("pith")?;
    g.round_trip(&[Op::SetPageTracked {
        id: pith,
        tracked: true,
    }])
}

#[test]
fn set_page_default_tag_inverse_restores_state() -> Result<()> {
    let mut g = Graph::new()?;
    let inbox = g.page("inbox")?;
    g.track(inbox)?;
    g.round_trip(&[Op::SetPageDefaultTag {
        id: inbox,
        is_default: true,
    }])
}

#[test]
fn the_default_tag_has_to_be_tracked() -> Result<()> {
    let mut g = Graph::new()?;
    let inbox = g.page("inbox")?;
    let made_default = g.store.apply_ops(
        &[Op::SetPageDefaultTag {
            id: inbox,
            is_default: true,
        }],
        &meta(),
    );
    assert!(matches!(made_default, Err(Error::TagNotTracked(id)) if id == inbox));

    g.store.set_default_tag(inbox, &meta())?;
    let untracked = g.store.apply_ops(
        &[Op::SetPageTracked {
            id: inbox,
            tracked: false,
        }],
        &meta(),
    );
    assert!(matches!(untracked, Err(Error::TagNotTracked(id)) if id == inbox));
    Ok(())
}

#[test]
fn setting_a_default_tracks_it_and_moves_the_default_in_one_undo_step() -> Result<()> {
    let mut g = Graph::new()?;
    let inbox = g.page("inbox")?;
    let home = g.page("home")?;
    g.store.set_default_tag(inbox, &meta())?;
    let moved = g.store.set_default_tag(home, &meta())?;

    let home_page = g.store.get_page(home)?.context("home")?;
    let inbox_page = g.store.get_page(inbox)?.context("inbox")?;
    assert!(home_page.tracked && home_page.default_tag);
    assert!(inbox_page.tracked && !inbox_page.default_tag);

    g.store.undo(moved.txn_id.context("txn")?, &meta(), false)?;
    let home_page = g.store.get_page(home)?.context("home")?;
    let inbox_page = g.store.get_page(inbox)?.context("inbox")?;
    assert!(!home_page.tracked && !home_page.default_tag);
    assert!(inbox_page.tracked && inbox_page.default_tag);
    Ok(())
}

#[test]
fn untracking_the_default_tag_clears_the_default_too() -> Result<()> {
    let mut g = Graph::new()?;
    let inbox = g.page("inbox")?;
    g.store.set_default_tag(inbox, &meta())?;
    g.store.set_tag_tracked(inbox, false, &meta())?;
    let page = g.store.get_page(inbox)?.context("inbox")?;
    assert!(!page.tracked && !page.default_tag);
    Ok(())
}

struct Tagged {
    g: Graph,
    pith: Id,
    home: Id,
    own_tag: Id,
    from_parent: Id,
    own_and_parent: Id,
    on_tag_page: Id,
    untagged: Id,
    two_own: Id,
    label_only: Id,
}

fn tagged_graph() -> Result<Tagged> {
    let mut g = Graph::new()?;
    let pith = g.page("pith")?;
    let home = g.page("home")?;
    let notes = g.page("Notes")?;
    g.track(pith)?;
    g.store.set_default_tag(home, &meta())?;

    let own_tag = g.block(notes, None, "TODO fix sync #pith")?;
    let launch = g.block(notes, None, "Launch #pith")?;
    let from_parent = g.block(notes, Some(launch), "TODO write post")?;
    let own_and_parent = g.block(notes, Some(launch), "DOING buy stamps #home")?;
    let on_tag_page = g.block(pith, None, "DONE ship v1")?;
    let untagged = g.block(notes, None, "TODO call plumber")?;
    let two_own = g.block(notes, None, "WAITING parts #home #pith")?;
    let label_only = g.block(notes, None, "CANCELED old idea #bug")?;
    Ok(Tagged {
        g,
        pith,
        home,
        own_tag,
        from_parent,
        own_and_parent,
        on_tag_page,
        untagged,
        two_own,
        label_only,
    })
}

fn tags(own: &[Id], inherited: &[Id], fallback: Option<Id>) -> Option<TaskTags> {
    Some(TaskTags {
        own: own.to_vec(),
        inherited: inherited.to_vec(),
        fallback,
    })
}

#[test]
fn a_task_has_its_own_tags_every_tag_above_it_and_its_page_and_the_default_only_when_none()
-> Result<()> {
    let t = tagged_graph()?;
    let (pith, home) = (t.pith, t.home);
    let of = |id| t.g.store.task_tags(id);
    assert_eq!(of(t.own_tag)?, tags(&[pith], &[], None));
    assert_eq!(of(t.from_parent)?, tags(&[], &[pith], None));
    assert_eq!(of(t.own_and_parent)?, tags(&[home], &[pith], None));
    assert_eq!(of(t.on_tag_page)?, tags(&[], &[pith], None));
    assert_eq!(of(t.untagged)?, tags(&[], &[], Some(home)));
    assert_eq!(of(t.two_own)?, tags(&[home, pith], &[], None));
    assert_eq!(of(t.label_only)?, tags(&[], &[], Some(home)));
    Ok(())
}

#[test]
fn inherited_tags_list_the_nearest_block_first_then_the_page() -> Result<()> {
    let mut g = Graph::new()?;
    let area = g.page("area")?;
    let pith = g.page("pith")?;
    let home = g.page("home")?;
    for tag in [area, pith, home] {
        g.track(tag)?;
    }
    let top = g.block(area, None, "Area #home")?;
    let project = g.block(area, Some(top), "Project #pith")?;
    let task = g.block(area, Some(project), "TODO deep")?;
    assert_eq!(
        g.store.task_tags(task)?,
        tags(&[], &[pith, home, area], None)
    );
    Ok(())
}

#[test]
fn page_links_are_mentions_not_tags() -> Result<()> {
    let mut g = Graph::new()?;
    let notes = g.page("Notes")?;
    let pith = g.page("pith")?;
    g.track(pith)?;
    let plan = g.block(notes, None, "Planning [[pith]]")?;
    let below = g.block(notes, Some(plan), "TODO draft")?;
    let own = g.block(notes, None, "TODO review [[pith]] notes")?;
    assert_eq!(g.store.task_tags(below)?, tags(&[], &[], None));
    assert_eq!(g.store.task_tags(own)?, tags(&[], &[], None));
    assert_eq!(g.store.task_tags(plan)?, None);
    Ok(())
}

#[test]
fn without_a_default_an_untagged_task_has_no_tag() -> Result<()> {
    let mut g = Graph::new()?;
    let notes = g.page("Notes")?;
    let task = g.block(notes, None, "TODO call plumber")?;
    assert_eq!(g.store.task_tags(task)?, tags(&[], &[], None));
    Ok(())
}

#[test]
fn tracked_tags_count_every_task_that_carries_them_and_the_total_counts_each_once() -> Result<()> {
    let t = tagged_graph()?;
    let overview = t.g.store.task_overview()?;
    let summary: Vec<(String, bool, TaskCounts)> = overview
        .tags
        .into_iter()
        .map(|tag| (tag.page.title, tag.page.default_tag, tag.counts))
        .collect();
    assert_eq!(
        summary,
        vec![
            (
                "home".to_string(),
                true,
                TaskCounts {
                    todo: 1,
                    doing: 1,
                    waiting: 1,
                    done: 0,
                    canceled: 1,
                }
            ),
            (
                "pith".to_string(),
                false,
                TaskCounts {
                    todo: 2,
                    doing: 1,
                    waiting: 1,
                    done: 1,
                    canceled: 0,
                }
            ),
        ]
    );
    assert_eq!(
        overview.counts,
        TaskCounts {
            todo: 3,
            doing: 1,
            waiting: 1,
            done: 1,
            canceled: 1,
        }
    );
    Ok(())
}

#[test]
fn the_task_list_puts_the_page_with_the_latest_task_change_first_then_outline_position()
-> Result<()> {
    let mut t = tagged_graph()?;
    std::thread::sleep(std::time::Duration::from_millis(5));
    t.g.set_text(t.own_tag, "TODO fix sync now #pith")?;
    let listed = |t: &Tagged| -> Result<Vec<(Id, Vec<String>)>> {
        Ok(t.g
            .store
            .task_list(TaskFilter {
                tag: Some(t.pith),
                state: None,
                open_only: false,
            })?
            .into_iter()
            .map(|item| {
                (
                    item.row.id,
                    item.crumbs.into_iter().map(|c| c.label).collect(),
                )
            })
            .collect())
    };
    let own: Vec<(Id, Vec<Id>)> =
        t.g.store
            .task_list(TaskFilter {
                tag: Some(t.pith),
                state: None,
                open_only: false,
            })?
            .into_iter()
            .map(|item| (item.row.id, item.own_tags))
            .collect();
    assert!(own.contains(&(t.two_own, vec![t.home, t.pith])));
    assert!(own.contains(&(t.from_parent, vec![])));
    assert!(own.contains(&(t.own_and_parent, vec![t.home])));
    let notes = vec!["Notes".to_string()];
    let under_launch = vec!["Notes".to_string(), "Launch #pith".to_string()];
    assert_eq!(
        listed(&t)?,
        vec![
            (t.own_tag, notes.clone()),
            (t.from_parent, under_launch.clone()),
            (t.own_and_parent, under_launch.clone()),
            (t.two_own, notes.clone()),
            (t.on_tag_page, vec!["pith".to_string()]),
        ]
    );

    std::thread::sleep(std::time::Duration::from_millis(5));
    let v = t.g.version(t.on_tag_page)?;
    t.g.store.cycle_task(t.on_tag_page, v, &meta())?;
    let first: Vec<Id> = listed(&t)?.into_iter().map(|(id, _)| id).collect();
    assert_eq!(
        first,
        vec![
            t.on_tag_page,
            t.own_tag,
            t.from_parent,
            t.own_and_parent,
            t.two_own
        ]
    );

    let doing: Vec<Id> =
        t.g.store
            .task_list(TaskFilter {
                tag: None,
                state: Some(TaskState::Doing),
                open_only: false,
            })?
            .into_iter()
            .map(|item| item.row.id)
            .collect();
    assert_eq!(doing, vec![t.own_and_parent]);
    Ok(())
}

#[test]
fn task_pages_split_the_ordered_list_by_offset_and_limit_across_page_boundaries() -> Result<()> {
    let mut t = tagged_graph()?;
    std::thread::sleep(std::time::Duration::from_millis(5));
    t.g.set_text(t.own_tag, "TODO fix sync now #pith")?;
    let pith_filter = TaskFilter {
        tag: Some(t.pith),
        state: None,
        open_only: false,
    };
    let page = |offset: usize, limit: usize| -> Result<(Vec<Id>, usize)> {
        let page = t.g.store.task_page(pith_filter, offset, limit)?;
        Ok((
            page.items.into_iter().map(|i| i.row.id).collect(),
            page.total,
        ))
    };
    assert_eq!(page(0, 2)?, (vec![t.own_tag, t.from_parent], 5));
    assert_eq!(page(2, 2)?, (vec![t.own_and_parent, t.two_own], 5));
    assert_eq!(page(3, 2)?, (vec![t.two_own, t.on_tag_page], 5));
    assert_eq!(page(4, 10)?, (vec![t.on_tag_page], 5));
    assert_eq!(page(5, 10)?, (vec![], 5));
    assert_eq!(page(0, 0)?, (vec![], 5));
    Ok(())
}

#[test]
fn adding_a_tag_appends_it_to_the_first_line_unless_the_task_already_has_it() -> Result<()> {
    let mut t = tagged_graph()?;
    let reading = t.g.page("reading")?;
    t.g.track(reading)?;
    let v = t.g.version(t.own_tag)?;
    t.g.store.add_task_tag(t.own_tag, v, reading, &meta())?;
    assert_eq!(
        t.g.content(t.own_tag)?,
        format!("TODO fix sync #[[{}]] #[[{reading}]]", t.pith)
    );

    for (task, tag) in [(t.own_tag, t.pith), (t.from_parent, t.pith)] {
        let before = t.g.content(task)?;
        let v = t.g.version(task)?;
        let outcome = t.g.store.add_task_tag(task, v, tag, &meta())?;
        assert_eq!(outcome.result.txn_id, None);
        assert_eq!(t.g.content(task)?, before);
    }

    let v = t.g.version(t.untagged)?;
    t.g.store.add_task_tag(t.untagged, v, t.home, &meta())?;
    assert_eq!(t.g.store.task_tags(t.untagged)?, tags(&[t.home], &[], None));
    Ok(())
}

#[test]
fn removing_a_trailing_tag_deletes_it_and_a_tag_inside_a_sentence_becomes_its_word() -> Result<()> {
    let mut t = tagged_graph()?;
    let v = t.g.version(t.two_own)?;
    t.g.store.remove_task_tag(t.two_own, v, t.home, &meta())?;
    assert_eq!(
        t.g.content(t.two_own)?,
        format!("WAITING parts #[[{}]]", t.pith)
    );

    let v = t.g.version(t.own_tag)?;
    t.g.store.remove_task_tag(t.own_tag, v, t.pith, &meta())?;
    assert_eq!(t.g.content(t.own_tag)?, "TODO fix sync");
    assert_eq!(
        t.g.store.task_tags(t.own_tag)?,
        tags(&[], &[], Some(t.home))
    );

    let notes = t.g.store.get_page_by_title("Notes")?.context("notes")?.id;
    let task = t.g.block(
        notes,
        None,
        "TODO ask #design about the #pith launch\nlater #design",
    )?;
    let design = t.g.store.get_page_by_title("design")?.context("design")?.id;
    t.g.track(design)?;
    let v = t.g.version(task)?;
    t.g.store.remove_task_tag(task, v, design, &meta())?;
    assert_eq!(
        t.g.content(task)?,
        format!("TODO ask design about the #[[{}]] launch\nlater", t.pith)
    );
    Ok(())
}

#[test]
fn an_inherited_tag_cannot_be_removed_from_the_task() -> Result<()> {
    let mut t = tagged_graph()?;
    let before = t.g.content(t.from_parent)?;
    let v = t.g.version(t.from_parent)?;
    let outcome =
        t.g.store
            .remove_task_tag(t.from_parent, v, t.pith, &meta())?;
    assert_eq!(outcome.result.txn_id, None);
    assert_eq!(t.g.content(t.from_parent)?, before);
    Ok(())
}

#[test]
fn tag_edits_refuse_blocks_that_are_not_tasks() -> Result<()> {
    let mut g = Graph::new()?;
    let notes = g.page("Notes")?;
    let pith = g.page("pith")?;
    g.track(pith)?;
    let prose = g.block(notes, None, "#pith TODO? no\nsecond line")?;
    let v = g.version(prose)?;
    let added = g.store.add_task_tag(prose, v, pith, &meta());
    assert!(matches!(added, Err(Error::NotATask(id)) if id == prose));
    let removed = g.store.remove_task_tag(prose, v, pith, &meta());
    assert!(matches!(removed, Err(Error::NotATask(id)) if id == prose));
    Ok(())
}

#[test]
fn a_task_can_be_set_to_any_state_or_back_to_plain_text() -> Result<()> {
    let mut g = Graph::new()?;
    let notes = g.page("Notes")?;
    let task = g.block(notes, None, "TODO call the bank")?;
    for (state, expected) in [
        (Some(TaskState::Waiting), "WAITING call the bank"),
        (Some(TaskState::Canceled), "CANCELED call the bank"),
        (Some(TaskState::Doing), "DOING call the bank"),
        (None, "call the bank"),
    ] {
        let v = g.version(task)?;
        g.store.set_task_state(task, v, state, &meta())?;
        assert_eq!(g.content(task)?, expected);
    }
    Ok(())
}

#[test]
fn a_parent_rolls_up_done_over_every_task_below_it_except_canceled() -> Result<()> {
    let mut g = Graph::new()?;
    let notes = g.page("Notes")?;
    let ship = g.block(notes, None, "DOING Ship streams")?;
    g.block(notes, Some(ship), "DONE rules")?;
    g.block(notes, Some(ship), "CANCELED old plan")?;
    g.block(notes, Some(ship), "TODO sidebar")?;
    let marks = g.block(notes, Some(ship), "TODO marks")?;
    g.block(notes, Some(marks), "DONE draw the check")?;
    let plain = g.block(notes, None, "no tasks under here")?;
    g.block(notes, Some(plain), "just a note")?;

    let rows = g.store.read_page_window(notes, 0, 50)?.rows;
    let rollup_of = |id: Id| rows.iter().find(|r| r.id == id).and_then(|r| r.task_rollup);
    assert_eq!(rollup_of(ship), Some(TaskRollup { done: 2, total: 4 }));
    assert_eq!(rollup_of(marks), Some(TaskRollup { done: 1, total: 1 }));
    assert_eq!(rollup_of(plain), None);
    assert_eq!(
        g.store.block_row(ship)?.context("row")?.task_rollup,
        Some(TaskRollup { done: 2, total: 4 })
    );
    Ok(())
}

#[test]
fn changing_a_subtask_marks_its_ancestors_stale() -> Result<()> {
    let mut g = Graph::new()?;
    let notes = g.page("Notes")?;
    let ship = g.block(notes, None, "Ship")?;
    let step = g.block(notes, Some(ship), "Step")?;
    let task = g.block(notes, Some(step), "TODO detail")?;
    let cursor = g.store.change_cursor()?;
    let v = g.version(task)?;
    g.store.cycle_task(task, v, &meta())?;
    let stale = g.store.changes_after(cursor)?.stale_blocks;
    for id in [task, step, ship] {
        assert!(stale.contains(&id));
    }
    Ok(())
}

#[test]
fn tagging_a_task_with_an_untracked_page_is_refused() -> Result<()> {
    let mut g = Graph::new()?;
    let notes = g.page("Notes")?;
    let task = g.block(notes, None, "TODO thing")?;
    let v = g.version(task)?;
    let refused = g.store.add_task_tag(task, v, notes, &meta());
    assert!(matches!(refused, Err(Error::TagNotTracked(id)) if id == notes));
    Ok(())
}

#[test]
fn backspace_at_the_start_of_a_task_clears_the_mark_before_merging() -> Result<()> {
    let mut g = Graph::new()?;
    let notes = g.page("Notes")?;
    let first = g.block(notes, None, "First")?;
    let task = g.block(notes, None, "DOING write it")?;

    let v = g.version(task)?;
    let cleared = g
        .store
        .backspace_at_start(task, v, "DOING write it", "write it", &meta())?
        .context("outcome")?;
    assert_eq!(cleared.focus_block, task);
    assert_eq!(cleared.cursor, Some(0));
    assert_eq!(g.content(task)?, "write it");

    let v = g.version(task)?;
    let merged = g
        .store
        .backspace_at_start(task, v, "write it", "write it", &meta())?
        .context("outcome")?;
    assert_eq!(merged.focus_block, first);
    assert_eq!(g.content(first)?, "Firstwrite it");
    assert!(
        g.store
            .get_block(task)?
            .context("task")?
            .deleted_at
            .is_some()
    );
    Ok(())
}

#[test]
fn task_breadcrumbs_leave_out_the_task_keyword_of_parents() -> Result<()> {
    let mut g = Graph::new()?;
    let notes = g.page("Notes")?;
    let ship = g.block(notes, None, "DOING Ship [[streams]]")?;
    g.block(notes, Some(ship), "TODO sidebar")?;
    let items = g.store.task_list(TaskFilter::default())?;
    let crumbs: Vec<Vec<String>> = items
        .into_iter()
        .map(|item| item.crumbs.into_iter().map(|c| c.label).collect())
        .collect();
    assert_eq!(
        crumbs,
        vec![
            vec!["Notes".to_string()],
            vec!["Notes".to_string(), "Ship streams".to_string()],
        ]
    );
    Ok(())
}

#[test]
fn a_journal_page_cannot_be_tracked() -> Result<()> {
    let mut g = Graph::new()?;
    let day = Id::new();
    g.store.apply_ops(
        &[Op::CreatePage {
            id: day,
            title: "2026-11-28".to_string(),
            journal_day: Some(20261128),
            document_mode: false,
        }],
        &meta(),
    )?;
    let refused = g.store.set_tag_tracked(day, true, &meta());
    assert!(matches!(refused, Err(Error::JournalCannotBeTag(id)) if id == day));
    let refused = g.store.set_default_tag(day, &meta());
    assert!(matches!(refused, Err(Error::JournalCannotBeTag(id)) if id == day));
    Ok(())
}

#[test]
fn deleting_the_default_tag_frees_the_default_and_undo_brings_it_back() -> Result<()> {
    let mut g = Graph::new()?;
    let inbox = g.page("inbox")?;
    let home = g.page("home")?;
    g.store.set_default_tag(inbox, &meta())?;
    let deleted = g.store.apply_ops(
        &[Op::DeletePage {
            id: inbox,
            expected_version: None,
        }],
        &meta(),
    )?;
    assert!(!g.store.get_page(inbox)?.context("inbox")?.default_tag);

    g.store.set_default_tag(home, &meta())?;
    g.store.check_invariants()?;

    g.store
        .undo(deleted.txn_id.context("txn")?, &meta(), false)?;
    g.store.check_invariants()?;
    let inbox_page = g.store.get_page(inbox)?.context("inbox")?;
    let home_page = g.store.get_page(home)?.context("home")?;
    assert!(inbox_page.deleted_at.is_none() && inbox_page.default_tag);
    assert!(!home_page.default_tag);
    Ok(())
}

#[test]
fn setting_a_default_takes_it_from_the_current_holder_inside_the_write() -> Result<()> {
    let mut g = Graph::new()?;
    let inbox = g.page("inbox")?;
    let home = g.page("home")?;
    g.track(inbox)?;
    g.track(home)?;
    g.store.apply_ops(
        &[Op::SetPageDefaultTag {
            id: inbox,
            is_default: true,
        }],
        &meta(),
    )?;
    g.round_trip(&[Op::SetPageDefaultTag {
        id: home,
        is_default: true,
    }])?;
    g.store.apply_ops(
        &[Op::SetPageDefaultTag {
            id: home,
            is_default: true,
        }],
        &meta(),
    )?;
    g.store.check_invariants()?;
    assert!(!g.store.get_page(inbox)?.context("inbox")?.default_tag);
    assert!(g.store.get_page(home)?.context("home")?.default_tag);
    Ok(())
}

#[test]
fn the_change_feed_flags_task_changes_and_nothing_else() -> Result<()> {
    let mut t = tagged_graph()?;
    let notes = t.g.store.get_page_by_title("Notes")?.context("notes")?.id;
    let plain = t.g.block(notes, None, "just prose")?;
    let launch =
        t.g.store
            .block_breadcrumb(t.from_parent)?
            .into_iter()
            .find_map(|c| c.block_id)
            .context("launch")?;
    let folder = t.g.block(notes, None, "Errands")?;
    t.g.block(notes, Some(folder), "TODO post office")?;
    let quiet = t.g.page("Quiet page")?;
    t.g.block(quiet, None, "nothing to do")?;
    let flagged = |g: &mut Graph, change: &dyn Fn(&mut Graph) -> Result<()>| -> Result<bool> {
        let cursor = g.store.change_cursor()?;
        change(g)?;
        Ok(g.store.changes_after(cursor)?.tasks_changed)
    };
    assert!(!flagged(&mut t.g, &|g| g.set_text(plain, "just more prose"))?);
    assert!(flagged(&mut t.g, &|g| g.set_text(launch, "Launch"))?);
    assert!(flagged(&mut t.g, &|g| g.set_text(folder, "Errands today"))?);
    let own_tag = t.own_tag;
    assert!(flagged(&mut t.g, &|g| {
        let v = g.version(own_tag)?;
        g.store.cycle_task(own_tag, v, &meta())?;
        Ok(())
    })?);
    assert!(flagged(&mut t.g, &|g| {
        g.store.apply_ops(
            &[Op::RenamePage {
                id: notes,
                title: "Notebook".to_string(),
                expected_version: None,
            }],
            &meta(),
        )?;
        Ok(())
    })?);
    assert!(!flagged(&mut t.g, &|g| {
        g.store.apply_ops(
            &[Op::RenamePage {
                id: quiet,
                title: "Still quiet".to_string(),
                expected_version: None,
            }],
            &meta(),
        )?;
        Ok(())
    })?);
    let pith = t.pith;
    assert!(flagged(&mut t.g, &|g| {
        g.store.set_tag_tracked(pith, false, &meta())?;
        Ok(())
    })?);
    assert!(!flagged(&mut t.g, &|g| {
        g.block(notes, None, "another note")?;
        Ok(())
    })?);
    assert!(flagged(&mut t.g, &|g| {
        g.block(notes, None, "TODO new task")?;
        Ok(())
    })?);
    Ok(())
}

#[test]
fn moving_the_default_reports_the_page_that_lost_it() -> Result<()> {
    let mut g = Graph::new()?;
    let inbox = g.page("inbox")?;
    let home = g.page("home")?;
    g.store.set_default_tag(inbox, &meta())?;
    let cursor = g.store.change_cursor()?;
    g.store.set_default_tag(home, &meta())?;
    let pages = g.store.changes_after(cursor)?.pages;
    assert!(pages.contains(&home));
    assert!(pages.contains(&inbox));
    Ok(())
}

#[test]
fn the_open_list_spans_every_tag_and_leaves_out_done_and_canceled() -> Result<()> {
    let t = tagged_graph()?;
    let mut open: Vec<Id> =
        t.g.store
            .task_list(TaskFilter {
                tag: None,
                state: None,
                open_only: true,
            })?
            .into_iter()
            .map(|item| item.row.id)
            .collect();
    open.sort();
    let mut expected = vec![
        t.own_tag,
        t.from_parent,
        t.own_and_parent,
        t.untagged,
        t.two_own,
    ];
    expected.sort();
    assert_eq!(open, expected);
    Ok(())
}

#[test]
fn a_tag_is_tracked_by_name_creating_its_page_once() -> Result<()> {
    let mut g = Graph::new()?;
    let notes = g.page("Notes")?;
    g.block(notes, None, "TODO buy milk #errands")?;
    let errands = g.store.get_page_by_title("errands")?.context("errands")?.id;

    let (id, _) = g.store.track_tag_named("#errands", &meta())?;
    assert_eq!(id, errands);
    assert!(g.store.get_page(errands)?.context("page")?.tracked);

    let (again, outcome) = g.store.track_tag_named("errands", &meta())?;
    assert_eq!(again, errands);
    assert_eq!(outcome.txn_id, None);

    let (created, _) = g.store.track_tag_named("  #[[big project]] ", &meta())?;
    let page = g.store.get_page(created)?.context("created")?;
    assert_eq!(page.title, "big project");
    assert!(page.tracked);

    assert!(matches!(
        g.store.track_tag_named(" # ", &meta()),
        Err(Error::EmptyInput)
    ));
    let day = Id::new();
    g.store.apply_ops(
        &[Op::CreatePage {
            id: day,
            title: "2026-11-30".to_string(),
            journal_day: Some(20261130),
            document_mode: false,
        }],
        &meta(),
    )?;
    assert!(matches!(
        g.store.track_tag_named("2026-11-30", &meta()),
        Err(Error::JournalCannotBeTag(id)) if id == day
    ));
    g.store.check_invariants()?;
    Ok(())
}

#[test]
fn tag_completion_ranks_exact_then_prefix_then_tracked_then_use_and_skips_journals() -> Result<()> {
    let mut g = Graph::new()?;
    let notes = g.page("Notes")?;
    g.block(notes, None, "TODO a #runable")?;
    g.block(notes, None, "TODO b #runable")?;
    g.block(notes, None, "c #run")?;
    g.page("Rerun notes")?;
    let running = g.page("running")?;
    g.track(running)?;
    g.store.apply_ops(
        &[Op::CreatePage {
            id: Id::new(),
            title: "run day".to_string(),
            journal_day: Some(20261202),
            document_mode: false,
        }],
        &meta(),
    )?;

    let titles = |g: &Graph, query: &str| -> Result<Vec<String>> {
        Ok(g.store
            .suggest_tags(query, 10)?
            .into_iter()
            .map(|p| p.title)
            .collect())
    };
    assert_eq!(
        titles(&g, "run")?,
        vec!["run", "running", "runable", "Rerun notes"]
    );
    assert_eq!(titles(&g, "#Runa")?, vec!["runable"]);
    assert_eq!(
        titles(&g, "")?,
        vec!["running", "runable", "run", "Notes", "Rerun notes"]
    );
    assert_eq!(g.store.suggest_tags("", 2)?.len(), 2);
    Ok(())
}

#[test]
fn tag_suggestions_rank_untracked_tags_by_use_and_filter_by_name() -> Result<()> {
    let mut g = Graph::new()?;
    let notes = g.page("Notes")?;
    g.block(notes, None, "TODO a #errands")?;
    g.block(notes, None, "TODO b #errands")?;
    g.block(notes, None, "note #reading")?;
    g.block(notes, None, "TODO c #Work")?;
    g.block(notes, None, "TODO d #Work")?;
    g.block(notes, None, "TODO e #Work")?;
    let gone = g.block(notes, None, "old #archive")?;
    g.store.apply_ops(
        &[Op::DeleteBlock {
            id: gone,
            expected_version: None,
        }],
        &meta(),
    )?;
    g.page("linked only")?;
    g.block(notes, None, "see [[linked only]]")?;
    let work = g.store.get_page_by_title("Work")?.context("work")?.id;

    let titles = |g: &Graph, query: &str| -> Result<Vec<(String, u32)>> {
        Ok(g.store
            .tag_suggestions(query, 10)?
            .into_iter()
            .map(|s| (s.page.title, s.uses))
            .collect())
    };
    assert_eq!(
        titles(&g, "")?,
        vec![
            ("Work".to_string(), 3),
            ("errands".to_string(), 2),
            ("reading".to_string(), 1),
        ]
    );
    assert_eq!(titles(&g, "#ER")?, vec![("errands".to_string(), 2)]);
    g.track(work)?;
    assert_eq!(
        titles(&g, "")?,
        vec![("errands".to_string(), 2), ("reading".to_string(), 1)]
    );
    Ok(())
}
