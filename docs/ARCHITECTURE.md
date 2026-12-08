# pith — Architecture

This document describes how pith is built and why. It states design rules, not a schedule.
For notes on prior art, see [research/logseq-db.md](research/logseq-db.md).

---

## 1. Core decisions

| # | Decision | Rationale |
|---|---|---|
| D1 | **Relational SQLite is the source of truth.** Real `blocks`, `pages`, `refs`, `props` tables. | Every surface (UI, CLI, MCP) reads and writes the same queryable store. There is no in-memory copy to load, keep in sync, or lose. |
| D2 | **Content is the single source for everything that can be derived from it.** Properties (`key:: value`), task state, refs and tags are parsed from block text; their tables are indexes. | One writer per fact, so text and tables can never disagree. Export is lossless because the text holds everything. |
| D3 | **Markdown is a one-way mirror plus an importer.** It is never a live source. A Markdown file opened from outside is only viewed (§3, File viewing): it is read, never written, and never enters the graph. | Files as truth force constant reconciliation between disk and DB. A derived mirror keeps zero lock-in without that cost. |
| D4 | **Refs are stored as UUIDs inside content** (`[[<uuid>]]`, `((<uuid>))`, `#[[<uuid>]]`) and rendered to titles on read. | Renames touch one row, and refs never break. |
| D5 | **One entry point for every mutation: `apply_ops(ops, TxMeta)`.** UI, CLI, MCP, importer, undo and sync all go through it. There is no other write path. | Validation, derivation, attribution and history are guaranteed for every change, with no skip flags. |
| D6 | **Each op returns its own inverse at apply time**, computed from the state it actually saw. | Inverses are exact by construction. Reconstructing them later from state diffs is fragile and grows special cases. |
| D7 | **Soft delete everywhere** (`deleted_at` tombstone). Undo of delete = restore. A GC purges tombstones *and* the history that references them, past a retention horizon. | IDs stay stable and undo of a delete is trivial. GC and history agree on what still exists. |
| D8 | **Every transaction carries `origin` + `actor` (+ `session`).** Pages and blocks carry `created_by` / `updated_by`. | Human and agent edits are always distinguishable and reviewable. |
| D9 | **Writes are conditional.** Pages and blocks have a `version`. Content and structural writes from agents (`update`, `move`, `delete`) pass `expected_version` and fail on mismatch. | An agent can never silently overwrite a change it hasn't seen. |
| D10 | **Undo history is persistent, in SQLite, and filterable by actor.** If one entry can't be applied, it is skipped; history is only trimmed by GC (D7). | Undo survives restarts and is available to every surface. A whole agent session can be reverted. |
| D11 | **Stable UUIDv7 IDs and fractional-index sibling ordering**, with a deterministic tie-break (uuid) to repair duplicate keys. | A move rewrites one row. Concurrent inserts and moves merge cleanly, which is what sync needs. |
| D12 | **No daemon.** The core is a library. Each process opens SQLite in WAL mode with `BEGIN IMMEDIATE` + `busy_timeout`. Long-lived apps detect external writes via `PRAGMA data_version` and read what changed through the change cursor (§3). | SQLite already serialises writers safely. Add a daemon only if change-notification latency demands it. |
| D13 | **Search is FTS5 with the `trigram` tokenizer, in the same database, updated synchronously in the write txn, and rebuildable from content.** The tokenizer is fixed in the schema. Page titles and block text have separate indexes: `pages_fts` holds live page titles, `blocks_fts` holds each block's own text with `[[page]]`/`#tag` UUIDs rendered to titles; `((block refs))` are neither expanded nor indexed. FTS only gathers candidates; the core then ranks page hits and line hits together in one list by an integer score (`ranking.rs`): how the query matches (exact > prefix > a word start > every word starting a word > substring), plus a bonus for page titles, a capped bonus for backlinks and a small one for recent edits, with ties broken by shorter text, then title, then id. Words of a query spread across lines of one block still find that block once. A line hit carries its breadcrumb (page and ancestor blocks), its page's journal day, the line split into highlighted and plain segments with `[[ ]]` removed, and the cursor offset of the match in the stored content (in Unicode scalars, the unit for every text offset the core exchanges); every hit carries its score. App commands are scored on the same scale (`command_score`), so the palette can merge them with hits. `search_context` returns a block with its neighbours in outline order, collapsed children included, for previews. Queries shorter than 3 characters return only page hits, by title prefix. | Trigram gives substring matches ("map" finds "Roadmap") and works for languages without word spaces. Separate title and text indexes make every page findable, including empty ones, and stop one page's blocks from crowding out results just because its title matches. Prefix lookup keeps short queries index-backed. Ranking in the core gives the CLI, agents and every app the same order, and an integer score keeps it deterministic and testable. Search is never stale. Not expanding block refs means editing a block re-indexes only that block. |

---

## 2. Data model (SQLite)

```sql
-- content
pages  (seq INTEGER PRIMARY KEY, id BLOB UNIQUE, title TEXT, title_lower TEXT, journal_day INTEGER NULL,
        document_mode INTEGER DEFAULT 0, favorite INTEGER DEFAULT 0,
        show_linked_refs INTEGER DEFAULT 1, show_unlinked_refs INTEGER DEFAULT 1,
        tracked INTEGER DEFAULT 0,       -- this page is a tag whose tasks are followed
        default_tag INTEGER DEFAULT 0,   -- tasks with no tag belong here; at most one page
        created_at, updated_at, created_by, updated_by, deleted_at NULL, version INTEGER)
  UNIQUE INDEX (title_lower) WHERE deleted_at IS NULL   -- a soft-deleted title can be reused
  UNIQUE INDEX (journal_day) WHERE deleted_at IS NULL   -- one journal page per day

blocks (seq INTEGER PRIMARY KEY, id BLOB UNIQUE, page_id BLOB, parent_id BLOB NULL, order_key TEXT,
        content TEXT,            -- raw text, refs stored as UUIDs (D4)
        collapsed INTEGER,       -- view state, see §3
        created_at, updated_at, created_by, updated_by, deleted_at NULL, version INTEGER)
  INDEX (parent_id, order_key)   -- children in order
  INDEX (page_id)

-- derived from content (D2); rows exist only for live (non-deleted) blocks
refs   (src_block BLOB, kind TEXT /* page|block|tag|prop */, target BLOB)
  INDEX (target)                 -- backlinks
props  (block_id BLOB, key TEXT, value TEXT, value_ref BLOB NULL)
  INDEX (key, value)
tasks  (block_id BLOB PK, state TEXT /* TODO|DOING|DONE|... */)
blocks_fts USING fts5(text, tokenize='trigram')    -- rowid = blocks.seq, see D13
pages_fts  USING fts5(title, tokenize='trigram')   -- rowid = pages.seq, live pages only

-- history / attribution
txns       (seq INTEGER PRIMARY KEY, id BLOB UNIQUE /* uuidv7 */, ts,
            origin TEXT /* user|agent|import|undo|sync */,
            actor TEXT /* 'me' | 'agent:claude' */, session TEXT NULL, summary TEXT,
            undoes BLOB NULL /* txn this one reverts */,
            undo_group TEXT NULL /* txns undone and redone as one step */,
            device_id BLOB NULL /* NULL = local before sync */,
            server_seq INTEGER NULL /* NULL = not yet pushed */)
  INDEX (undoes)
  UNIQUE INDEX (server_seq) WHERE server_seq IS NOT NULL
ops        (txn_id BLOB, seq INTEGER, forward JSON, inverse JSON, PRIMARY KEY (txn_id, seq))
txn_blocks (txn_id BLOB, block_id BLOB)   -- which blocks/pages each txn touched (page ids share the column)
  INDEX (block_id, txn_id)                -- undo conflict checks, per-block history
view_log   (seq INTEGER PRIMARY KEY, ts, actor TEXT, op JSON,
            id BLOB NULL /* uuidv7 */, device_id BLOB NULL, server_seq INTEGER NULL)   -- view-state ops; never undone
  UNIQUE INDEX (id) WHERE id IS NOT NULL
  UNIQUE INDEX (server_seq) WHERE server_seq IS NOT NULL

-- sync (local state, never synced directly)
sync_state     (graph_id BLOB, device_id BLOB, pulled_seq INTEGER, head_hash BLOB,
                snapshot_seq INTEGER, txn_floor INTEGER, view_floor INTEGER, rebase_epoch INTEGER)
sync_conflicts (seq INTEGER PRIMARY KEY, ts INTEGER, txn_id BLOB, kind TEXT,
                entity_id BLOB, copy_id BLOB NULL)
```

**Invariants**
- A block's `page_id` equals its parent's `page_id` for all blocks, tombstones included. A cross-page move rewrites `page_id` for the whole subtree (live and tombstoned) in the same txn.
- No cycles in `parent_id`.
- Derived rows (`refs`, `props`, `tasks`, `blocks_fts`) exist exactly for live blocks, and `pages_fts` rows exactly for live pages.
  - Tombstoning a block removes them.
  - Restoring it re-derives them.

Tags are `#name` or `#[[any name]]`. A bare `#name` must follow whitespace, an opening bracket or quote, or the start of a line, and runs until whitespace or punctuation (including Unicode quotes and CJK punctuation); letters and marks from any script belong to the tag.

Properties are intentionally simple: `key:: value`, and values may be refs. There are no typed property entities, closed value sets or class hierarchies. The schema can grow into them without changing D2.

---

## 3. Write path

```
apply_ops(ops, TxMeta{origin, actor, session, summary})
  1. validate ops (schema, ids exist, no cycles on move, expected_version)
  2. BEGIN IMMEDIATE
  3. for op in ops: apply → collect inverse                       (D6)
  4. derive for changed blocks:
       - parse content → refs, props, tasks, blocks_fts
       - [[Title]] for a page that doesn't exist yet → create_page in this txn
         (its inverse is part of the txn, so undo removes the page too)
       - tombstoned blocks → drop their derived rows; restored blocks → re-derive
       - touched pages → sync their pages_fts row
       - rename_page → re-index blocks_fts for blocks that link to that page
     bump version, stamp updated_by
  5. check invariants (§2)
  6. insert txns, ops, txn_blocks rows; view-state ops go to view_log
  7. COMMIT
```

Markdown export/mirroring runs explicitly (`pith export`) or as a debounced hook inside long-lived UI apps. It never runs as background work from short-lived CLI calls.

**Import & Export (`pith-md`).**
- **Logseq DB import:** reads the DataScript SQLite `kvs` store read-only by traversing the `eavt` B-tree from `addr = 0` and applying any unflushed WAL tail at `addr = 1`. Validates `:logseq.kv/schema-version` and fails on unknown major versions. Runs in two passes: pass 1 decodes Transit-JSON and resolves entities, trees, refs, tags, properties, tasks, headings, code blocks, quotes, collapsed state and favorites; pass 2 writes in bounded chunks through `apply_ops` with `origin=import` in topological parent-first order. Block and page `:block/uuid` values are preserved as pith IDs so `[[page]]` and `((block))` refs survive intact; user tags (`:logseq.class/Tag` without `built-in?`) become pages and `#[[uuid]]` refs, while built-in classes, views, assets, whiteboards, history, and recycled/deleted entities are skipped and counted in the report. Case-insensitive duplicate page titles are deterministically disambiguated (`Title (2)`) and reported.
- **Re-import idempotency:** before writing, existing live pages (by ID, `journal_day`, or `title_lower`) and live blocks (by ID) are matched; already-present entities are skipped without overwriting local edits, so re-importing the same source writes zero transactions.
- **Markdown export (D3):** deterministic one-way mirror producing `pages/<title>.md` (with `/` encoded as `___`) and `journals/<YYYY_MM_DD>.md`, `- ` bullets with two-space nesting, UUID refs rendered back to titles, and `id:: <uuid>` written only for blocks targeted by `((ref))`. Refuses to write into a directory containing `logseq/config.edn`.
- **Plain Markdown import:** imports a single `.md` file or recursively scans a folder (skipping hidden directories such as `.git`, `.obsidian`, `.trash` and `node_modules`) as document pages (`document_mode = true`). Leading UTF-8 BOMs are stripped; YAML frontmatter (scalars, lists and block scalars) becomes a leading `key:: value` property block (D2) alongside `pith-source:: <relative-path>`, with any unsupported frontmatter lines reported rather than dropped. Body text is split only at blank lines outside code fences (` ``` ` and `~~~`) so Markdown lists stay single blocks and re-project byte-for-byte. Re-import matches existing live pages by their `pith-source` property so re-importing the same files is idempotent without skipping unrelated pages that merely share a title; title collisions are disambiguated and reported. Obsidian links (`[[Folder/Page|Alias]]`, `[[Page#Heading]]`) are rewritten to `[[Page]]` through the core tokenizer, so code is never touched, and every rewrite is reported. Each file is written in one transaction (page and blocks together) through `apply_ops` with `origin=import`, with dry-run and progress/cancel support.

**Canonical op set.** It is kept small on purpose because undo and sync replay these ops.

- **Content ops** (versioned, recorded for undo):
  - `insert_block`, `update_block`, `move_block`, `delete_block`, `restore_block`
  - `create_page`, `rename_page`, `delete_page`, `restore_page`
  - `set_page_tracked`, `set_page_default_tag`, `set_page_document_mode`: page flags like favorite, so they carry no version and the last write wins. The default tag must be a live tracked page and a journal page can't be tracked or converted to a document. Setting a default takes it from the current holder inside the same write, and deleting the default page clears its flag; all are undone exactly.

  `delete_page` tombstones the page and all its blocks in the same txn.
- **Helpers that compile to content ops:**
  - property set/remove and task-state toggles rewrite the block's text through `update_block` (D2)
  - indent, outdent and move up/down become `move_block`
- **View-state ops** `set_collapsed`, `set_page_favorite`, `set_page_show_linked_refs` and `set_page_show_unlinked_refs`: persisted and synced, but they do not bump `version` and are not recorded for undo. They are appended to `view_log` instead of `txns`, in the same transaction, so readers and sync see them while undo history and its conflict checks never do.

**Change feed.** A long-lived reader keeps a cursor (the newest `txns` and `view_log` seqs) and asks the core what changed after it. The core answers in viewer terms, derived from the logged ops: pages whose row changed (created, renamed, deleted, restored, favorited, mode changed), pages whose visible tree changed (insert, move from or to, delete, restore, collapse, mode changed), and blocks whose displayed row is stale (edited blocks, plus every block that displays a changed block or page through a ref). It also says whether tasks changed: a task, a block with a tracked tag or a block with tasks below it was written, moved, deleted or restored, a page holding or linked from tasks was renamed, or tag tracking changed. Readers refresh task views only then. Past a fixed number of ops it answers "reload everything" instead of diffing. Readers apply their own writes through the same feed, so there is one refresh path for local, external and synced changes.

**Undo** applies the `inverse` ops of txn T as a new txn with `origin=undo, undoes=T`. Its checks and its write run in one `BEGIN IMMEDIATE` transaction, so two processes can't both undo T. Only undo can create `origin=undo` txns; `apply_ops` rejects that origin from callers.

- T can't be undone while it is undone. Undoing the undo txn is redo, after which T can be undone again. "Undone" is derived from the append-only `undoes` chain; history rows are never mutated (except pending, unpushed txns during a sync rebase, §6).
- Undo/redo stacks are per `(actor, local device)` and derived from the log. Txns may carry an `undo_group`; all of an actor's local txns in one group undo and redo as one step, while each stays its own append-only history row. "Undo last" reverts the actor's newest local edit that isn't undone. "Redo last" re-applies the actor's newest local undo made after their last local edit; a new local edit clears redo. Picking the target and applying it happen in one transaction.
- Undo reports a conflict (`--force` overrides) instead of clobbering when:
  - a later txn by a *different* actor or *different* device (NULL device counts as the local device) touched any block T touched, or
  - a restored page's title is now taken by another page.

**Editor input:** keystrokes do not each become a txn.
- The editor debounces on idle.
- It flushes on structural actions (Enter, Tab, blur, navigation).
- It never flushes during IME composition.

Saves during one editing session share an `undo_group`, so a typing burst is one undo step.

**Editor commands live in the core.** Split, merge, indent, outdent, move up/down, paste, append, reveal and copy-as-Markdown, and their multi-block forms over a selection (one page, one transaction, one undo step), compile to canonical ops (or reads) using the full tree, never the rows a UI happens to have loaded. Autocomplete (`[[`, `#`, `((`, `/`, `:emoji:`) detection, emoji catalog lookup/ranking and `:shortcode:` expansion, insertion, the slash command list and what each command does, inline formatting (parsing `**`, `*`, `~~`, `==`, Markdown links and bare URLs into spans; a link target is `http(s)` or `mailto`, and toggling a format over a selection), and bracket auto-pairing are core functions too.

**Saving keeps link identity.** When text that came from a block is saved (edit, split, merge), titles the block already linked resolve to the same page ids, including deleted pages, so editing never mints a duplicate page and a deleted page stays restorable. Only titles new to the text are looked up among live pages (and created if missing). Edits carry the version the editor started from, so a change made elsewhere surfaces as a conflict instead of being overwritten. A journal page is created together with its first block, so opening the app writes nothing; a new page likewise exists only on screen until it is named or gets its first block (`start_page` creates both in one transaction), so abandoning it leaves nothing behind.

**Display:** the core turns block content into typed spans (text, code, task, page link, tag, block ref), each carrying its exact source text, so the spans join back into the editable text. The core also decides what is displayed: each row carries its display runs (shown text, source text and style), with formatting markers, the task keyword and heading or quote prefixes hidden, block kinds (heading, code, quote, divider) and properties resolved. UIs style those runs and never re-parse content or re-derive what is shown; for text being edited, the core also returns highlight ranges. Anything that points into displayed text, such as find-in-page matches, is computed by the core against that same displayed text and covers the whole tree, collapsed blocks included. The core returns facts (flags, counts, paths), never user-facing sentences; each app words them. A block is displayed and edited by the same text view, so focusing a block never shifts it; the task keyword stays outside the edited text and is changed by commands (cycle, toggle done) in the core.

**Tasks and tags.** A block is a task when its first word is a task keyword: `TODO`/`LATER`, `DOING`/`NOW`, `WAITING`, `DONE`, `CANCELED`. Cycling goes TODO → DOING → DONE → TODO; Backspace at the start of a task clears the keyword before it would merge blocks. A tag page can be *tracked*, which makes it a home for tasks, and one tracked tag can be the *default*. Tracking is a page flag set by undoable ops rather than text, so it costs nothing to change and never rewrites notes. A task's tags are derived on read, never stored, by one rule in `tasks.rs` that every reader shares, the same path rule Logseq uses: a task carries every tracked tag written on it (`#tag` or `#[[tag]]`), every tracked tag on the blocks above it, and its page if that page is tracked; only a task with none of these falls back to the default tag. Page links (`[[tag]]`) are mentions and never tag a task. Moving a block therefore moves its tasks between tags. Tags are edited as tags, never moved: adding one appends it to the first line unless the task already carries it, and removing one touches only tags written on the task itself, deleting a tag at the end of a line and turning a tag inside a sentence back into its word, so no words are lost. A tag inherited from above can only be changed where it is written. Any state can be set directly (`set_task_state`), and the app offers Waiting and Cancel beside the TODO → DOING → DONE cycle. Task lists put the page whose listed task changed most recently first, then follow outline order within a page; a tag counts every task that carries it, while the overall counts count each task once. Progress is derived too: each row carries how many tasks below it are done out of all non-canceled ones, and each tracked tag carries counts per state. A parent is never completed automatically.

**Document mode.** A page with `document_mode = true` is edited as one continuous Markdown document while remaining blocks in SQLite — one block per paragraph, heading, list, quote or code fence, split at blank lines outside code fences. Backlinks, `((block refs))`, search, tasks, properties, agent ops and per-paragraph sync conflicts keep working without special cases. Headings (`#` to `######`), quotes and list items (including GFM task checkboxes `- [ ]` / `- [x]`) are line-level in Markdown, so the core reports them per line of a paragraph (`DocumentLine`: heading level, quote, or list item with its level (at most three, two spaces per level), indentation, marker length and optional checkbox state, plus always-shown bullet runs for unordered markers; `document_list_indent` decides what indenting or outdenting the list lines under a selection does) rather than from the block's first line; the block kind still classifies the whole block for the outline. A leading top-level block made only of `key:: value` lines and with no children is page metadata in a document: it is reported as the view's `properties` and left out of the editable text (so typing never touches it, and text added to an empty document is ordered after it); in the outline it stays an ordinary property block. Markdown export writes a document page as its own text, with those properties (except the importer's `pith-source`) as YAML front matter, which the Markdown importer reads back. Pipe tables (header, delimiter row with `:` alignment, rows; `\|` escapes a pipe), closed ```` ```mermaid ```` fences and standalone Markdown images (`![alt](src)`) are likewise found per paragraph by fence-aware scanners (`parser::rich_blocks`, `parser::image_blocks`) and reported as `DocumentTable` (alignments and cells as display text), `DocumentDiagram` (source) and `DocumentImage` (alt and source); the text stays plain Markdown, and `document_table_insertion` gives the text the Insert Table command inserts. Diagrams are rendered by the app with a bundled copy of Mermaid (MIT, `PithMacCore/Resources/Mermaid`) in an off-screen web view, fully offline, using the bundled `Inter` font, Pith's `Theme` palette, label wrapping and natural sizing fitted to 1600 × 4000 pt; a sequence-diagram participant named `Actor`, which Mermaid's grammar reads as its `actor` keyword, is shielded with a zero-width space so such diagrams render. Diagram text uses the app's body size. The file view's zoom shows the same page in a visible web view and scales the SVG itself. PlantUML is not rendered.
- **File viewing:** a Markdown file on disk can be shown without importing it. `pith-md` reads the file without holding the store (up to 20 MB, larger files are refused; invalid UTF-8 tolerated, BOM and `\r\n` normalized, YAML front matter split off as properties, Obsidian links rewritten as in the importer) and the core renders the body (`Store::render_markdown`): paragraphs split at blank lines outside code fences and joined by one blank line, each styled by the same function a document paragraph uses (`style_document_paragraph`), so headings, lists, quotes, code, tables, Mermaid diagrams and `[[links]]` to pages of the open graph look and behave as in a document page. The view also lists every heading with its display title, offset and a GitHub-style slug (lowercase; letters, digits, `-` and `_` kept; spaces become `-`; a repeat takes the next `-1`, `-2`… that no heading already has), which is what `#anchor` links resolve against. Only in a viewed file (`LinkScope::File`) a Markdown link target may also be `file://`, an `#anchor`, or a relative path containing `/` or `.` with no other scheme, and `#name` right after `](` is a link target rather than a tag; pages of the graph keep the stricter rules above. Find matches are computed by the core against the displayed text (`find_in_markdown`). Nothing is written: no ops, no txn, no page. The app re-reads the file when its modification time or size changes, resolves relative links against the file's folder (another Markdown file opens in the viewer, anything else goes to the system), and registers as a viewer for the Markdown file type; being the system default is the user's choice, made from Settings or ⌘K.
- **Projection (`document.rs`):** the core projects the page's live block tree in pre-order (including children of collapsed blocks) into one rendered text string and a paragraph map (`block_id`, `depth`, `version`, scalar range `[start..end]`, `prefix_len`, `kind`, `task_state`, `runs`). Top-level blocks (`depth = 0`) are separated by a blank line (`\n\n`). Nested outline children (`depth >= 1`) render directly under their parent separated by `\n`, prefixed by two spaces per depth level plus `- ` (`"  ".repeat(depth) + "- "`), with continuation lines indented by `"  ".repeat(depth + 1)`.
- **Authoritative boundaries & minimal ops:** the paragraph map (`block_id`, `version`, `[start..end]`, `depth`, `prefix_len`) is the authority for block boundaries. An edit (`base` paragraph map + scalar range `[edit_start..edit_end]` + `\r\n`-normalized `replacement`) touches only the paragraphs overlapped by the edit range; untouched blocks are never re-parsed or rewritten, so existing blank lines, `- ` lines, trailing newlines or unclosed fences in other blocks survive byte-for-byte. Every touched block is checked against its `expected_version` from `base`, so concurrent edits to the same block fail with `VersionMismatch` rather than clobbering. Only newly inserted blank lines outside an open fence in the touched paragraph split into new blocks (preserving the first block's ID); deleting across a separator merges into the first block and soft-deletes absorbed blocks after reparenting any surviving children. Link identity is preserved across the touched blocks via `pin_links` (D4). Splitting a paragraph that has children leaves them under the block that holds the text after the split, so they stay where they are drawn. Inserting text strictly inside the blank line between two top-level paragraphs adds new paragraph blocks there instead of merging the neighbours, so no existing block id is lost; clients route anything typed, committed or pasted there through `document_gap_insertion`, which wraps it in paragraph breaks so the saved projection is exactly the text on screen. Edits work on block content, never on the formatting a nested paragraph is projected with (its `- ` prefix and continuation indentation): text typed inside that formatting lands at the start of the line's content, a line in a nested paragraph that begins with the paragraph's own prefix starts a sibling block, other lines are continuation lines with their indentation stripped, and deleting into the formatting removes it whole together with the line break before it, joining the line to the one above. Every edit reports where the caret belongs (`DocumentCaret`: a content offset in a block, or the blank line before a block), and `DocumentView::caret_offset` resolves it in the new projection, so clients never guess the caret by comparing texts. `document_edit_is_local` says whether an edit is plain typing that the projection keeps exactly (no line break added or removed, inside one paragraph's content); clients apply only such edits locally and save them after a pause, as the changed range between the saved text and the draft. Every other edit is committed at once as the exact range and replacement the text view made (consecutive changes composed into one, composing input method text never included), against a base the client has just confirmed matches the screen; the core answers with a `DocumentPatch` (the paragraphs and text that changed, found by matching unchanged paragraphs at both ends of a fresh projection), which the client splices into its view together with the reported caret before the next keystroke, so paragraph boundaries on screen always come from the core at a cost that grows with the edit, not the page. A save that changes nothing adopts the stored projection again. Clients send each edit with the paragraph map it was made against, re-read the projection off the main thread after a local save (a save that finds its map stale reads it first, so an edit is never sent against an outdated map), adopt external changes and undo only when nothing is unsaved, and on a conflicting save re-read the document and replay the unsaved edit onto it (moved past changes made elsewhere; when the same text changed, both versions are kept and the user is told), so a change made elsewhere is never overwritten and local text is never lost. Typing bursts inside one paragraph share an `undo_group`; structural edits (split, merge, paste, mode switch) each commit as their own undo step.
- **Change feed & concurrent edits:** document views register their loaded paragraph block IDs with the change feed and apply their own saves through the same `applyChanges()` path. External edits to untouched paragraphs refresh the document while preserving any pending local edit in another paragraph and mapping the caret across inserted/removed text above it; reloads never interrupt active IME composition (`hasMarkedText()`).
- **Conversion (outline ↔ document):** `set_page_document_mode` flips `pages.document_mode` without rewriting blocks, children, tasks, properties or `collapsed` state, so switching in either direction is lossless and undoable. New pages start as outlines (`document_mode = false`); journal pages cannot be converted to documents.
- **Display runs:** for document editing, the core computes source-aligned display runs per paragraph (each covering an exact slice of the paragraph's source text, with a flag marking formatting markers hidden when the paragraph is not active). UIs render one text view over the canonical document text, revealing markers only when the editor is focused and the caret is in that paragraph, and re-styling using the core's paragraph map rather than re-splitting text in the UI.

---

## 4. Agent layer (CLI + MCP)

There is one typed API in `pith-core`. The CLI and MCP are thin wrappers generated from it, so every surface has the same schema and semantics.

**Addressing:**
- IDs are UUIDs everywhere.
- Output shows the shortest unique **suffix** of the UUID, at least 6 hex chars, lengthened as needed like git's short hashes. Suffixes are used because UUIDv7 prefixes are timestamps and collide for blocks created close together.
- Input accepts the full UUID or any unique suffix.
- Database-local integer ids are never used.

**What the model sees:** a compact outline, not entity JSON dumps:

```
# Project X                                   (page 9f1c2e)
- Ship v1 [[Roadmap]]                         ^a1b2c3 v4
  - Core + CLI  TODO                          ^d4e5f6 v1
```

**Tools**

| Tool | Notes |
|---|---|
| `search(q, limit)` | One ranked list of page hits and matching lines, each with its score: breadcrumb, matched line, block id |
| `get_page(name\|id, depth)` / `get_block(id, depth)` | Outline format above |
| `backlinks(page\|block)` | Live blocks only |
| `journal_append(markdown, date?)` | Most common agent write |
| `journal_activity(days)` / `journals_before(day, limit)` | Written journal days with their page and written-block count, ascending; the newest written journals before a day. A day is written when its page has a live block with non-whitespace text; empty and whitespace-only journal pages never count, so the journal stream and calendar agree |
| `insert(parent, after?, markdown)` | Markdown may be a nested tree; it is all applied in one txn |
| `update(id, content, expected_version)` | Fails on version mismatch (D9) |
| `move(id, parent, after?, expected_version)` | Fails on version mismatch; bumps version |
| `delete(id, expected_version)` | Soft delete (D7) |
| `history(actor?, since?)` / `undo(txn_id)` | Lets the user review and revert a whole agent session |
| `expand_block_selection(page, blocks)` | The next selection level: the nearest block containing all given blocks, else the page's top-level blocks |
| `tags()` / `tasks(tag?, state?)` | Tracked tags with counts per state (one pass with the overall counts); tasks with their tag and breadcrumb, most recently changed page first |
| `track_tag(tag, tracked)` / `default_tag(tag)` | Page flags; undoable. Tracking a name with no page creates the page in the same transaction (`#name` and `[[name]]` are accepted) |
| `tag_suggestions(query)` | Untracked tags in use, most used first, filtered by name |

- Every write tool supports `dry_run`, which returns the planned ops.
- The CLI has `--output human|json` with error codes and hints; diagnostics go to stderr.
- The repo ships a `SKILL.md` for agents and a `pith example <cmd>` command.
- Safety comes from these mechanisms (version checks, soft delete, attribution, undo), not from wording in prompts.

---

## 5. Repository layout

One monorepo. A Cargo workspace at the root holds the Rust code, and each native app is a self-contained project under `apps/` that consumes `pith-ffi`.

```
crates/        folder → package
  core/        pith-core    schema+migrations, ops/apply/inverse, parser, queries, undo, search, sync state/rebase/snapshot
  sync/        pith-sync    envelope encryption, transport, sync cycle, in-memory test server
  server/      pith-server  HTTP API over its own SQLite file of opaque encrypted entries
  bench/       pith-bench   synthetic 100k-block graph; benches gate CI on the README budgets
  cli/         pith-cli     `pith` binary
  mcp/         pith-mcp     MCP server over stdio
  md/          pith-md      Logseq import, Markdown mirror/export, round-trip tests
  ffi/         pith-ffi     UniFFI bindings for native UIs
apps/
  android/     Gradle project (Jetpack Compose); loads pith-ffi's generated Kotlin + .so
  macos/       Xcode / SwiftPM project (SwiftUI); loads pith-ffi's generated Swift + XCFramework
fixtures/      small sample graphs used by tests
docs/          architecture and research
```

Dependency direction is one-way: `pith-core` depends on no other workspace crate; `pith-sync` depends on `pith-core`; `pith-ffi` and `pith-cli` depend on `pith-sync`; apps depend only on `pith-ffi`; `pith-server` depends on neither `pith-core` nor `pith-sync`.

Directories and crates are added when there is code to put in them; empty placeholders are not scaffolded.

---

## 6. Sync

Sync is a blind ordered log with client-side compare-and-swap push and client-only rebase. All sync state, rebase rules, snapshots, and canonical state encoding live in `pith-core`; encryption, transport, and the cycle driver live in `pith-sync`; native apps only decide when to trigger cycles and where to store the graph key.

**Decisions:**
- **Blind ordered log (S1):** the server stores an append-only sequence of encrypted entries per graph and assigns each a monotonic `server_seq`. It never reads content.
- **Compare-and-swap push (S2):** a client appends only if the server head equals its `pulled_seq`. Otherwise it pulls, rebases its pending entries, and retries. Every entry in the log is valid against the entry before it, so receivers never resolve conflicts.
- **Client-only conflict resolution (S3):** conflicts are resolved exclusively by the rebasing device rewriting its own pending txns. Replicas converge because they replay identical canonical ops in identical order.
- **Beside the write path (S4):** local writes commit to SQLite and return immediately. Pending entries are local `txns` (`seq > txn_floor`) and `view_log` rows (`seq > view_floor`) with `server_seq IS NULL`. Offline is the normal state.
- **Local `version` (S5):** `expected_version` is stripped before ops go on the wire and is never checked for remote ops. D9 continues to protect local writers.
- **Preserved remote attribution & per-device undo (S6):** remote txns keep their authored `id`, `ts`, `origin`, `actor`, `session`, `summary`, `undoes`, and `undo_group`, and gain `device_id` and `server_seq`. Undo stacks are scoped to the local device, and a later edit from another device is an undo conflict. `Origin::Sync` stays in the enum for txns authored by the sync layer itself.
- **All sync logic in Rust (S7):** Android and macOS share `pith-core` and `pith-sync` through `pith-ffi`.
- **Total rebase (S8):** a pending op that cannot be re-applied is rewritten or dropped and recorded in `sync_conflicts`; it never aborts the rebase, and text is never dropped. Only internal errors (SQLite, invariant violations, decoding) roll back the transaction.
- **Calendar and focus need nothing from the server (S9):** planning data is `key:: value` text in blocks, calendars are read/written via OS APIs, and a running focus timer is synced view state.

**Threat model.** The server and network are untrusted for confidentiality and integrity: entries and snapshots are encrypted with XChaCha20-Poly1305 under keys derived via HKDF-SHA256 from a 32-byte graph key, and every entry carries `prev_hash` (SHA-256 of the previous entry's raw encrypted body) so tampering, reordering, splicing, or mid-log removal is detected (`SyncLogTampered`). The server sees entry sizes, timing, and graph/entry ids, and is trusted for availability only; it can withhold the newest entries (a freeze), which checkpoints narrow but cannot eliminate without an external anchor.

**Rebase and conflict rules.** When `apply_remote` receives foreign entries while local entries are pending, it runs in one `BEGIN IMMEDIATE` transaction guarded by `pulled_seq == after_seq`:
1. Record `(id, version, content/title)` for entities touched by pending txns.
2. Unapply pending txns newest-first (ops in reverse `ops.seq` order; each op's inverse vec in stored order): pending `create_page` and `insert_block` are undone by physically deleting their rows and derived rows; all other ops apply their stored inverses. Pending `txns`, `ops`, `txn_blocks`, and `view_log` rows are deleted and kept in memory (own entries in the pulled batch are treated as remote from here on).
3. Apply pulled entries in `server_seq` order without canonicalization or version checks, recording remote effects (`content_edited`, `moved`, `deleted`, `created`, `subtree_touched`, `page_touched`, `renamed`). Under sync, view ops (`set_collapsed`, `set_page_favorite`, `set_page_show_linked_refs`, `set_page_show_unlinked_refs`) apply to tombstoned rows as well as live rows so they commute with delete and restore.
4. Re-apply remaining pending txns oldest-first under composable rules with `page_remap` (colliding `create_page` rewritten to remote page id across all later ops and view entries) and `copy_of` (concurrent `update_block` spawns one sibling conflict copy `<local text>\nconflict-of:: ((<block id>))` that absorbs subsequent pending edits to that block). Restores of tombstoned chains run inside a `SAVEPOINT` and roll back if the op is dropped; unplaceable text-carrying ops go to a last-resort home (the page holding the blocked title/journal day, or the txn day's journal page created explicitly).
5. Re-apply remaining pending view entries (remapped; drop if target row does not exist), restore recorded `version` on entities whose content/title did not change, bump `rebase_epoch` (so `ChangeCursor` yields `reload_all`), advance `pulled_seq` and `head_hash`, verify invariants, and commit.

**Snapshot and canonical state.**
- `write_snapshot` serializes all `pages` and `blocks` rows (tombstones included) plus `pulled_seq` and `head_hash`, refusing if any entry is pending. `load_snapshot` bootstraps an empty database, writes the rows, initializes `sync_state`, rebuilds derived tables, and verifies invariants.
- `write_canonical_state` streams a deterministic byte encoding of all pages and blocks (excluding `version`, `seq`, and timestamps). Idle replicas post and compare `HMAC-SHA256(mac_key, graph_id || seq || canonical_state)` checkpoints to detect divergence; mismatches surface `SyncOutcome::Diverged` without silent repair.

**Explicit exceptions to general rules:**
1. Remote txns preserve their authored `origin` and metadata (S6) rather than entering with `origin=sync`.
2. Rebase deletes and re-inserts *pending* (never-pushed) `txns`/`ops`/`txn_blocks`/`view_log` rows.
3. Rebase physically deletes rows created by *pending* txns during unapply (exception to D7, limited to rows no other replica has seen).
4. `pith-server` maintains its own SQLite file of opaque encrypted entries (SQL against the graph database remains exclusive to `pith-core`), and `load_snapshot` writes rows into an empty replica without `apply_ops` (exception to D5, limited to an empty database).
