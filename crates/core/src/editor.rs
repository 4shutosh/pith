use std::collections::{HashMap, HashSet};

use crate::api::{MarkdownNode, parse_markdown_tree};
use crate::error::{Error, Result};
use crate::id::Id;
use crate::journal::resolve_journal_date;
use crate::ops::Op;
use crate::order;
use crate::parser;
use crate::store::{Store, VisibleBlock, known_links};
use crate::tasks;
use crate::types::{ApplyResult, Block, EditOutcome, TxMeta};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DropPlacement {
    Before,
    After,
    Inside,
}

impl Store {
    pub fn start_journal(&mut self, date: Option<&str>, meta: &TxMeta) -> Result<EditOutcome> {
        let (journal_day, title) = resolve_journal_date(date)?;
        let mut ops = Vec::new();
        let page_id = match self.journal_page(date)? {
            Some(page) => page.id,
            None => {
                let id = Id::new();
                ops.push(Op::CreatePage {
                    id,
                    title,
                    journal_day: Some(journal_day),
                    document_mode: false,
                });
                id
            }
        };
        self.append_root_block(page_id, ops, "", meta)
    }

    pub fn start_page(&mut self, title: &str, meta: &TxMeta) -> Result<EditOutcome> {
        let page_id = Id::new();
        let ops = vec![Op::CreatePage {
            id: page_id,
            title: title.to_string(),
            journal_day: None,
            document_mode: false,
        }];
        self.append_root_block(page_id, ops, "", meta)
    }

    pub fn next_untitled_title(&self) -> Result<String> {
        if self.get_page_by_title("Untitled")?.is_none() {
            return Ok("Untitled".to_string());
        }
        let mut n = 2;
        loop {
            let candidate = format!("Untitled {n}");
            if self.get_page_by_title(&candidate)?.is_none() {
                return Ok(candidate);
            }
            n += 1;
        }
    }

    pub fn append_block(&mut self, page_id: Id, text: &str, meta: &TxMeta) -> Result<EditOutcome> {
        self.append_root_block(page_id, Vec::new(), text, meta)
    }

    pub fn split_block(
        &mut self,
        id: Id,
        base_version: i64,
        before: &str,
        after: &str,
        meta: &TxMeta,
    ) -> Result<EditOutcome> {
        self.split_block_with(id, base_version, before, after, false, meta)
    }

    pub fn split_block_as_child(
        &mut self,
        id: Id,
        base_version: i64,
        before: &str,
        after: &str,
        meta: &TxMeta,
    ) -> Result<EditOutcome> {
        self.split_block_with(id, base_version, before, after, true, meta)
    }

    fn split_block_with(
        &mut self,
        id: Id,
        base_version: i64,
        before: &str,
        after: &str,
        force_child: bool,
        meta: &TxMeta,
    ) -> Result<EditOutcome> {
        let block = self.live_block(id)?;
        let children = self.list_children(block.page_id, Some(id))?;
        let (parent_id, lower, upper) = if force_child || (!children.is_empty() && !block.collapsed)
        {
            (
                Some(id),
                None,
                children.first().map(|c| c.order_key.clone()),
            )
        } else {
            let siblings = self.list_children(block.page_id, block.parent_id)?;
            let next = sibling_after(&siblings, id)?;
            (block.parent_id, Some(block.order_key.clone()), next)
        };

        let new_id = Id::new();
        let ops = vec![
            Op::UpdateBlock {
                id,
                content: before.to_string(),
                expected_version: Some(base_version),
            },
            Op::InsertBlock {
                id: new_id,
                page_id: block.page_id,
                parent_id,
                order_key: order::between(lower.as_deref(), upper.as_deref())?,
                content: self.pin_links(after, &[id])?,
            },
        ];
        let result = self.apply_ops(&ops, meta)?;
        Ok(EditOutcome {
            result,
            focus_block: new_id,
            cursor: Some(0),
        })
    }

    pub fn merge_into_previous(
        &mut self,
        id: Id,
        base_version: i64,
        text: &str,
        meta: &TxMeta,
    ) -> Result<Option<EditOutcome>> {
        let block = self.live_block(id)?;
        if !self.list_children(block.page_id, Some(id))?.is_empty() {
            return Ok(None);
        }
        let visible = self.visible_blocks(block.page_id)?;
        let position = visible
            .iter()
            .position(|v| v.block.id == id)
            .ok_or(Error::NotFound(id))?;
        let Some(previous) = position.checked_sub(1).map(|p| visible[p].block.clone()) else {
            return Ok(None);
        };

        let previous_text = self.render_content(&previous.content)?;
        let cursor = previous_text.chars().count() as u32;
        let mut ops = Vec::new();
        if !text.is_empty() {
            ops.push(Op::UpdateBlock {
                id: previous.id,
                content: format!("{previous_text}{}", self.pin_links(text, &[id])?),
                expected_version: Some(previous.version),
            });
        }
        ops.push(Op::DeleteBlock {
            id,
            expected_version: Some(base_version),
        });
        let result = self.apply_ops(&ops, meta)?;
        Ok(Some(EditOutcome {
            result,
            focus_block: previous.id,
            cursor: Some(cursor),
        }))
    }

    pub fn delete_forward_at_end(
        &mut self,
        id: Id,
        base_version: i64,
        content: &str,
        meta: &TxMeta,
    ) -> Result<Option<EditOutcome>> {
        let block = self.live_block(id)?;
        let visible = self.visible_blocks_containing(&block)?;
        let position = visible
            .iter()
            .position(|v| v.block.id == id)
            .ok_or(Error::NotFound(id))?;
        let Some(next) = visible.get(position + 1).map(|v| v.block.clone()) else {
            return Ok(None);
        };
        if !self.list_children(next.page_id, Some(next.id))?.is_empty() {
            return Ok(None);
        }

        let next_text = self.render_content(&next.content)?;
        let cursor = content.chars().count() as u32;
        let combined = format!(
            "{}{}",
            self.pin_links(content, &[id])?,
            self.pin_links(&next_text, &[next.id])?
        );
        let ops = vec![
            Op::UpdateBlock {
                id,
                content: combined,
                expected_version: Some(base_version),
            },
            Op::DeleteBlock {
                id: next.id,
                expected_version: Some(next.version),
            },
        ];
        let result = self.apply_ops(&ops, meta)?;
        Ok(Some(EditOutcome {
            result,
            focus_block: id,
            cursor: Some(cursor),
        }))
    }

    pub fn indent_block(
        &mut self,
        id: Id,
        base_version: i64,
        meta: &TxMeta,
    ) -> Result<Option<EditOutcome>> {
        let block = self.live_block(id)?;
        let siblings = self.list_children(block.page_id, block.parent_id)?;
        let position = sibling_position(&siblings, id)?;
        let Some(new_parent) = position.checked_sub(1).map(|p| siblings[p].clone()) else {
            return Ok(None);
        };

        let last_child_key = self
            .list_children(block.page_id, Some(new_parent.id))?
            .last()
            .map(|b| b.order_key.clone());
        let mut ops = Vec::new();
        if new_parent.collapsed {
            ops.push(Op::SetCollapsed {
                id: new_parent.id,
                collapsed: false,
            });
        }
        ops.push(Op::MoveBlock {
            id,
            page_id: block.page_id,
            parent_id: Some(new_parent.id),
            order_key: order::between(last_child_key.as_deref(), None)?,
            expected_version: Some(base_version),
        });
        let result = self.apply_ops(&ops, meta)?;
        Ok(Some(EditOutcome {
            result,
            focus_block: id,
            cursor: None,
        }))
    }

    pub fn outdent_block(
        &mut self,
        id: Id,
        base_version: i64,
        meta: &TxMeta,
    ) -> Result<Option<EditOutcome>> {
        let block = self.live_block(id)?;
        let Some(parent_id) = block.parent_id else {
            return Ok(None);
        };
        let parent = self.live_block(parent_id)?;
        let parent_siblings = self.list_children(block.page_id, parent.parent_id)?;
        let next = sibling_after(&parent_siblings, parent.id)?;

        let ops = vec![Op::MoveBlock {
            id,
            page_id: block.page_id,
            parent_id: parent.parent_id,
            order_key: order::between(Some(&parent.order_key), next.as_deref())?,
            expected_version: Some(base_version),
        }];
        let result = self.apply_ops(&ops, meta)?;
        Ok(Some(EditOutcome {
            result,
            focus_block: id,
            cursor: None,
        }))
    }

    pub fn cycle_task(&mut self, id: Id, base_version: i64, meta: &TxMeta) -> Result<EditOutcome> {
        self.set_task_state_with(id, base_version, meta, next_task_state)
    }

    pub fn toggle_task_done(
        &mut self,
        id: Id,
        base_version: i64,
        meta: &TxMeta,
    ) -> Result<EditOutcome> {
        self.set_task_state_with(id, base_version, meta, |current| match current {
            Some("DONE") => Some("TODO"),
            _ => Some("DONE"),
        })
    }

    pub fn backspace_at_start(
        &mut self,
        id: Id,
        base_version: i64,
        content: &str,
        text: &str,
        meta: &TxMeta,
    ) -> Result<Option<EditOutcome>> {
        if parser::parse_task_state(content).is_none() {
            return self.merge_into_previous(id, base_version, text, meta);
        }
        let cleared = parser::set_task_state_in_content(content, None);
        let result = self.apply_ops(
            &[Op::UpdateBlock {
                id,
                content: self.pin_links(&cleared, &[id])?,
                expected_version: Some(base_version),
            }],
            meta,
        )?;
        Ok(Some(EditOutcome {
            result,
            focus_block: id,
            cursor: Some(0),
        }))
    }

    pub fn expand_block_selection(&self, page_id: Id, selected: &[Id]) -> Result<Vec<Id>> {
        let mut chains = Vec::with_capacity(selected.len());
        for id in selected {
            let mut chain = Vec::new();
            let mut parent = self.live_block(*id)?.parent_id;
            while let Some(current) = parent {
                chain.push(current);
                parent = self.live_block(current)?.parent_id;
            }
            chains.push(chain);
        }
        let Some((first, rest)) = chains.split_first() else {
            return Ok(Vec::new());
        };
        if let Some(common) = first
            .iter()
            .find(|candidate| rest.iter().all(|chain| chain.contains(candidate)))
        {
            return Ok(vec![*common]);
        }
        Ok(self
            .list_children(page_id, None)?
            .into_iter()
            .map(|block| block.id)
            .collect())
    }

    pub fn add_task_tag(
        &mut self,
        id: Id,
        base_version: i64,
        tag: Id,
        meta: &TxMeta,
    ) -> Result<EditOutcome> {
        let block = self.live_task(id)?;
        self.tracked_tag(tag)?;
        let has_it = self.task_tags(id)?.is_some_and(|current| current.has(tag));
        let content = (!has_it).then(|| tasks::with_tag_added(&block.content, tag));
        self.write_task_text(id, base_version, content, meta)
    }

    pub fn remove_task_tag(
        &mut self,
        id: Id,
        base_version: i64,
        tag: Id,
        meta: &TxMeta,
    ) -> Result<EditOutcome> {
        let block = self.live_task(id)?;
        let tracking = self.tracked_tag(tag)?;
        let content = if tasks::own_tracked_tags(&block.content, &tracking.tracked).contains(&tag) {
            let title = self.get_page(tag)?.ok_or(Error::NotFound(tag))?.title;
            Some(tasks::with_tag_removed(
                &block.content,
                tag,
                &title,
                &tracking.tracked,
            ))
        } else {
            None
        };
        self.write_task_text(id, base_version, content, meta)
    }

    pub fn set_task_state(
        &mut self,
        id: Id,
        base_version: i64,
        state: Option<tasks::TaskState>,
        meta: &TxMeta,
    ) -> Result<EditOutcome> {
        self.set_task_state_with(id, base_version, meta, |_| {
            state.map(tasks::TaskState::keyword)
        })
    }

    fn live_task(&self, id: Id) -> Result<Block> {
        let block = self.live_block(id)?;
        if parser::parse_task_state(&block.content).is_none() {
            return Err(Error::NotATask(id));
        }
        Ok(block)
    }

    fn tracked_tag(&self, tag: Id) -> Result<tasks::Tracking> {
        let tracking = self.tag_tracking()?;
        if !tracking.tracked.contains(&tag) {
            return Err(Error::TagNotTracked(tag));
        }
        Ok(tracking)
    }

    fn write_task_text(
        &mut self,
        id: Id,
        base_version: i64,
        content: Option<String>,
        meta: &TxMeta,
    ) -> Result<EditOutcome> {
        let ops: Vec<Op> = content
            .into_iter()
            .map(|content| Op::UpdateBlock {
                id,
                content,
                expected_version: Some(base_version),
            })
            .collect();
        Ok(EditOutcome {
            result: self.apply_ops(&ops, meta)?,
            focus_block: id,
            cursor: None,
        })
    }

    fn set_task_state_with(
        &mut self,
        id: Id,
        base_version: i64,
        meta: &TxMeta,
        next: impl Fn(Option<&str>) -> Option<&'static str>,
    ) -> Result<EditOutcome> {
        let block = self.live_block(id)?;
        let rendered = self.render_content(&block.content)?;
        let current = parser::parse_task_state(&rendered);
        let content = parser::set_task_state_in_content(&rendered, next(current.as_deref()));
        let result = self.apply_ops(
            &[Op::UpdateBlock {
                id,
                content,
                expected_version: Some(base_version),
            }],
            meta,
        )?;
        Ok(EditOutcome {
            result,
            focus_block: id,
            cursor: None,
        })
    }

    fn append_root_block(
        &mut self,
        page_id: Id,
        mut ops: Vec<Op>,
        text: &str,
        meta: &TxMeta,
    ) -> Result<EditOutcome> {
        let last_key = self
            .list_children(page_id, None)?
            .last()
            .map(|b| b.order_key.clone());
        let id = Id::new();
        ops.push(Op::InsertBlock {
            id,
            page_id,
            parent_id: None,
            order_key: order::between(last_key.as_deref(), None)?,
            content: text.to_string(),
        });
        let result = self.apply_ops(&ops, meta)?;
        Ok(EditOutcome {
            result,
            focus_block: id,
            cursor: Some(text.chars().count() as u32),
        })
    }

    pub fn move_block_up(
        &mut self,
        id: Id,
        base_version: i64,
        meta: &TxMeta,
    ) -> Result<Option<EditOutcome>> {
        let block = self.live_block(id)?;
        let siblings = self.list_children(block.page_id, block.parent_id)?;
        let position = sibling_position(&siblings, id)?;
        if position == 0 {
            return Ok(None);
        }
        let lower = position
            .checked_sub(2)
            .map(|p| siblings[p].order_key.clone());
        let upper = siblings[position - 1].order_key.clone();
        self.move_among_siblings(&block, base_version, lower.as_deref(), Some(&upper), meta)
    }

    pub fn move_block_down(
        &mut self,
        id: Id,
        base_version: i64,
        meta: &TxMeta,
    ) -> Result<Option<EditOutcome>> {
        let block = self.live_block(id)?;
        let siblings = self.list_children(block.page_id, block.parent_id)?;
        let position = sibling_position(&siblings, id)?;
        let Some(next) = siblings.get(position + 1) else {
            return Ok(None);
        };
        let upper = siblings.get(position + 2).map(|b| b.order_key.clone());
        self.move_among_siblings(
            &block,
            base_version,
            Some(&next.order_key),
            upper.as_deref(),
            meta,
        )
    }

    fn move_among_siblings(
        &mut self,
        block: &Block,
        base_version: i64,
        lower: Option<&str>,
        upper: Option<&str>,
        meta: &TxMeta,
    ) -> Result<Option<EditOutcome>> {
        let result = self.apply_ops(
            &[Op::MoveBlock {
                id: block.id,
                page_id: block.page_id,
                parent_id: block.parent_id,
                order_key: order::between(lower, upper)?,
                expected_version: Some(base_version),
            }],
            meta,
        )?;
        Ok(Some(EditOutcome {
            result,
            focus_block: block.id,
            cursor: None,
        }))
    }

    pub fn reveal_block(&mut self, id: Id, meta: &TxMeta) -> Result<u64> {
        Ok(self.reveal_block_location(id, meta)?.visible_index)
    }

    pub fn reveal_block_location(
        &mut self,
        id: Id,
        meta: &TxMeta,
    ) -> Result<crate::types::BlockLocation> {
        let block = self.live_block(id)?;
        let mut expand = Vec::new();
        let mut parent = block.parent_id;
        while let Some(parent_id) = parent {
            let ancestor = self.live_block(parent_id)?;
            if ancestor.collapsed {
                expand.push(Op::SetCollapsed {
                    id: ancestor.id,
                    collapsed: false,
                });
            }
            parent = ancestor.parent_id;
        }
        if !expand.is_empty() {
            self.apply_ops(&expand, meta)?;
        }
        let visible_index = self.visible_index(id)?.ok_or(Error::NotFound(id))?;
        Ok(crate::types::BlockLocation {
            page_id: block.page_id,
            visible_index,
        })
    }

    pub fn set_all_collapsed(
        &mut self,
        page_id: Id,
        root_block_id: Option<Id>,
        collapsed: bool,
        meta: &TxMeta,
    ) -> Result<u32> {
        let live_blocks = self.list_live_blocks(page_id)?;
        let mut has_children: HashSet<Id> = HashSet::new();
        for block in &live_blocks {
            if let Some(pid) = block.parent_id {
                has_children.insert(pid);
            }
        }
        let in_scope: HashSet<Id> = match root_block_id {
            Some(root_id) => {
                let mut by_parent: HashMap<Option<Id>, Vec<Id>> = HashMap::new();
                for block in &live_blocks {
                    by_parent.entry(block.parent_id).or_default().push(block.id);
                }
                let mut scope = HashSet::new();
                let mut stack: Vec<Id> = by_parent.get(&Some(root_id)).cloned().unwrap_or_default();
                while let Some(id) = stack.pop() {
                    if scope.insert(id)
                        && let Some(kids) = by_parent.get(&Some(id))
                    {
                        stack.extend(kids.iter().copied());
                    }
                }
                scope
            }
            None => live_blocks.iter().map(|b| b.id).collect(),
        };
        let ops: Vec<Op> = live_blocks
            .iter()
            .filter(|b| {
                in_scope.contains(&b.id) && has_children.contains(&b.id) && b.collapsed != collapsed
            })
            .map(|b| Op::SetCollapsed {
                id: b.id,
                collapsed,
            })
            .collect();
        let count = ops.len() as u32;
        if !ops.is_empty() {
            self.apply_ops(&ops, meta)?;
        }
        Ok(count)
    }

    pub fn link_unlinked_reference(
        &mut self,
        block_id: Id,
        target_page_id: Id,
        meta: &TxMeta,
    ) -> Result<Option<ApplyResult>> {
        let block = self.live_block(block_id)?;
        let Some(page) = self.get_page(target_page_id)? else {
            return Ok(None);
        };
        if page.deleted_at.is_some() {
            return Ok(None);
        }
        let rendered = self.render_content(&block.content)?;
        let Some((byte_start, byte_end, _, _)) =
            parser::find_unlinked_match(&rendered, &page.title)
        else {
            return Ok(None);
        };
        let mut updated = String::with_capacity(rendered.len() + 4);
        updated.push_str(&rendered[..byte_start]);
        updated.push_str(&format!("[[{target_page_id}]]"));
        updated.push_str(&rendered[byte_end..]);
        let content = self.pin_links(&updated, &[block_id])?;
        let result = self.apply_ops(
            &[Op::UpdateBlock {
                id: block_id,
                content,
                expected_version: Some(block.version),
            }],
            meta,
        )?;
        Ok(Some(result))
    }

    pub fn paste_text(
        &mut self,
        id: Id,
        base_version: i64,
        before: &str,
        after: &str,
        pasted: &str,
        meta: &TxMeta,
    ) -> Result<Option<EditOutcome>> {
        let mut nodes = parse_paste(pasted);
        if nodes.len() < 2 && nodes.iter().all(|n| n.children.is_empty()) {
            return Ok(None);
        }
        let block = self.live_block(id)?;
        let first = nodes.remove(0);
        let mut ops = Vec::new();
        let mut focus = (id, 0usize);

        let first_children_upper = self
            .list_children(block.page_id, Some(id))?
            .first()
            .map(|b| b.order_key.clone());
        let mut first_text = format!("{before}{}", first.content);
        if nodes.is_empty() && first.children.is_empty() {
            first_text.push_str(after);
        }
        focus.1 = before.chars().count() + first.content.chars().count();
        insert_tree(
            &first.children,
            block.page_id,
            Some(id),
            None,
            first_children_upper.as_deref(),
            &mut ops,
        )?;

        let siblings = self.list_children(block.page_id, block.parent_id)?;
        let upper = sibling_after(&siblings, id)?;
        let mut lower = block.order_key.clone();
        let count = nodes.len();
        for (index, node) in nodes.into_iter().enumerate() {
            let key = order::between(Some(&lower), upper.as_deref())?;
            let node_id = Id::new();
            let is_last = index + 1 == count;
            let content = if is_last {
                format!("{}{after}", node.content)
            } else {
                node.content.clone()
            };
            ops.push(Op::InsertBlock {
                id: node_id,
                page_id: block.page_id,
                parent_id: block.parent_id,
                order_key: key.clone(),
                content,
            });
            insert_tree(
                &node.children,
                block.page_id,
                Some(node_id),
                None,
                None,
                &mut ops,
            )?;
            if is_last {
                focus = (node_id, node.content.chars().count());
            }
            lower = key;
        }
        if count == 0 && !first.children.is_empty() {
            first_text.push_str(after);
        }

        ops.insert(
            0,
            Op::UpdateBlock {
                id,
                content: first_text,
                expected_version: Some(base_version),
            },
        );
        let result = self.apply_ops(&ops, meta)?;
        Ok(Some(EditOutcome {
            result,
            focus_block: focus.0,
            cursor: Some(focus.1 as u32),
        }))
    }

    pub fn subtree_markdown(&self, id: Id) -> Result<String> {
        let block = self.live_block(id)?;
        let mut lines = Vec::new();
        self.write_markdown(&block, 0, &mut lines)?;
        Ok(lines.join("\n"))
    }

    #[allow(clippy::too_many_arguments)]
    pub fn run_slash_command(
        &mut self,
        id: Id,
        base_version: i64,
        text: &str,
        caret: usize,
        command: parser::SlashCommand,
        clock: &parser::SlashClock<'_>,
        meta: &TxMeta,
    ) -> Result<Option<EditOutcome>> {
        let Some((content, cursor)) = parser::apply_slash_command(text, caret, command, clock)
        else {
            return Ok(None);
        };
        let result = self.apply_ops(
            &[Op::UpdateBlock {
                id,
                content,
                expected_version: Some(base_version),
            }],
            meta,
        )?;
        Ok(Some(EditOutcome {
            result,
            focus_block: id,
            cursor: Some(cursor as u32),
        }))
    }

    pub fn blocks_markdown(&self, ids: &[Id]) -> Result<String> {
        let roots = self.selected_roots_in_order(ids)?;
        let mut lines = Vec::new();
        for root in &roots {
            self.write_markdown(root, 0, &mut lines)?;
        }
        Ok(lines.join("\n"))
    }

    pub fn delete_blocks(&mut self, ids: &[Id], meta: &TxMeta) -> Result<Option<ApplyResult>> {
        let roots = self.selected_roots_in_order(ids)?;
        if roots.is_empty() {
            return Ok(None);
        }
        let ops: Vec<Op> = roots
            .iter()
            .map(|b| Op::DeleteBlock {
                id: b.id,
                expected_version: Some(b.version),
            })
            .collect();
        Ok(Some(self.apply_ops(&ops, meta)?))
    }

    pub fn indent_blocks(&mut self, ids: &[Id], meta: &TxMeta) -> Result<Option<ApplyResult>> {
        let roots = self.selected_roots_in_order(ids)?;
        if roots.is_empty() {
            return Ok(None);
        }
        let page_id = roots[0].page_id;
        let root_set: HashSet<Id> = roots.iter().map(|b| b.id).collect();
        let mut parent_order: Vec<Option<Id>> = Vec::new();
        let mut seen_parents: HashSet<Option<Id>> = HashSet::new();
        for root in &roots {
            if seen_parents.insert(root.parent_id) {
                parent_order.push(root.parent_id);
            }
        }

        let mut ops = Vec::new();
        let mut expanded: HashSet<Id> = HashSet::new();
        let mut last_child_key: HashMap<Id, Option<String>> = HashMap::new();

        for parent_id in parent_order {
            let siblings = self.list_children(page_id, parent_id)?;
            let mut last_unselected: Option<Block> = None;
            for sibling in &siblings {
                if root_set.contains(&sibling.id) {
                    if let Some(target) = &last_unselected {
                        if target.collapsed && expanded.insert(target.id) {
                            ops.push(Op::SetCollapsed {
                                id: target.id,
                                collapsed: false,
                            });
                        }
                        let lower = match last_child_key.get(&target.id) {
                            Some(existing) => existing.clone(),
                            None => self
                                .list_children(page_id, Some(target.id))?
                                .last()
                                .map(|b| b.order_key.clone()),
                        };
                        let key = order::between(lower.as_deref(), None)?;
                        last_child_key.insert(target.id, Some(key.clone()));
                        ops.push(Op::MoveBlock {
                            id: sibling.id,
                            page_id,
                            parent_id: Some(target.id),
                            order_key: key,
                            expected_version: Some(sibling.version),
                        });
                    }
                } else {
                    last_unselected = Some(sibling.clone());
                }
            }
        }

        if ops.is_empty() {
            return Ok(None);
        }
        Ok(Some(self.apply_ops(&ops, meta)?))
    }

    pub fn outdent_blocks(&mut self, ids: &[Id], meta: &TxMeta) -> Result<Option<ApplyResult>> {
        let roots = self.selected_roots_in_order(ids)?;
        if roots.is_empty() {
            return Ok(None);
        }
        let page_id = roots[0].page_id;
        let mut groups: Vec<(Id, Vec<Block>)> = Vec::new();
        for root in roots {
            let Some(parent_id) = root.parent_id else {
                continue;
            };
            if let Some((_, list)) = groups.iter_mut().find(|(p, _)| *p == parent_id) {
                list.push(root);
            } else {
                groups.push((parent_id, vec![root]));
            }
        }

        let mut ops = Vec::new();
        for (parent_id, children) in groups {
            let parent = self.live_block(parent_id)?;
            let parent_siblings = self.list_children(page_id, parent.parent_id)?;
            let upper = sibling_after(&parent_siblings, parent.id)?;
            let mut lower = parent.order_key.clone();
            for child in children {
                let key = order::between(Some(&lower), upper.as_deref())?;
                ops.push(Op::MoveBlock {
                    id: child.id,
                    page_id,
                    parent_id: parent.parent_id,
                    order_key: key.clone(),
                    expected_version: Some(child.version),
                });
                lower = key;
            }
        }

        if ops.is_empty() {
            return Ok(None);
        }
        Ok(Some(self.apply_ops(&ops, meta)?))
    }

    pub fn move_blocks_up(&mut self, ids: &[Id], meta: &TxMeta) -> Result<Option<ApplyResult>> {
        self.move_blocks_vertical(ids, true, meta)
    }

    pub fn move_blocks_down(&mut self, ids: &[Id], meta: &TxMeta) -> Result<Option<ApplyResult>> {
        self.move_blocks_vertical(ids, false, meta)
    }

    pub fn move_blocks_to_target(
        &mut self,
        ids: &[Id],
        target_id: Id,
        placement: DropPlacement,
        meta: &TxMeta,
    ) -> Result<Option<ApplyResult>> {
        let roots = self.selected_roots_in_order(ids)?;
        if roots.is_empty() {
            return Ok(None);
        }
        let root_set: HashSet<Id> = roots.iter().map(|b| b.id).collect();
        let target = self.live_block(target_id)?;

        let mut ancestor = Some(target.id);
        while let Some(current) = ancestor {
            if root_set.contains(&current) {
                return Ok(None);
            }
            ancestor = self.live_block(current)?.parent_id;
        }

        let dest_page_id = target.page_id;
        let (dest_parent_id, lower, upper, expand_target) = match placement {
            DropPlacement::Before => {
                let siblings = self.list_children(dest_page_id, target.parent_id)?;
                let target_pos = sibling_position(&siblings, target.id)?;
                if target_pos >= roots.len()
                    && siblings[target_pos - roots.len()..target_pos]
                        .iter()
                        .zip(&roots)
                        .all(|(s, r)| s.id == r.id)
                {
                    return Ok(None);
                }
                let remaining: Vec<&Block> = siblings
                    .iter()
                    .filter(|b| !root_set.contains(&b.id))
                    .collect();
                let pos = remaining
                    .iter()
                    .position(|b| b.id == target.id)
                    .ok_or(Error::NotFound(target.id))?;
                let lower = pos.checked_sub(1).map(|i| remaining[i].order_key.clone());
                (
                    target.parent_id,
                    lower,
                    Some(target.order_key.clone()),
                    false,
                )
            }
            DropPlacement::After => {
                let siblings = self.list_children(dest_page_id, target.parent_id)?;
                let target_pos = sibling_position(&siblings, target.id)?;
                if target_pos + 1 + roots.len() <= siblings.len()
                    && siblings[target_pos + 1..target_pos + 1 + roots.len()]
                        .iter()
                        .zip(&roots)
                        .all(|(s, r)| s.id == r.id)
                {
                    return Ok(None);
                }
                let remaining: Vec<&Block> = siblings
                    .iter()
                    .filter(|b| !root_set.contains(&b.id))
                    .collect();
                let pos = remaining
                    .iter()
                    .position(|b| b.id == target.id)
                    .ok_or(Error::NotFound(target.id))?;
                let upper = remaining.get(pos + 1).map(|b| b.order_key.clone());
                (
                    target.parent_id,
                    Some(target.order_key.clone()),
                    upper,
                    false,
                )
            }
            DropPlacement::Inside => {
                let children = self.list_children(dest_page_id, Some(target.id))?;
                if !target.collapsed
                    && children.len() >= roots.len()
                    && children[..roots.len()]
                        .iter()
                        .zip(&roots)
                        .all(|(c, r)| c.id == r.id)
                {
                    return Ok(None);
                }
                let remaining: Vec<&Block> = children
                    .iter()
                    .filter(|b| !root_set.contains(&b.id))
                    .collect();
                let upper = remaining.first().map(|b| b.order_key.clone());
                (Some(target.id), None, upper, target.collapsed)
            }
        };

        let mut ops = Vec::with_capacity(roots.len() + usize::from(expand_target));
        if expand_target {
            ops.push(Op::SetCollapsed {
                id: target.id,
                collapsed: false,
            });
        }
        let mut prev = lower;
        for root in &roots {
            let key = order::between(prev.as_deref(), upper.as_deref())?;
            ops.push(Op::MoveBlock {
                id: root.id,
                page_id: dest_page_id,
                parent_id: dest_parent_id,
                order_key: key.clone(),
                expected_version: Some(root.version),
            });
            prev = Some(key);
        }
        Ok(Some(self.apply_ops(&ops, meta)?))
    }

    fn move_blocks_vertical(
        &mut self,
        ids: &[Id],
        up: bool,
        meta: &TxMeta,
    ) -> Result<Option<ApplyResult>> {
        let roots = self.selected_roots_in_order(ids)?;
        if roots.is_empty() {
            return Ok(None);
        }
        let page_id = roots[0].page_id;
        let root_set: HashSet<Id> = roots.iter().map(|b| b.id).collect();
        let mut parent_order: Vec<Option<Id>> = Vec::new();
        let mut seen_parents: HashSet<Option<Id>> = HashSet::new();
        for root in &roots {
            if seen_parents.insert(root.parent_id) {
                parent_order.push(root.parent_id);
            }
        }

        let mut ops = Vec::new();
        for parent_id in parent_order {
            let siblings = self.list_children(page_id, parent_id)?;
            let mut i = 0;
            while i < siblings.len() {
                if !root_set.contains(&siblings[i].id) {
                    i += 1;
                    continue;
                }
                let start = i;
                while i + 1 < siblings.len() && root_set.contains(&siblings[i + 1].id) {
                    i += 1;
                }
                let end = i;
                if up && start > 0 {
                    let displaced = &siblings[start - 1];
                    let lower = Some(siblings[end].order_key.as_str());
                    let upper = siblings.get(end + 1).map(|b| b.order_key.as_str());
                    ops.push(Op::MoveBlock {
                        id: displaced.id,
                        page_id,
                        parent_id,
                        order_key: order::between(lower, upper)?,
                        expected_version: Some(displaced.version),
                    });
                } else if !up && end + 1 < siblings.len() {
                    let displaced = &siblings[end + 1];
                    let lower = start.checked_sub(1).map(|p| siblings[p].order_key.as_str());
                    let upper = Some(siblings[start].order_key.as_str());
                    ops.push(Op::MoveBlock {
                        id: displaced.id,
                        page_id,
                        parent_id,
                        order_key: order::between(lower, upper)?,
                        expected_version: Some(displaced.version),
                    });
                }
                i += 1;
            }
        }

        if ops.is_empty() {
            return Ok(None);
        }
        Ok(Some(self.apply_ops(&ops, meta)?))
    }

    pub fn cycle_tasks(&mut self, ids: &[Id], meta: &TxMeta) -> Result<Option<ApplyResult>> {
        let blocks = self.selected_blocks_in_order(ids)?;
        if blocks.is_empty() {
            return Ok(None);
        }
        let first_rendered = self.render_content(&blocks[0].content)?;
        let next = next_task_state(parser::parse_task_state(&first_rendered).as_deref());
        let mut ops = Vec::with_capacity(blocks.len());
        for block in &blocks {
            let rendered = self.render_content(&block.content)?;
            let updated = parser::set_task_state_in_content(&rendered, next);
            ops.push(Op::UpdateBlock {
                id: block.id,
                content: self.pin_links(&updated, &[block.id])?,
                expected_version: Some(block.version),
            });
        }
        Ok(Some(self.apply_ops(&ops, meta)?))
    }

    fn visible_blocks_containing(&self, block: &Block) -> Result<Vec<VisibleBlock>> {
        let visible = self.visible_blocks(block.page_id)?;
        if visible.iter().any(|v| v.block.id == block.id) {
            return Ok(visible);
        }
        let mut ancestor_id = block.parent_id;
        while let Some(current_id) = ancestor_id {
            let ancestor = self.live_block(current_id)?;
            if ancestor.collapsed {
                return self.walk_tree(block.page_id, Some(ancestor.id), false);
            }
            ancestor_id = ancestor.parent_id;
        }
        self.walk_tree(block.page_id, None, true)
    }

    fn selected_roots_in_order(&self, ids: &[Id]) -> Result<Vec<Block>> {
        self.collect_selected_in_order(ids, true)
    }

    fn selected_blocks_in_order(&self, ids: &[Id]) -> Result<Vec<Block>> {
        self.collect_selected_in_order(ids, false)
    }

    fn collect_selected_in_order(&self, ids: &[Id], roots_only: bool) -> Result<Vec<Block>> {
        if ids.is_empty() {
            return Ok(Vec::new());
        }
        let mut wanted = HashSet::with_capacity(ids.len());
        let mut page_id = None;
        for &id in ids {
            let block = self.live_block(id)?;
            let expected = *page_id.get_or_insert(block.page_id);
            if block.page_id != expected {
                return Err(Error::BlocksOnDifferentPages {
                    block_id: id,
                    page_id: expected,
                });
            }
            wanted.insert(id);
        }
        let mut out = Vec::new();
        if let Some(pid) = page_id {
            self.walk_selected(pid, None, &wanted, roots_only, &mut out)?;
        }
        Ok(out)
    }

    fn walk_selected(
        &self,
        page_id: Id,
        parent_id: Option<Id>,
        wanted: &HashSet<Id>,
        roots_only: bool,
        out: &mut Vec<Block>,
    ) -> Result<()> {
        for child in self.list_children(page_id, parent_id)? {
            let matched = wanted.contains(&child.id);
            let child_id = child.id;
            if matched {
                out.push(child);
                if roots_only {
                    continue;
                }
            }
            self.walk_selected(page_id, Some(child_id), wanted, roots_only, out)?;
        }
        Ok(())
    }

    fn write_markdown(&self, block: &Block, depth: usize, lines: &mut Vec<String>) -> Result<()> {
        let indent = "  ".repeat(depth);
        let rendered = self.render_content(&block.content)?;
        let mut content_lines = rendered.lines();
        lines.push(format!(
            "{indent}- {}",
            content_lines.next().unwrap_or_default()
        ));
        for line in content_lines {
            lines.push(format!("{indent}  {line}"));
        }
        for child in self.list_children(block.page_id, Some(block.id))? {
            self.write_markdown(&child, depth + 1, lines)?;
        }
        Ok(())
    }

    pub(crate) fn pin_links(&self, text: &str, blocks: &[Id]) -> Result<String> {
        let known = known_links(self.conn(), blocks)?;
        Ok(parser::pin_known_titles(text, |title| {
            known.get(&title.to_lowercase()).copied()
        }))
    }

    fn live_block(&self, id: Id) -> Result<Block> {
        let block = self.get_block(id)?.ok_or(Error::NotFound(id))?;
        if block.deleted_at.is_some() {
            return Err(Error::DeletedEntity(id));
        }
        Ok(block)
    }
}

fn sibling_position(siblings: &[Block], id: Id) -> Result<usize> {
    siblings
        .iter()
        .position(|b| b.id == id)
        .ok_or(Error::NotFound(id))
}

fn sibling_after(siblings: &[Block], id: Id) -> Result<Option<String>> {
    let position = sibling_position(siblings, id)?;
    Ok(siblings.get(position + 1).map(|b| b.order_key.clone()))
}

pub fn next_task_state(current: Option<&str>) -> Option<&'static str> {
    match current {
        None => Some("TODO"),
        Some("TODO") => Some("DOING"),
        Some("DOING") | Some("NOW") => Some("DONE"),
        Some(_) => Some("TODO"),
    }
}

pub fn parse_paste(text: &str) -> Vec<MarkdownNode> {
    let has_bullets = text
        .lines()
        .find(|l| !l.trim().is_empty())
        .is_some_and(|l| parser::bullet_content(l.trim_start()).is_some());
    if has_bullets {
        return parse_markdown_tree(text).unwrap_or_default();
    }
    let normalized = text.replace("\r\n", "\n");
    normalized
        .split("\n\n")
        .map(str::trim)
        .filter(|p| !p.is_empty())
        .map(|p| MarkdownNode {
            content: p.to_string(),
            children: Vec::new(),
        })
        .collect()
}

fn insert_tree(
    nodes: &[MarkdownNode],
    page_id: Id,
    parent_id: Option<Id>,
    lower: Option<&str>,
    upper: Option<&str>,
    ops: &mut Vec<Op>,
) -> Result<()> {
    let mut previous = lower.map(str::to_string);
    for node in nodes {
        let key = order::between(previous.as_deref(), upper)?;
        let id = Id::new();
        ops.push(Op::InsertBlock {
            id,
            page_id,
            parent_id,
            order_key: key.clone(),
            content: node.content.clone(),
        });
        insert_tree(&node.children, page_id, Some(id), None, None, ops)?;
        previous = Some(key);
    }
    Ok(())
}
