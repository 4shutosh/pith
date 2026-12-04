# Design standards

Rules for the native apps' interface, written down so new screens don't drift. Values live in code as tokens; this file says what they mean and how to use them. `DesignRulesTests` enforces the mechanical rules on every `swift test`.

## Sources of truth

| What | Where |
| :--- | :--- |
| Colours, both themes | `Theme` in `PithMacCore/Theme.swift` |
| Text sizes | `TypeScale` in `PithMacCore/Theme.swift` |
| Fonts | `Typography` (Inter for interface and blocks, JetBrains Mono for code, bundled) |
| Window and column layout | `EditorLayout` in `PithMacCore/EditorLayout.swift` |
| Sidebar geometry | `SidebarMetrics` in `PithMacApp/Sidebar.swift` |
| Block row geometry | `OutlineRow` constants in `PithMacApp/OutlinerView.swift` |
| Icons | drawn shapes in `PithMacApp/Icons.swift` |

A new value goes into one of these first, then gets used. Never write a raw number or colour that duplicates or nearly duplicates a token.

## Layout

- **Three zones.** A 38 pt title-bar band, a 216 pt sidebar with a 1 pt divider, and the editor pane.
- **One column.** Content is at most 680 pt wide (820 pt for the directory screens: All pages, Settings and Keyboard shortcuts; 960 pt for the Tasks board), centred in the pane beside the sidebar (not in the window). Side margins are 64 pt and shrink to 24 pt as the pane narrows; the column shrinks with them. The window can be as small as 360 × 400 pt so it fits laptop grids. The sidebar docks only while the pane keeps a 320 pt column with 24 pt margins (windows ≥ 585 pt); narrower, the sidebar never docks: hovering the sidebar toggle slides it over the content (with a shadow) until the pointer leaves; clicking the toggle does nothing there, so the sidebar can't be pinned over a narrow window. ⌘\\ still opens it for keyboard use, until a click outside or opening a page. The docked open/closed choice is kept for when the window is wide again.
- **Window chrome row.** The traffic lights and window-level controls (sidebar toggle, theme) share one row whose height is twice the traffic lights' measured centre, so they line up. Content never moves vertically when the sidebar opens or closes: every screen starts `EditorLayout.contentTop` below the window top. With the sidebar docked the sidebar paints its own column under the row and the row is clear over the editor. With the sidebar hidden or the window narrow the row fills with the surface colour (cross-fading with the drawer), so scrolled content passes under it instead of behind the controls. The row sits above the content in z-order and is native window chrome across its full width: drag moves the window, double-click follows the system's title-bar setting (zoom by default). Future tabs go in this row.
- **Content starts 58 pt below the window top.**
- **Bullet shapes by level.** Outline block rows always use a filled 5 pt disc (`BulletShape.disc`). In document mode, unordered list bullets cycle by nesting level: a filled 5 pt disc, a 6 pt ring (1.1 pt stroke), then a 4.5 pt filled square, all in `bullet` (`BulletShape`).
- **Bullets inside the column.** A block row is a 14 pt disclosure, an 18 pt bullet column, an 8 pt gap and the text. Only the hover-only disclosure arrow sits in the margin; the bullet column starts on the column edge, so bullets line up under the first letter of the title and nesting steps inward 24 pt.
- **Window controls.** Title-bar buttons sit 78 pt from the left and are centred on the traffic lights at y = 16. Anything always available (sidebar toggle, theme) lives there, not inside the sidebar.

## Alignment

- **One left edge per column.** In the pane: page title, subtitle, top-level bullets, dividers, day headings, reference cards and list-row content all start on the column edge. In the sidebar: every row's first element starts at x 20 (outer inset 10, row inset 10). For Journals and All pages that is the icon, with the label at x 44; for section headers and page names it is the text. Section-header icons sit at the right end of their row. Never leave an empty icon gutter in front of text.
- **Backgrounds bleed; content doesn't move.** Hover, selection and list-row fills extend past the edge (6 pt for blocks, 12 pt for list rows) so the text inside stays on the shared edge.
- **Right edges match too.** Header actions, counts and the end of dividers line up with the column's right edge.
- **Vertical centres.** Icons, bullets and controls are centred on the line they belong to. Check them against text, not against frames.

## Spacing

- Layout spacing uses the 4 pt grid: 4, 8, 12, 16, 24, 28, 40, 44, 58, 64. The old 6 pt steps (subtitle gap, label bottom) are allowed but don't add new ones.
- Optical sizes inside a component (icon 15, disclosure 14, bullet column 18, icon gap 9, row spacing 1) are fine as long as the edges they produce line up with neighbours.
- Use a stack's `spacing` rather than one-off padding on siblings.
- Repeated rows of one kind share one height: sidebar rows 28, list rows 38, block lines 24 with 2 above and below.

## Type

| Step | Size | Use |
| :--- | :--- | :--- |
| `pageTitle` | 28 semibold, −0.4 tracking | Page and screen titles |
| `sectionTitle` | 22 semibold | Day headings in the stream |
| `searchInput` | 17 | The search field |
| `block` | 15 on a 24 pt line | Block text |
| `listRow` | 14 | List rows, search results, reference cards |
| `ui` | 13 | Sidebar rows, subtitles, menus |
| `meta` | 12 | Meta text, chips, hints |
| `label` | 11 medium | Section labels, shortcut hints |
| `code` | 13.5 mono | Code next to block text |

No other sizes. Weight carries emphasis (regular, medium, semibold); size carries hierarchy.

## Colour

- Use `Theme` tokens only. Every token has a dark and a light value and must look right in both; check both before shipping.
- One accent (amber) for links, the caret and in-progress state, including in-progress counts. Tags use their own green so they read apart from links. Done uses the done green. Don't use the accent for decoration.
- Text has four strengths: strong (titles, selected), primary (blocks), secondary (sidebar labels), tertiary (meta, hints). Pick by role, not by look.

## Components

Screens are built from `PithMacApp/Components.swift` and `FilterChips.swift`; a screen never re-implements one of these. `DesignRulesTests` fails if a screen declares its own grid, keycap or screen title.

| Need | Component | Narrow behaviour |
| :--- | :--- | :--- |
| Screen title, subtitle, trailing action | `ScreenHeader` (`ScreenTitle` alone for custom headers) | Title never wraps; the trailing action drops below the title |
| Filter / search input | `SearchField` | Fills the width it is given |
| Filter tabs | `ChipRow` + `FilterChip` | Labels never truncate; the row scrolls with an edge fade; underline tabs: labels start on the column edge with no fill, hover strengthens the text, and the selected tab has strong text over a soft 1.5 pt `textTertiary` underline that slides between tabs, so nothing is drawn outside the labels |
| Keys | `Keycap`, `KeycapRow`, `KeyHint` | Fixed size |
| Section heading | `SectionLabel` | — |
| Grouped panel | `Card` (title, count, content padding) | — |
| Card grids | `AdaptiveGrid` (`AdaptiveColumns` decides the count) | Two columns only when each gets its minimum width |
| Setting with a control | `SettingRow` + `SegmentedGroup`, or a native switch for on/off | Control moves under its label below 520 pt; controls never truncate |
| Secondary action | `SecondaryButton` | Fixed size; a native bordered button |

**Hidden means inert.** `.offset` moves only what is drawn, not the layout frame, so a hover or gesture modifier attached after it keeps reacting at the old place. Attach hover and gestures before any offset, place floating views with padding or `position` rather than offset, and switch off hit testing for anything slid away. A control faded out until hover is fine only when the hover that reveals it covers the control. AppKit tracking areas (the block text views) get mouse events by geometry alone, even under SwiftUI drawn on top, so their hover handling first checks they are the topmost view at the pointer (`isUncovered`); covered, they show no preview and leave the cursor alone.

**Native atoms, custom molecules.** Single controls the system already draws well stay native so they pick up macOS behaviour and materials: on/off switches, the sort pop-up (`SortPicker`), bordered buttons, right-click menus, confirmations, tooltips and file panels. Our own segmented control (`SegmentedGroup`) is kept because it reads better against the app's type and surfaces than the system one. Composed pieces (sidebar rows, the palette, chips, task rows, the status menu, the tag picker) are custom.

Width-driven decisions (`EditorLayout`, `AdaptiveColumns`, `PageDirectoryLayout`, `JournalCalendarLayout`) are pure functions in `PithMacCore` with tests; views only read them. Check every screen at 1280, 520 and 380 pt wide with snapshot mode before calling UI work done.

- **Radii:** 6 for rows and small controls, 7 for fields and list rows, 8 for cards.
- **Icons mark landmarks and state, never repeating content.** Fixed navigation items and section headers get an icon (Journals, All pages, Favorites, Recent), as do state (task marks, the favorite star in All pages), function (the collapse arrow, the window-control toggles) and a field's identity (the search magnifier). Repeating rows such as page lists have none, except where one list mixes kinds: each ⌘K result marks its kind (page, journal, block bullet, command, more, create) in one 16 pt icon column aligned to the row's first line. Icons are drawn with SwiftUI shapes in `Icons.swift`, 14–15 pt frames, strokes of 1.1–1.25 pt, coloured by the foreground; no SF Symbols.
- **Task marks** (`TaskMark` in `Icons.swift`, 14 pt): to do is a ring, waiting a dashed ring with pause bars, canceled a ring with a slash, done a filled done-green circle whose check draws in when a task is finished. In progress shows how much of the work below it is done (half when it has no subtasks), in the style chosen in Settings: **Arc** (a faint track with an accent arc) or **Gauge** (an accent ring with a tinted face and a filling wedge). Parents with tasks below them show a `done/total` chip at the row's right edge.
- **Hit targets:** at least 24 pt; rows and toolbar buttons 28 pt.
- **Reference sections:** Linked and Unlinked references appear only when they have entries; unlinked mentions load in the background with the page (`UnlinkedReferencesModel`) so an empty page ends at its content.
- **Markers in text:** formatting markers (`**`, `*`, `~~`, `==`, backticks) are hidden outside editing and shown dimmed while editing. Page-link brackets currently stay visible. In **document mode**, one text view spans the whole page flush with the column edge (no bullets) at its natural content height; it is a live preview: formatting renders as you type, and Markdown markers (`**`, `#`, `>`) are hidden as zero-advance glyphs (no width, kept on their own line) on every line except the caret's line (or the lines a selection spans) while the editor is focused. Headings H1–H4 (H4 is body size, semibold, `textSecondary`) and quotes are styled per line wherever they start in a paragraph. Unordered list dashes render as `bullet`-coloured dots from the moment `- ` is typed, caret line included. List items have three levels and use the block page's bullet metrics (`OutlineMetrics`): the bullet is centred in an 18 pt column at the level's edge, the text starts after an 8 pt gap, each level steps 24 pt in (16 pt below a 460 pt column), the indentation spaces are hidden, and wrapped lines hang under the item's text; ⇥ and ⇧⇥ move the list lines under the caret or selection a level in or out (the core decides, `document_list_indent`), and elsewhere ⇥ types a tab. quotes get a 3 pt bar, and code fences sit on a full-width rounded `codeBg` panel, all drawn by the text view so the text stays plain Markdown. Tables and Mermaid diagrams render in place when the caret is outside them and show their Markdown while it is inside: a table is a bordered grid (header on `codeBg`, `divider` rules, 32 pt rows, column alignment from the delimiter row, cells truncate when the column is too narrow); a diagram is drawn on the code panel in the theme's colours, scaled down to the column width, and a diagram that fails to parse shows Mermaid's message in `danger` until edited. Insert Table (⌘K, document pages) inserts a two-by-two table as its own paragraph. A document's page properties sit above the text as read-only property chips. ↵ starts a new paragraph, continues a list item or stays inside a code fence (the core decides, `document_newline`); ⇧↵ inserts a plain line break. Esc stops editing (the page keeps focus, markers hide); ↵ or ↓ starts editing again, and never adds a block to a document. Nested outline children show as list items at their depth on the same step.
- **Journal calendar.** Opening All pages from another screen always lands on Journals, the first filter (then Pages, Favorites, All), with today selected; going back through history keeps whatever was left there. It is the journal history: the selected day (today by default) is previewed on the left and the months sit in a column on its right when both fit (`JournalCalendarLayout`), and in narrower windows the selected day's week sits above the preview as a strip with a month button (a popover month picker) and arrows that skip to the previous or next week with notes, plus Today when the week isn't the current one. The preview opens its day on a single click and fills the remaining height when the day has notes. The months run from the first written day to today in one scroll, newest first, Monday-start weeks with blanks (never neighbouring months' days). No tint, totals or streaks: a written day is a strong semibold numeral, an unwritten day a regular tertiary numeral, future days dimmer. Today carries a short accent underline. The selected day gets a 1.5 pt `textStrong` ring, solid when its page exists and dotted when it does not; the preview of a day with no page is likewise an unfilled card with a dotted border. Keyboard and hover share one selection; hover is resolved from the pointer's position against the month grids and ignored until scrolling has been quiet for 0.25 s (`ScrollHoverGate`), after which the day under a still pointer is selected, so scrolling never sweeps the selection and covered grids stay inert. Click or ↵ opens the day; an unwritten day opens as a pending journal, created only when text is written. Arrows move by day and week, ⇞/⇟ by month, ⌥←/⌥→ jump between written days, T returns to today.

## Motion

- Use the `Motion` tokens (`hover`, `fast`, `morph`, `drawer`, `pop`); never write a duration or spring inline.
- Motion is short and quiet: state feedback under about 0.2 s, no decorative loops.
- Every token returns no animation when the system's Reduce Motion setting is on, so animations respect it automatically.

## Keyboard first

- **Every action has a keyboard path.** It has a shortcut, or at least an entry in the ⌘K palette and the menu bar. On-screen controls are a second path, never the only one.
- **One action catalog.** Every user action is an `AppAction` (`PithMacCore/Shortcuts.swift`) with its title, keywords, category, scope and optional default shortcut. Add the case, its availability in `isAvailable`, and its effect in `perform` (or in `ActionPerformer` for window-level actions). The palette, the menus and the Keyboard shortcuts page all read the catalog, so they never need a separate list.
- **One dispatcher.** `ActionPerformer.perform(_:)` is the only path from an action to its effect, whether it came from a key, a menu or the palette.
- **Shortcuts are customisable and validated.** Bindings live in `ShortcutStore`; nothing hard-codes a shortcut. A binding needs ⌘, ⌃ or ⌥, can't take a system shortcut (Copy, Paste, Undo, Quit…), and conflicts are reported by scope. Keys are matched by their unshifted base character for the current layout, so ⇧⌘. means the full-stop key.
- **⌘K is one ranked list.** Pages, blocks and commands are ranked together by the core; a page contributes at most two blocks before a "N more in …" row (↵ expands it), commands show at most three unless filtered, and "Create page" is always last (⌘↵ from anywhere when no command is selected). An empty search shows recent pages, then commands. ⇥ / ⇧⇥ cycle the All, Pages, Blocks and Commands filters; a leading `>` searches commands only. The selected result is previewed beside the list when the palette is at least 760 pt wide (`PaletteLayout`), and folds under the selected row when narrower; key hints that don't fit are dropped, never wrapped. Rows are keyed by result id, never by position, and only the keyboard selection is highlighted.
- **⌘K is the one place to find and change any key.** The palette shows every command's current shortcut, and ⌘↵ rebinds the selected command in place. ⌘/ opens the palette scoped to shortcuts (a Shortcuts chip; ⌫ on an empty search leaves the scope), listing every action by category plus the built-in keys; ↵ rebinds there. Recording always goes through `ShortcutStore.record`, so the palette and the Keyboard shortcuts screen (⌥⌘/, for bulk customisation) accept and reject exactly the same keys.
- **Fixed keys are documented, not hidden.** Writing, selection, list and palette keys that can't be rebound are listed in `BuiltInKey.all`, which the Keyboard shortcuts page shows; update it when a fixed key changes.
- **No permanent toolbars on content.** Page headers show the title and subtitle only. Page actions live in the palette, the Page menu and right-click menus.
- **Destructive commands have no single-key shortcut** and always confirm.
- **One keyboard router.** Screens never install their own `NSEvent` monitors. A view that handles keys attaches `.keyScope(layer, whileEditingText:) { stroke in … }` and matches on named keys (`stroke.key`, `stroke.modifiers`), never raw key codes. Layers are `global` < `screen` < `overlay`; within a layer the newest scope goes first, a declined key falls through, and an open overlay is modal. Scopes skip keys while text is being edited unless they declare `whileEditingText: true`. Text-editing keys inside a block belong to the block's text view. App-wide shortcuts are dispatched by the router's global scope with live availability; the menus list the same actions for discovery, always enabled with catalog titles, because SwiftUI menus don't reliably refresh their enabled state.

## Interaction

- **One selection.** The sidebar highlights at most one item for the current view (`sidebarDestination`). A page never appears in two sidebar lists; a tracked tag lives only in Tags.
- **Block selection is one band.** Consecutive selected rows share a single `Theme.selected` band rounded only at the run's first and last row (`SelectionBands`), with inner edges overlapped half a point so no seams show; leaving a block clears its text selection so no text highlight lingers inside the band. Clicking, double-clicking, triple-clicking or dragging on an unfocused block activates editing and selects text in the same gesture; dragging vertically out of any block promotes seamlessly into the multi-block selection band.
- **Drag and drop blocks from their bullet.** Dragging a bullet or task mark moves that block (or the whole block selection when dragging a selected block) in one undoable core transaction (`move_blocks_to_target`). A 2 pt `Theme.accent` line with a 6 pt leading dot shows the landing edge and depth (before, after, inside on the right, or outdented after an ancestor when pulled left below a last child), rendered in an isolated overlay (`BlockDragState`) so rows never re-render while dragging.
- **Any block can be zoomed into, the same way.** ⌥⌘→ zooms into the block being edited or selected and ⌥⌘← goes up one level (not back in history; that stays ⌘[ ⌘]); with blocks selected, plain → and ← do the same. Your place survives both ways: the block you were editing keeps the caret, a selection stays selected, and if it is no longer visible the block you came out of takes over. By mouse, a bullet zooms on click; a task's mark keeps click for its status menu and ⌥-click for done, so ⌘-click zooms, as does clicking its subtask count. A zoomed block always shows its children, even if it is folded on its page, so it offers no collapse control while zoomed; folds further down still apply, and Back with no history goes up one level the same way.
- **⌘A widens step by step.** While editing, the first ⌘A selects the block's text; once all of it is selected (or the block is empty), ⌘A selects the block with its children, then each press selects the parent's whole subtree, until the whole page is selected. The core decides the next level (`expand_block_selection`): the nearest block containing everything selected, else every top-level block.
- **Tags and tasks.** Adding a tag is always one click away: an "Add tag" row ends the Tags section ("Add a tag" when there are none; sidebar text is short enough never to truncate, since the sidebar width is fixed), the header shows a + on hover, and ⌘K has Track a Tag…. Each opens an inline name field suggesting tags already in use, most used first; ↵ adds the highlighted suggestion or the typed name (creating its page if needed) and opens its tasks, esc cancels. The sidebar's first section lists tracked tags, each with its progress mark and open count (accent when something is in progress); tags with nothing open fold into a "Quiet" row, except the default. "Tasks" sits with Journals and All pages, with its open count in the accent when something is in progress, for picking up the next thing. It is laid out as columns under one row of labels (`TaskWorkspaceLayout`): **Tags** (All open, each tag with open tasks, "No tag"), **Pages** (All pages, then each page holding tasks for the selected tag, journal days folded into one "Journals" entry, the first 10 until expanded), then the tasks in that scope. Column labels, the first row of each scope column and the first card share their top edges; scope rows are 28 pt with text on the column edge and the fill bleeding 8 pt. The title, filter, column labels and status tabs stay put: only the tasks scroll, and the Tags and Pages lists each scroll on their own when they are longer than the window. The tasks are shown as an **Outline** (grouped by page, a task indented under the nearest task above it, at most three levels; each page's label stays pinned while its tasks scroll, and three status marks at the top right, to do, in progress and waiting, narrow the outline to one status, and a clear button appears beside them while one is selected; esc, a click on the selected mark, or F cycling past waiting also shows all) or as a **Board** (In progress, To do and Waiting side by side; each column shows its first 8 cards until expanded, or all of them once a page is selected; a card moves to its new column as soon as its status changes); the header's switch chooses (Outline first, and the default), and the choice is remembered. The board comes before the scope columns as the window narrows: below 840 pt of content the Tags and Pages columns become two pop-up buttons above the filter, and below 468 pt the board shows one status at a time behind underline tabs. Keys: ↑ ↓ move within a column and ← → across columns; ← from the first board column moves the keys to Pages and then Tags, where ↑ ↓ change the selection and → returns; ⇧← and ⇧→ carry the highlighted task to the neighbouring status and 1–5 set it directly. Clicking a task's mark (outliner or task screens) opens the status menu under it (`MenuPlacement` keeps it inside the window, flipping above near the bottom): To do, Doing, Waiting, Done, Canceled with their marks and number keys 1–5, then Clear (0) to turn the task back into text; ⌥-click still marks it done in one step. Task screens have a filter field (`/`; every word must match the task text or where it lives), and a sort (Recent, Oldest first, By page; the outline always follows page order). Task rows follow one grid (`TaskRowMetrics`): a 14 pt icon column flush with the section labels, centred on the first line's cap height, and text 10 pt after it; tags and location sit on the title's baseline, capped at 40% of the width, and move under the title below 600 pt (`TaskScreenLayout`). Rows show only tags not already written in the task. Lists are lazy and rows redraw only when their own data changes; hover is kept inside the row so scrolling under the pointer never redraws the list. A tag opens its own task screen (In progress, To do, Waiting, Done; the first 20 done until expanded); a task whose state changes stays in its section until the screen is reopened, so rows never jump away from the pointer. Task rows show their other tags beside the breadcrumb. **Task Tags…** (palette or a task's context menu) opens a checklist of tracked tags: tags written on the task toggle, inherited ones show checked and locked, and the default shows as "default"; it stays open for several changes. A task's context menu also offers Mark as Waiting and Cancel Task.
- **A tag screen leads with its tasks.** The header is quiet: "← Tasks" on the left and a text-only Open page on the right share the top row, then the title, then one tertiary line of counts ending in a short 56 pt progress meter (done solid, in progress at half strength, so only done reads as progress). In task rows the screen's own tag is tertiary and other tags take the tag colour.
- **Inline completion steps aside.** Typing `[[`, `#`, `((`, `/` or `:shortcode` opens a suggestion list under the caret: ↑ ↓ move the highlight (instantly, no sliding), ↵ or ⇥ accept, esc closes it and it stays closed while the caret is still in that same trigger, so ↑ ↓ ↵ go back to the outline; a new trigger reopens it. Typing the closing `:` of a known `:emoji:` shortcode expands it immediately into its emoji glyph. `#` suggests tags: the exact name first, then names starting with the query, then tracked tags, then the most used; journal days never appear.
- **Unified scrollable sidebar sections.** Favorites, custom user sections, and Recent live inside one vertical scroll area with collapsible headers so no section can starve or clip another.
- **Shortcut hints appear on hover**, not permanently.
- **Destructive actions confirm** wherever they appear and stay undoable with ⌘Z. The same action behaves the same everywhere.
- **Pointers match affordance.** Clickable controls, rows, links, bullets, chevrons, and menus use `.cursor(.pointingHand)` (`CursorModifier.swift`, pure SwiftUI `onContinuousHover`; never an embedded AppKit view, which breaks SwiftUI hover on the row, and never `NSCursor.push`/`pop`); text inputs and block prose use `.iBeam`; non-interactive chrome and empty canvas keep `.arrow`.
- **Editing behaviour lives in `pith-core`**; views only display it (see AGENTS.md).

## Checking a change

1. `swift test`. `DesignRulesTests` fails on off-scale text sizes, colours outside `Theme`, and system symbols or system fonts.
2. Render the key screens in both themes and look at the edges:

   ```sh
   cd apps/macos && PITH_DB=/tmp/pith-play.db PITH_SNAPSHOT=/tmp/pith-shots swift run PithMacApp
   ```

   Add `PITH_BLUEPRINT=1` to draw each screen's layout guides (icon column centres, text rails, content edges) from the same metrics the views use. Anything that sits off its line is misaligned.

   At 1280 × 820 pt the captures are 2 px per pt. Check that the new element shares the column's left and right edges, sits on the 4 pt grid, and looks right in light and dark.
3. If a rule had to bend, change this file and the token in the same change.

## State and performance

- **Views observe the narrowest model.** High-frequency state that only one surface shows lives in its own `ObservableObject` on the controller: palette search (`PaletteSearch`), find (`FindState`), All-pages counts (`PageDirectoryModel`). Typing in one of them never re-renders the outline or sidebar.
- **Publish only real changes.** Assign published values through `update(_:to:)`, which skips equal values.
- **Rows are `Equatable` over everything they display** (`.equatable()`), and read nothing else from the controller in `body`; computed inputs (find matches) are passed in.
- **Writes refresh through the change feed.** After any write, local or external, call `applyChanges()`; it patches stale rows and reloads only pages whose tree changed. Navigation calls `loadView()`. Never reload the page list on navigation.
- **Slow reads leave the main thread.** Search and block-ref completion run on the interactive `worker`, counts and bulk work on `background`, each through a `SingleFlight` so only the newest request runs. Never queue interactive work behind background work.
- **Measure at scale.** `PITH_PERF=1 swift test -c release --filter PerformanceTests` includes a 10k-page run; `PITH_SEED_PATH=<file>` writes a large graph for Instruments.

