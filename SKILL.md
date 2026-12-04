---
name: pith
description: Read, search, and write notes and tasks in a pith block outliner graph via the pith CLI.
---

# pith

Local-first block outliner. Use the `pith` CLI with `--origin agent --actor agent:<name>` (and `--json` or `--output json` when parsing output).

## Block syntax

- **Tasks:** start the block with an uppercase keyword: `TODO`, `DOING`, `WAITING`, `DONE`, or `CANCELED` (`LATER` and `NOW` are also recognized).
  - Markdown checkboxes (`- [ ]`, `- []`, `- [x]`, `- [X]`) passed to `pith insert` or `pith journal` are converted to `TODO` / `DONE`, but prefer writing `TODO` / `DONE` directly (especially in `pith update`).
- **Nested blocks / subtasks:** pass indented Markdown bullets (`- `, `* `, or `+ `, two spaces per level). The **first non-empty line must start with a bullet**, or the entire input becomes one flat block.
- **Links & tags:** `[[Page Title]]`, `((block-uuid))`, `#tag`, `#[[multi word tag]]`.
  - Tags on a parent block (or tracked page) automatically inherit to nested tasks below it. `[[page]]` links are mentions and do not tag tasks.
- **Properties:** `key:: value` on its own line.

## Common commands

### Read & search

```sh
pith search "roadmap" --json
pith show "Roadmap"
pith show <short-id> --depth 2
pith backlinks "Roadmap"
pith journal                    # show today's journal
pith tags                       # tracked tags with task counts
pith tasks --state todo         # filter by --tag and/or --state
```

### Write

Always set `--origin agent --actor agent:<name>` (or `PITH_ACTOR`). Use `--dry-run` to preview ops.

```sh
# Append nested tasks to today's journal (or --date YYYY-MM-DD)
pith --origin agent --actor agent:assistant journal "- TODO Ship v1 #work
  - DOING Build API
  - TODO Add tests
    - DONE Parser unit tests"

# Insert nested blocks under a page or block short-id (optional --after <sibling-id>)
pith --origin agent --actor agent:assistant insert "Roadmap" "- TODO Parent task #work
  - TODO Subtask A
  - WAITING Subtask B"

# Update, move, or soft-delete a block (agents MUST pass --expected-version from `pith show`)
pith --origin agent --actor agent:assistant update a1b2c3 "DONE Parent task #work" --expected-version 1
pith --origin agent --actor agent:assistant move a1b2c3 --to "Inbox" --expected-version 2
pith --origin agent --actor agent:assistant rm a1b2c3 --expected-version 3
```

### Review & undo

```sh
pith history --by agent:assistant --limit 10
pith undo <txn-short-id>
```

Run `pith <cmd> --help` or `pith example <cmd>` for command-specific details.
