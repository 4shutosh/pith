# pith — Sync design and work plan (M8)

This is the design for sync and the ordered list of tasks that build it. It is written so an agent can pick up the next unchecked task and finish it without further context beyond [ARCHITECTURE.md](ARCHITECTURE.md) and [AGENTS.md](../AGENTS.md).

**How to work from this document**

- Do tasks in order. Each task is one commit (or a few), and each has a "Done when" list that must be fully true.
- Run the checks in AGENTS.md before calling a task done. Every rule there applies (no comments, no `unwrap()` in libraries, typed errors, tests with hand-written expected values, prove each test by breaking the code).
- If a task conflicts with ARCHITECTURE.md or with a decision in §1 below, stop and ask. Do not improvise a different model.
- Tick the task's checkbox in this file in the same commit that completes it.

---

## 1. Decisions

| # | Decision | Why |
|---|---|---|
| S1 | **Blind ordered log.** The server stores an append-only list of encrypted entries per graph and assigns each a `server_seq`. It never reads content. | Server ordering gives one linear history that is simple to reason about; encryption on the client keeps notes private. |
| S2 | **Push is compare-and-swap on the head.** A client appends only if the head is still the seq it last pulled. Otherwise it pulls, rebases, retries. | Every entry in the log is already valid against the entry before it, so receivers never resolve conflicts. |
| S3 | **Conflicts are resolved only by the device that is rebasing**, by rewriting its own pending txns (§4). | One place for conflict rules; replicas converge because they replay identical ops in identical order. |
| S4 | **Sync is beside the write path, never in it.** Local writes commit to SQLite and return. A pending entry is a txn row with `server_seq IS NULL`. | Offline is the normal state. The app works fully with no server configured. |
| S5 | **`version` is a local counter.** `expected_version` is stripped from ops before they go on the wire and is never checked for remote ops. | Remote ops are valid by position in the log. D9 still protects local writers. |
| S6 | **Remote txns keep their authored `id`, `ts`, `origin`, `actor`, `session`, `summary`, `undoes`, `undo_group`**, and gain `device_id` and `server_seq`. Undo stacks are scoped to the local device, and a later edit from another device is an undo conflict. | The activity feed can show which agent did what on another device; undo never silently overwrites work done elsewhere. |
| S7 | **All sync logic is Rust.** State, rebase and conflict rules live in `pith-core`; encryption, transport and the cycle driver live in `pith-sync`; apps only decide when to run a cycle and where the key is stored. | Android and macOS cannot diverge in behaviour. |
| S8 | **Rebase is total.** A pending op that cannot be re-applied is rewritten or dropped and recorded; it never aborts the rebase. Text is never dropped. Only internal errors (SQLite, invariant violation, decoding) roll back. | A replica must never be wedged by an unforeseen combination of edits. |
| S9 | **Calendar and focus need nothing from the server.** Planning data is `key:: value` text in blocks. Calendars are read on the device (EventKit, CalendarContract). A running focus timer is view state. | The server stays blind. See §9. |

**Four of these change existing rules and need the owner's confirmation before task T0 is committed:**

1. S6 replaces "remote changes enter through `apply_ops` with `origin=sync`" in ARCHITECTURE.md §6. `Origin::Sync` stays in the enum but is used only for txns the sync layer itself authors (none in v1).
2. Rebase deletes and re-inserts *pending* txn rows (§4). This is an exception to "history rows are never mutated", limited to txns that have never been pushed.
3. Rebase physically deletes pages and blocks that were created by pending txns before re-creating them (§4, unapply). This is an exception to D7 (soft delete everywhere), limited to rows no other replica has ever seen.
4. `pith-server` has its own SQLite file for encrypted entries. AGENTS.md says "SQL lives only in `pith-core`"; T7 amends it to "SQL against the graph database lives only in `pith-core`". Bootstrap (`load_snapshot`, T5) writes rows into an empty database without `apply_ops`, an exception to D5 limited to an empty replica.

**Out of scope for M8:** tombstone GC (no purge may run on a synced graph until a purge design exists), server-side log pruning, merging two non-empty graphs, a web client, push notifications, multiple users per graph, a hosted multi-user service. M8 is one user, self-hosted; §9 lists the few choices made now so a hosted service stays possible.

**Threat model.** The server and the network are untrusted for confidentiality and integrity: they see entry sizes, timing, graph and entry ids, and nothing else, and any change, reorder, splice or mid-log removal of entries is detected (§5). The server is trusted for availability only. It can withhold the newest entries from a device (a freeze) and no client can detect that from the log alone; checkpoints from other devices narrow the window but do not close it.

---

## 2. Crates

```
crates/core/src/sync.rs   pith-core     sync tables, pending queue, apply_remote, rebase, snapshot, canonical state
crates/sync/              pith-sync     envelope encryption, Transport trait, HTTP transport, sync cycle, in-memory server for tests
crates/server/            pith-server   binary: HTTP API over its own SQLite file of opaque entries
```

- `pith-core` gains no network or crypto dependency.
- `pith-sync` depends on `pith-core`. `pith-ffi` and `pith-cli` depend on `pith-sync`.
- `pith-server` depends on neither `pith-core` nor `pith-sync`; it shares only the JSON shapes in §6, defined in a small `protocol` module inside `pith-sync` that the server may import if that stays dependency-light, otherwise duplicated and covered by a contract test.
- Blocking HTTP on the client (`ureq`), so FFI needs no async runtime. `axum` + `tokio` on the server.

---

## 3. Schema (migration V8)

```sql
ALTER TABLE txns     ADD COLUMN device_id BLOB;          -- NULL = authored here before sync existed
ALTER TABLE txns     ADD COLUMN server_seq INTEGER;      -- NULL = not yet in the log
CREATE UNIQUE INDEX idx_txns_server_seq ON txns(server_seq) WHERE server_seq IS NOT NULL;

ALTER TABLE view_log ADD COLUMN id BLOB;                 -- uuidv7, entry identity on the wire
ALTER TABLE view_log ADD COLUMN device_id BLOB;
ALTER TABLE view_log ADD COLUMN server_seq INTEGER;
CREATE UNIQUE INDEX idx_view_log_id ON view_log(id) WHERE id IS NOT NULL;
CREATE UNIQUE INDEX idx_view_log_server_seq ON view_log(server_seq) WHERE server_seq IS NOT NULL;

CREATE TABLE sync_state (            -- zero or one row
    graph_id BLOB NOT NULL,
    device_id BLOB NOT NULL,
    pulled_seq INTEGER NOT NULL,     -- highest server_seq applied locally
    head_hash BLOB NOT NULL,         -- hash of the entry at pulled_seq (32 zero bytes at seq 0)
    snapshot_seq INTEGER NOT NULL,   -- seq of the newest snapshot the server is known to hold
    txn_floor INTEGER NOT NULL,      -- txns.seq at enable time; older rows are never pending
    view_floor INTEGER NOT NULL,     -- same for view_log.seq
    rebase_epoch INTEGER NOT NULL    -- bumped on every rebase
);

CREATE TABLE sync_conflicts (        -- local only, never synced
    seq INTEGER PRIMARY KEY,
    ts INTEGER NOT NULL,
    txn_id BLOB NOT NULL,
    kind TEXT NOT NULL,              -- see §4
    entity_id BLOB NOT NULL,
    copy_id BLOB                     -- the conflict-copy block, when one was made
);
```

- **Pending txn:** `server_seq IS NULL AND seq > txn_floor`, with `device_id` equal to the local device or NULL. Same rule for `view_log` with `view_floor`.
- `apply_ops` stamps `device_id` from `sync_state` when a row exists, and gives each new `view_log` row an `id`.
- **Change cursor.** `ChangeCursor` gains `rebase_epoch`; `changes_after` answers `reload_all` when it differs. The epoch is bumped on *every* rebase because `txns.seq` is a plain rowid: rebase deletes tail rows and SQLite reuses their seqs, so a cursor taken before a rebase can no longer be diffed. (Allocating explicit seqs above the pre-rebase maximum would keep the fine-grained feed; that is an optimisation for later, not part of M8.)
- **Undo conflict.** The undo conflict check treats a later txn as foreign when its `actor` differs **or** its `device_id` differs from the txn being undone (NULL counts as the local device). Without this, undoing on one device silently overwrites a newer edit made by the same actor on another.
- `updated_at`, `created_at`, `updated_by`, `created_by` written by a remote txn come from that txn's `ts` and `actor`, not from the local clock.
- **Tombstones follow their parent's page.** Today a cross-page `move_block` rewrites `page_id` only for live descendants, so a tombstoned child keeps the old page and a later `restore_block` fails with `ParentPageMismatch`. `restore_block` carries no `page_id`, so rebase cannot fix this per device. The op rule changes instead: `move_block` rewrites `page_id` for the whole subtree, tombstoned blocks included, and the invariant "a block's `page_id` equals its parent's" holds for tombstones too. V8 repairs existing rows by setting each block's `page_id` to its parent's, top-down, until none differ.

---

## 4. Core algorithms (`sync.rs`)

### Entry

The unit on the wire, before encryption:

```json
{ "format": 1, "kind": "txn", "id": "<uuid>", "device_id": "<uuid>", "ts": 1764547200000,
  "origin": "user", "actor": "me", "session": null, "summary": "…",
  "undoes": null, "undo_group": null, "ops": [ /* forward ops, expected_version removed */ ] }
{ "format": 1, "kind": "view", "id": "<uuid>", "device_id": "<uuid>", "ts": 1764547200000,
  "actor": "me", "op": { /* set_collapsed | set_page_favorite */ } }
```

Forward ops as logged are already canonical: content holds UUID refs and any page created for a new `[[Title]]` is a logged `CreatePage` earlier in the same txn. Replaying them mints no ids. T2 proves this with a test.

An entry with `format` greater than the client understands, or an op the client cannot decode, stops the cycle with `Error::SyncFormatTooNew`. Nothing is skipped and local editing continues.

### View ops under sync

When applied from an entry or re-applied in a rebase, `set_collapsed` and `set_page_favorite` set the flag on the row **whether or not it is tombstoned**. Setting a flag commutes with delete and restore, so the order of a view op relative to a delete cannot change the final state. The liveness check stays for local callers.

### `pending_entries(max_count)`

The first `max_count` of: all pending txns in `seq` order, then all pending view entries in `seq` order. Txns first guarantees that a view op's target has been created; the rule above makes every other ordering harmless. Pushing any prefix of this list is safe, which is what lets the cycle push in batches (§7).

### `apply_remote(after_seq, entries, new_head_hash)` — one `BEGIN IMMEDIATE`

`entries` are the log entries with seqs `after_seq + 1 ..`, contiguous.

0. **Guard.** Read `sync_state.pulled_seq` inside the transaction. If it is at or past the last entry's seq, return `Applied::AlreadyApplied` and change nothing. If it is anything other than `after_seq`, return `Applied::Stale` and change nothing; the caller restarts its cycle. This is what makes two processes syncing one database safe.
1. Partition `entries` into *own* (id already present locally) and *foreign*.
2. If there are no foreign entries: set `server_seq` on the own rows, advance `pulled_seq` and `head_hash`, commit.
3. Otherwise rebase:
   1. Record `(id, version, content or title)` for every entity touched by pending txns.
   2. **Unapply** every pending txn, newest first, without writing history. Within a txn, take its ops in reverse `ops.seq` order; for each op apply its stored inverse ops in their stored order (the same order undo uses):
      - a pending `create_page` or `insert_block` is undone by physically deleting the row and its derived rows (refs, props, tasks, FTS). The stored inverse is a soft delete and must not be used here: it would leave a tombstone that makes re-creation fail with `AlreadyExists` and that other replicas do not have.
      - every other op is undone by applying its stored inverse ops.

      Delete those `txns`, `ops`, `txn_blocks` rows, keeping the txns in memory. Read every pending `view_log` row into memory and delete it too; its flag change is not reversed (view ops have no inverse and are last-write-wins). Own entries in this batch, txn or view, are among the deleted rows and are treated as remote from here on, so step 3 can insert them without an id collision.
   3. Apply each entry in `server_seq` order through the normal op application and derivation, with expected versions removed, writing a txn row with the authored metadata plus `device_id` and `server_seq`. View entries apply and append to `view_log`. While doing so, build the **remote effects** (below).
   4. Re-apply each remaining pending txn, oldest first, op by op under the rules below. A txn keeps its `id` and gets a new local `seq`. Its stored forward and inverse ops are replaced by what was actually applied. A txn left with no ops is not re-inserted.
   5. Re-apply the remaining pending view entries, with page ids remapped (below), each re-inserted into `view_log` with its original `id` and a new `seq`. One whose target row does not exist is dropped and not re-inserted.
   6. For every entity recorded in step 1 whose content or title is unchanged, restore its recorded `version`, so an open editor does not see a false conflict.
   7. Bump `rebase_epoch`.
   8. Advance `pulled_seq` and `head_hash`, check invariants, commit.

Any internal error rolls the whole transaction back. A replica is never left half-rebased.

### Remote effects

Collected in step 3.3, as separate sets, because the rules distinguish them:

| Set | Holds |
|---|---|
| `content_edited` | blocks whose content a remote op changed |
| `moved` | blocks a remote op moved |
| `deleted` | blocks and pages tombstoned by a remote op (including descendants and page contents) |
| `created` | blocks and pages created by a remote op |
| `subtree_touched` | every ancestor of a block that a remote op inserted, edited, moved or restored, taken at the time of that op |
| `page_touched` | pages on which a remote op inserted, edited, moved or restored any block |
| `renamed` | pages a remote op renamed |

### Rebase state

Kept for the duration of one rebase:

- `page_remap`: local page id → remote page id, filled when a pending `create_page` collides. Applied to every later pending op and pending view entry: the `id` of page ops (`rename_page`, `delete_page`, `restore_page`, `set_page_tracked`, `set_page_default_tag`, `set_page_document_mode`, `set_page_favorite`), every `page_id` field, and `[[uuid]]` / `#[[uuid]]` refs inside content.
- `copy_of`: block id → its conflict-copy block id, filled when an `edit_edit` conflict makes a copy. Later pending `update_block` ops on that block update the copy instead, so a typing burst of many pending txns produces exactly one copy holding the latest local text.

### Helpers

- **Restore chain of X:** restore X's page if it is tombstoned, then X's tombstoned ancestors from the top down, then X, each as an explicit `restore_page` / `restore_block` op in the rewritten txn. If the page cannot be restored because its title or journal day is now held by another live page, the chain is *blocked*.
- **Conflict copy of B with text T:** `insert_block` of a new block directly after B (same parent, order key between B and its next sibling), content `T\nconflict-of:: ((<B id>))`.
- **Last-resort home:** when a text-carrying op (`insert_block`, `update_block`) cannot be placed, its text goes into a new top-level block at the end of the live page that now holds the blocked page's title or journal day. If there is no such page, the home is the journal page for the day of the txn's `ts`, created with an explicit `create_page` op in the rewritten txn when it does not exist. An update's text gets the `conflict-of::` line and the new block is recorded in `copy_of`, so later pending updates of the same block land on it; an insert keeps its own block id and content. Kind `rehomed`.
- **Tentative steps:** restores made on behalf of an op are done inside a SQLite `SAVEPOINT`. If the op ends up dropped, the savepoint is rolled back, so a dropped op leaves no restored blocks behind.

### Rules for re-applying one pending op

First apply `page_remap`. Then, if the op's targets appear in no remote-effects set and it applies cleanly, re-apply it unchanged. Otherwise the rows below apply, and **they compose**: more than one can hold for the same op, in this fixed order.

- `update_block` B: (1) `copy_of` has B → update the copy, done. (2) B, an ancestor or its page is tombstoned → restore chain of B. (3) B in `content_edited` → conflict copy; otherwise apply the update. A block the remote side edited and then deleted is therefore restored with the remote text and gets a conflict copy.
- `move_block` B: (1) B tombstoned → restore chain of B. (2) target parent or page tombstoned → restore chain of the target. (3) align the op's `page_id` with the target parent's current page. (4) cycle check. A drop at any step rolls back the restores of earlier steps.
- `insert_block`: (1) parent or page tombstoned → restore chain. (2) align `page_id` with the parent's current page.

| Pending op | Situation after remote ops | Result | `sync_conflicts.kind` |
|---|---|---|---|
| `update_block` B | `copy_of` has B | Update the copy with the new text plus its `conflict-of::` line. | — |
| `update_block` B | B in `content_edited` | Remote content stays. Make a conflict copy of B. Record it in `copy_of`. | `edit_edit` |
| `update_block` B | B, an ancestor, or its page is tombstoned | Restore chain of B, then the update. If blocked: last-resort home. | `edit_delete` |
| `insert_block` | parent or page is tombstoned | Restore chain of the parent (or the page), then insert. If blocked: last-resort home. | `into_deleted` |
| `insert_block` / `move_block` | target parent is now on a different page | Rewrite the op's `page_id` to the parent's current page. | — |
| `move_block` B | B is tombstoned | Restore chain of B, then the move. If blocked: drop. | `edit_delete` |
| `move_block` B | target parent or page is tombstoned | Restore chain of the parent (or page), then the move. If blocked: drop. | `into_deleted` |
| `move_block` B | B in `moved` | Local move applies. | — |
| `move_block` B | the move would now be a cycle | Drop. | `move_cycle` |
| `delete_block` B | B already tombstoned | Drop silently. | — |
| `delete_block` B | B in `content_edited` or `subtree_touched` | Drop. | `delete_edit` |
| `restore_block` B | B is live | Drop silently. | — |
| `restore_block` B | parent or page tombstoned | Restore chain of B. If blocked: drop. | `into_deleted` |
| `create_page` | a live page has the same `title_lower` or `journal_day` | Drop the create. Add local id → that page's id to `page_remap`. | — |
| `rename_page` P | title held by another live page | Rename to `Title (2)`, counting up until free. | `title_taken` |
| `rename_page` P | P in `renamed` | Local rename applies. | — |
| `rename_page` P | P is tombstoned | Restore P, then rename. If blocked: drop. | `title_taken` |
| `delete_page` P | P already tombstoned | Drop silently. | — |
| `delete_page` P | P in `page_touched` | Drop. | `delete_edit` |
| `restore_page` P | P is live | Drop silently. | — |
| `restore_page` P | title or journal day held by another live page | Drop. | `title_taken` |
| `set_page_tracked`, `set_page_default_tag`, `set_page_document_mode` | anything | Apply; drop silently if its precondition no longer holds. | — |
| **any op** | still fails with a precondition error after the rules above | Text-carrying op: last-resort home. Any other op: drop. | `rehomed` / `dropped` |

The last row is what makes rebase total (S8). Precondition errors are the typed errors op application returns for state it does not accept (`NotFound`, `AlreadyExists`, `ParentPageMismatch`, `CycleDetected`, title and journal collisions, tag-flag rules). Everything else is internal and aborts.

Duplicate `order_key` values between siblings are legal and ordered by id (D11). Rebase does not rewrite keys.

### Snapshot

- `write_snapshot(writer)`: every `pages` and `blocks` row, tombstones included, with content columns, flags, timestamps and attribution, plus `pulled_seq` and `head_hash`. No history, no derived tables, no `version`. Runs in one read transaction. **Refuses with a typed error when any txn or view entry is pending**, so unpushed local state is never baked into a snapshot labelled with a server seq.
- `load_snapshot(reader, device_id)`: only into a database with no pages, blocks or txns. Inserts rows, creates `sync_state`, runs `rebuild_derived`, checks invariants.

### Canonical state

`write_canonical_state(writer)` streams a deterministic byte encoding of all pages (ordered by id: id, title, journal_day, document_mode, favorite, tracked, default_tag, deleted flag) and all blocks (ordered by id: id, page_id, parent_id, order_key, content, collapsed, deleted flag). Two replicas at the same `pulled_seq` with nothing pending must produce identical bytes. `version`, `seq` and timestamps are excluded.

### Enabling and joining

- `enable_sync(graph_id, device_id)`: creates `sync_state` with `pulled_seq = 0`, `snapshot_seq = 0`, floors at the current max seqs. The caller then uploads a snapshot at seq 0.
- Joining an existing graph requires an empty database and goes through `load_snapshot`. A non-empty database is refused with a typed error.

---

## 5. Encryption (`pith-sync`)

- **Graph key:** 32 random bytes, created by the first device.
- **Derived keys:** HKDF-SHA256 with salt = the 16 `graph_id` bytes and info `"pith-sync-v1-enc"` → `enc_key` (32 bytes), info `"pith-sync-v1-mac"` → `mac_key` (32 bytes).
- **Body layout:** `0x01 || nonce (24 bytes) || ciphertext || tag`. The leading byte is the envelope version; an unknown value is `SyncFormatTooNew`.
- **Entry body:** XChaCha20-Poly1305 over the entry JSON with a random nonce; associated data is `graph_id || entry_id` (raw 16-byte ids). The plaintext carries `prev_hash`.
- **Hash chain:** `prev_hash` is the SHA-256 of the previous entry's complete raw body bytes as laid out above (not a text encoding of them); 32 zero bytes for the first entry. The client verifies the chain on every pull against `sync_state.head_hash` and fails with `Error::SyncLogTampered` on a break. This detects change, reorder, splice and mid-log removal. It does not detect withholding of the newest entries (§1, threat model).
- **Snapshot body:** the snapshot is zstd-compressed, then encrypted the same way with associated data `graph_id || "snapshot" || seq (u64 big-endian)`.
- **Checkpoint:** `HMAC-SHA256(mac_key, graph_id || seq (u64 big-endian) || canonical_state)`, so a checkpoint cannot be replayed for another graph or seq.
- **Key transfer:** the key is shown as grouped base32 text (and as a QR code by the app). Storage is the app's job (Keychain, Android Keystore); the CLI reads it from a file with `0600` permissions or `PITH_SYNC_KEY`.
- Use maintained crates (`chacha20poly1305`, `hkdf`, `sha2`, `hmac`, `zstd`). Do not write primitives.

---

## 6. Server protocol (`pith-server`)

All bodies are opaque to the server. Every request carries a bearer token; TLS is terminated by a reverse proxy.

**Auth is one function: token → the graphs it may use.** In M8 that function knows a single token, set by flag or environment variable and compared in constant time, which may use every graph. Handlers call the function and never compare tokens themselves, so per-device tokens and accounts can replace it later without touching the routes or the clients.

**Refusals clients must understand from the first version**, because clients already installed cannot learn new ones:

| Status | Meaning | Client outcome |
|---|---|---|
| `401` | token missing or unknown | `SyncOutcome::Unauthorized`; stop cycling until the token changes |
| `403` | token valid, not allowed this graph | `SyncOutcome::Forbidden`; stop cycling |
| `410` | the log before some seq has been pruned and this device is behind it | `SyncOutcome::LogPruned`; stop cycling. The device must re-bootstrap from the snapshot |
| `413` | body over a limit | `SyncOutcome::TooLarge`; surfaced, not retried. With batched pushes (§7) this means one single entry is over the limit |
| `429` with `Retry-After` | too many requests | wait that long, then retry |
| `507` | storage quota for this graph is full | `SyncOutcome::QuotaExceeded`; pulls continue, pushes stop |
| any other `4xx` | a refusal this client does not know | `SyncOutcome::Refused(status)`; stop cycling, keep working locally |

The M8 server only ever sends `401` and `413` from this list. The client handles all of them.

| Request | Behaviour |
|---|---|
| `POST /v1/graphs/{graph}/entries` `{ "after": N, "entries": [{ "id", "body" }] }` (JSON, bodies base64) | If head ≠ N → `409 { "error": "head_moved", "head" }`. If any entry id already exists in the graph → `409 { "error": "duplicate_entry", "id" }`. In both cases nothing is appended. Else append all in order and return `200 { "head" }`. |
| `GET /v1/graphs/{graph}/entries?after=N&limit=K&wait=S` | `{ "entries": [{ "seq", "id", "body" }], "head", "snapshot_seq" }` with entries of seq > N, at most K. With `wait` and none available, hold the request up to S seconds until the head moves. |
| `PUT /v1/graphs/{graph}/snapshot?seq=N` (`application/octet-stream`) | Store the body as the latest snapshot if N is greater than the stored one's seq, or none is stored. Otherwise `409 { "snapshot_seq" }`: another device already uploaded one at least as new. The client records that seq and treats it as success. |
| `GET /v1/graphs/{graph}/snapshot` | Raw snapshot body with its seq in a response header, or `404`. |
| `PUT /v1/graphs/{graph}/checkpoints/{seq}` `{ "device", "mac" }` | Store this device's checkpoint for that seq. |
| `GET /v1/graphs/{graph}/checkpoints?seq=N` | Every device's checkpoint for exactly seq N. |

- **No partial appends and no silent dedupe.** Skipping an existing entry inside a batch would break the hash chain for every client, because each entry's `prev_hash` covers the bytes of the one before it. A retried push is safe without dedupe: after a lost `200` the head has moved, the retry gets `head_moved`, and the following pull returns the client's own entries, which `apply_remote` marks as pushed. `duplicate_entry` is a client bug and is surfaced, not retried.
- **Limits, all configurable:** `wait` capped at 30 s, `limit` capped at 1,000, entries request body 8 MiB, snapshot body 256 MiB. Set these per route; the framework default body limit is too small for snapshots.
- **Storage** is one SQLite file: `entries(graph, seq, id, body)` with `UNIQUE(graph, id)`, `snapshots(graph, seq, body)`, `checkpoints(graph, seq, device, mac)`. Appends for one graph are serialised.
- **Runtime:** SQLite work runs off the async workers (`spawn_blocking` or one writer thread). Long-poll waits on a per-graph notifier, never by polling the database.

---

## 7. Sync cycle (`pith-sync`)

```
cycle(store, transport, key):
  loop:
    if store has pending entries:
      pull every entry after pulled_seq up to the head into memory, verifying the chain
      store.apply_remote(pulled_seq, all of them)            one rebase, one transaction
    else:
      pull in pages of K; store.apply_remote(pulled_seq, page) per page
    on Stale → restart the loop

    batch = store.pending_entries(PUSH_MAX_ENTRIES)        500
    if batch is empty: break
    encrypt batch with prev_hash chained from head_hash
    trim batch to the longest prefix under PUSH_MAX_BYTES    4 MiB of request body, at least one entry
    push after = pulled_seq
      200        → store.apply_remote(pulled_seq, those entries)   all own: marks them; loop for the rest
      head_moved → continue
  if nothing pending and pulled_seq advanced:
    put checkpoint at pulled_seq; get checkpoints for that seq and compare
  if nothing pending and pulled_seq − snapshot_seq ≥ SNAPSHOT_EVERY (5,000):
    write_snapshot → compress → encrypt → PUT; record snapshot_seq (also on a 409)
```

- **Pushes are batched** by entry count and by encrypted size, well under the server's body limit, so a bulk import or a long offline session never hits `413`. Each batch is its own compare-and-swap; if another device pushes between two batches, the next one gets `head_moved` and the loop rebases what is left.
- **Retries back off.** After a network error or any `5xx`, the next attempt waits with exponential backoff and random jitter (starting near 1 s, capped near 5 min, reset on success), so a restarted server is not hit by every device at once. Long-poll reconnects use the same backoff.
- **One rebase per cycle.** With pending entries, the whole remote tail is applied in a single `apply_remote`, so pending txns are unapplied and re-applied once and conflict outcomes do not depend on page size. This holds the write lock for the length of the tail; T9 measures it and sets the budget. With nothing pending there is no rebase, so pages are applied in short transactions.
- A cycle is safe to kill at any point and safe to run from two processes at once: every store step is one transaction guarded by `after_seq`, and a push either appends a whole batch or nothing.
- `snapshot_seq` is refreshed from every pull response, so a device does not upload a snapshot another device already uploaded.
- A checkpoint mismatch returns `SyncOutcome::Diverged`. The app tells the user. Repair is: export any text written since, re-bootstrap from snapshot. Nothing is repaired silently.
- `Transport` is a trait with two implementations: `HttpTransport` and `MemoryServer` (for tests; can be told to fail, delay, duplicate, lose the response of any call, or answer with any refusal in §6).
- A refusal never touches local data. Editing continues, entries stay pending, and the outcome is reported for the app to show.
- Apps trigger cycles: on launch, about 1–2 s after local writes go idle, when a long-poll reports the head moved, and on network return.

---

## 8. Tasks

### Core

- [x] **T0 — Record the design.** Rewrite ARCHITECTURE.md §6 to state the chosen model timelessly (decisions S1–S9, the threat model, the rebase rules, snapshot and canonical state, the four exceptions in §1). Extend the §2 invariant on `page_id` to tombstoned blocks. Add `pith-sync` and `pith-server` to §5.
  *Done when:* §6 no longer lists options; nothing in ARCHITECTURE.md contradicts this file; the owner has confirmed the four exceptions.

- [x] **T1 — Schema V8, device stamping, undo scoping.** Migration, `sync_state` accessors, `enable_sync`, `device_id` stamped by `apply_ops`, view_log `id`, undo stacks filtered to the local device, undo conflict on a later txn from another device, `rebase_epoch` in `ChangeCursor`, `move_block` carrying tombstoned descendants to the new page.
  *Done when:* a V7 database migrates with data intact; a V7 database holding a tombstoned block whose `page_id` differs from its parent's has it repaired by the migration; a test deletes a child, moves its parent to another page, restores the child and asserts it is live on the new page, and the inverse of that move puts both back on the old page; a test shows `undo_last` on device A never selects a txn whose `device_id` is B; a test where A edits a block, then a txn by the same actor from device B edits it, shows undoing A's txn returns `UndoConflict` and leaves B's text in place; a test shows a changed `rebase_epoch` yields `reload_all`.

- [ ] **T2 — Entries out and in, no conflicts.** `pending_entries`, entry (de)serialisation with `expected_version` removed, view ops applying to tombstoned rows under sync, `apply_remote` with its guard for the cases "all own" and "foreign with nothing pending".
  *Done when:* for every op kind, a test applies it on replica A, carries the entry to an empty-pending replica B, and asserts B's rows against hand-written values, including `updated_at` and `updated_by` from the entry and unchanged page count when content contains refs (no ids minted); collapse-then-delete of one block on A reaches B as delete then collapse and both replicas hold the same collapsed flag on the tombstone; calling `apply_remote` twice with the same batch returns `AlreadyApplied` and changes nothing; calling it with an `after_seq` behind or ahead of `pulled_seq` returns `Stale` and leaves `pulled_seq` and `head_hash` untouched; an unknown `format` returns `SyncFormatTooNew` and changes nothing.

- [ ] **T3 — Rebase.** Exact unapply, remote effects, `page_remap`, `copy_of`, the helpers, every rule row, the total fallback, version restore, `sync_conflicts`, `rebase_epoch`.
  *Done when:*
  - each row of the rule table has a scripted two-replica test asserting the final tree, contents and `sync_conflicts` rows as literals, then pushes the rebased entries to the other replica and asserts both produce identical canonical state;
  - a pending txn that created a page and a block is rebased over an unrelated remote txn and afterwards exists exactly once, live, with no tombstone row for either id;
  - a block the remote side edited and then deleted, with a pending local edit, ends restored with the remote text plus one conflict copy; a pending move whose source was restored and which is then dropped as a cycle leaves the source tombstoned;
  - a pending collapse made before a rebase is still pending afterwards with the same `id`, exactly one `view_log` row carries that id, and a mixed pull containing an own view entry plus a foreign txn commits;
  - a re-homed edit followed by a second pending edit of the same block produces one re-homed block holding the second text; re-homing with no page to fall back to creates the journal page for the txn's day through an explicit `create_page` in the rewritten txn, and the result replays on the other replica;
  - a pending `create_page` that collides is dropped, no row with the local page id exists afterwards, and a later pending rename, favorite and block insert all land on the remote page;
  - eight pending txns editing one block, rebased over a remote edit of that block, produce exactly one conflict copy holding the eighth text;
  - an op made to fail with a precondition the table does not name is dropped or re-homed, recorded, and the rebase commits;
  - a `ChangeCursor` taken before a rebase that dropped nothing still yields `reload_all` afterwards;
  - a test forces an internal error mid-rebase and asserts pages, blocks and txns are unchanged;
  - a block untouched by remote keeps its `version` across a rebase.

- [ ] **T4 — Canonical state and simulation.** `write_canonical_state`; a seeded simulation in `crates/core/tests` with 3 replicas and an in-test log: random ops from every kind including view ops, random partitions, random interleaving of pull and push, typing bursts on one block.
  *Done when:* 1,000 seeds pass with all replicas' canonical bytes equal after a final full sync, `check_invariants` clean on each, and no `apply_remote` call returning an error; a failing seed prints itself for replay; deliberately breaking one rebase rule makes the simulation fail.

- [ ] **T5 — Snapshot.** `write_snapshot`, `load_snapshot`.
  *Done when:* a fixture graph with tombstones, refs, tasks and flags is snapshotted and loaded into an empty store, and search, backlinks and task lists return hand-written expected results; canonical bytes match the source; `write_snapshot` with a pending txn returns a typed error; loading into a non-empty store returns a typed error; a `restore_block` entry for a block tombstoned before the snapshot applies after loading.

### Transport and server

- [ ] **T6 — `pith-sync`: envelope and cycle.** Key derivation, body layout, entry and snapshot encryption, hash chain, checkpoint MAC, `Transport` trait, `MemoryServer`, `cycle` including snapshot refresh.
  *Done when:* key derivation and encryption match vectors produced by an independent tool for a fixed key, graph id, nonce and plaintext; an unknown envelope version byte returns `SyncFormatTooNew`; a flipped byte, a reordered pair and a dropped entry each return `SyncLogTampered`; a checkpoint MAC computed for one seq does not verify for another; with `MemoryServer` losing the response to a push, the next cycle converges with no duplicate txn and no `duplicate_entry` error; two cycles run concurrently against one database file converge with `pulled_seq` never moving backwards; 1,200 pending entries are pushed in three requests and a set of entries totalling over 8 MiB is pushed without any request exceeding `PUSH_MAX_BYTES`; another device pushing between two batches leads to a rebase of the remainder and convergence; after a `5xx` the next attempt is not made before the backoff delay (asserted with an injected clock) and the delay resets after a success; a `409` on snapshot upload is recorded as success with the returned seq; each refusal in §6 produces its listed outcome, leaves pending entries pending, and (for `507`) still applies pulled entries; a `429` is retried after its `Retry-After` and not before; a cycle with pending entries and a 3-page remote tail performs exactly one rebase; after `SNAPSHOT_EVERY` entries a cycle uploads a snapshot and a fresh replica joining from it replays only the entries after it.

- [ ] **T7 — `pith-server`.** HTTP API of §6, token auth, SQLite storage, long-poll, limits. Amend AGENTS.md as in §1.
  *Done when:* integration tests start the server on a random port and cover: head mismatch returns `head_moved` with the head; a batch containing one existing id returns `duplicate_entry` and appends none of the batch; long-poll returns when another client appends and returns empty at the cap; `wait` and `limit` above their caps are clamped; a 64 MiB snapshot is accepted and one over the limit returns 413; a missing or wrong token returns 401; no handler compares a token itself (a test swaps in an auth function that allows one graph and denies another, and the denied graph returns 403 on every route); a snapshot with a lower or equal seq does not replace the stored one and returns `409` with the stored seq; `GET checkpoints?seq=N` returns the checkpoints for exactly N and none for other seqs.

- [ ] **T8 — `HttpTransport` and CLI.** `pith sync init` (creates graph id, device id, key, uploads snapshot), `pith sync join` (downloads snapshot into an empty database), `pith sync` (one cycle), `pith sync --watch` (long-poll loop), `pith sync status` (pulled seq, pending count, conflicts), all with `--output json`.
  *Done when:* a test runs a real `pith-server` and two database files through init, join, offline edits on both, and sync, and asserts both show the same hand-written outline; DEVELOPMENT.md has a "Try sync locally" section that works as written.

### App and proof

- [ ] **T9 — Benchmarks.** Add to `pith-bench`: apply 1,000 remote txns to the 100k-block graph with nothing pending; rebase 50 pending txns over 500 remote and over 5,000 remote (time the write lock is held); write and load a 150k-block snapshot, recording its compressed size; one keystroke save while a 5,000-entry pull is being applied page by page on another connection.
  *Done when:* numbers are measured and recorded, budgets are set from them with the owner, and `--check` gates on them. The keystroke save must stay inside the existing write budget. If the 5,000-entry rebase holds the lock longer than the owner accepts, stop and raise it: the single-rebase rule in §7 needs a design change, not a tweak.

- [ ] **T10 — FFI and macOS.** FFI for init, join, cycle, status and conflicts. A sync loop on the existing background write queue with the triggers in §7. Key in the Keychain. Settings pane to set up or join (key as text and QR). Quiet status indicator (synced, pending count, offline, needs update, diverged). A conflicts list that jumps to each conflict-copy or re-homed block. Follow DESIGN.md and check with snapshot mode.
  *Done when:* two app instances on separate databases edit the same graph, including with the server stopped and restarted, and converge; typing never waits on a cycle (measured with the existing performance tests); a conflict made on purpose appears in the list and its copy block is reachable.

- [ ] **T11 — Checkpoints.** Put and compare checkpoints in `cycle`; `Diverged` surfaced in CLI status and the app.
  *Done when:* a test corrupts one block on one replica outside `apply_ops` and the next idle cycle on that replica reports `Diverged`; untampered replicas never do across the T4 simulation run through `MemoryServer`.

**M8 is done when** two Macs edit the same graph, offline included, and converge, with T0–T11 ticked.

---

## 9. What later work can rely on

- **Android (M9)** links the same `pith-sync` through `pith-ffi`. It supplies Keystore storage and triggers: app foreground, connectivity change, and a WorkManager job. Background sync is best-effort; quick capture is a local write that syncs when the app next runs.
- **Planning data** (scheduled day, estimate, time spent) is `key:: value` text and syncs as ordinary block edits.
- **Calendar** is read and written on each device through the OS calendar store. Events are not stored in the graph; a block that is time-boxed holds a link to its event.
- **Focus timer:** the running timer is a new view-state op (synced, not undoable, last write wins), added when that feature is built. A finished session is written into the block as a property.
- **A hosted service for many users** needs no change to the client, the protocol or the core. Three choices in M8 keep that true: every route is keyed by graph id and graphs share nothing; auth is one function from token to allowed graphs (§6); and clients already understand every refusal a hosted server would send (§6). What it would add is server-side only, with one exception: accounts and per-device tokens, quotas, storage that scales past one SQLite file, and billing. The exception is log pruning. A device that has been offline past the prune point cannot catch up from the log; the `410` refusal is reserved for that now, but the client-side recovery (re-bootstrap from the snapshot while preserving unsynced text) is unbuilt and would be part of that work. Assumptions the M8 protocol bakes in, to revisit then: tokens are long-lived and revocable per device, with no refresh flow in the client; a graph comes into existence on its first write, so a hosted server must decide who may claim a new graph id; and revoking a device does not rotate the graph key, so a revoked device keeps the ability to read anything it can still obtain. The server's storage is an internal detail and can be replaced without a protocol change, so M8 does not abstract it. It would still be a blind service: no web access without the key, no server-side search or sharing, and no way to recover data for a user who loses every device and their key.
- **A headless device** (`pith sync --watch` on a server, holding the key) is just another replica. It is the place for agents that run while every other device is asleep, or for a future bridge to a calendar API.
