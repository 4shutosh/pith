# pith — Sync protocol

How sync works in detail. The decisions (S1–S9), threat model and the exceptions sync makes to general rules are in [ARCHITECTURE.md §6](ARCHITECTURE.md#6-sync); this file is the reference for implementing against them.

**Not covered:** tombstone GC (no purge may run on a synced graph until a purge design exists), server-side log pruning, merging two non-empty graphs, a web client, push notifications, and multiple users per graph. Sync is one user, self-hosted; §8 lists the choices that keep a hosted service possible.

---

## 2. Crates

```
crates/core/src/sync.rs   pith-core     sync tables, pending queue, apply_remote, rebase, snapshot, canonical state
crates/sync/              pith-sync     envelope encryption, Transport trait, HTTP transport, sync cycle, in-memory server for tests
crates/server/            pith-server   binary: HTTP API over its own SQLite file of opaque entries
```

- `pith-core` gains no network or crypto dependency.
- `pith-sync` depends on `pith-core`. `pith-ffi` and `pith-cli` depend on `pith-sync`.
- `pith-server` depends on neither `pith-core` nor `pith-sync`; the two sides share only the JSON shapes in §6.
- Blocking HTTP on the client (`ureq`), so FFI needs no async runtime. `axum` + `tokio` on the server.

---

## 3. Schema

```sql
ALTER TABLE txns     ADD COLUMN device_id BLOB;          -- NULL = authored here before sync was enabled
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
- **Change cursor.** `ChangeCursor` gains `rebase_epoch`; `changes_after` answers `reload_all` when it differs. The epoch is bumped on *every* rebase because `txns.seq` is a plain rowid: rebase deletes tail rows and SQLite reuses their seqs, so a cursor taken before a rebase can no longer be diffed. (Allocating explicit seqs above the pre-rebase maximum would keep the fine-grained feed.)
- **Undo conflict.** The undo conflict check treats a later txn as foreign when its `actor` differs **or** its `device_id` differs from the txn being undone (NULL counts as the local device). Without this, undoing on one device silently overwrites a newer edit made by the same actor on another.
- `updated_at`, `created_at`, `updated_by`, `created_by` written by a remote txn come from that txn's `ts` and `actor`, not from the local clock.
- **Tombstones follow their parent's page.** `restore_block` carries no `page_id`, so a tombstoned child left on its old page by a cross-page move could not be restored, and rebase could not fix that per device. So `move_block` rewrites `page_id` for the whole subtree, tombstoned blocks included, and the invariant "a block's `page_id` equals its parent's" holds for tombstones too. The migration repaired older rows top-down.

---

## 4. Core algorithms (`sync.rs`)

### Entry

The unit on the wire, before encryption:

```json
{ "format": 1, "kind": "txn", "id": "<uuid>", "device_id": "<uuid>", "ts": 1764547200000,
  "origin": "user", "actor": "me", "session": null, "summary": "…",
  "undoes": null, "undo_group": null, "ops": [ /* forward ops, expected_version removed */ ] }
{ "format": 1, "kind": "view", "id": "<uuid>", "device_id": "<uuid>", "ts": 1764547200000,
  "actor": "me", "op": { /* a view-state op */ } }
```

Forward ops as logged are already canonical: content holds UUID refs and any page created for a new `[[Title]]` is a logged `CreatePage` earlier in the same txn. Replaying them mints no ids.

An entry with `format` greater than the client understands, or an op the client cannot decode, stops the cycle with `Error::SyncFormatTooNew`. Nothing is skipped and local editing continues.

### View ops under sync

When applied from an entry or re-applied in a rebase, view-state ops (`set_collapsed`, `set_page_favorite`, `set_page_show_linked_refs`, `set_page_show_unlinked_refs`) set the flag on the row **whether or not it is tombstoned**. Setting a flag commutes with delete and restore, so the order of a view op relative to a delete cannot change the final state. The liveness check stays for local callers.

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
- Setting up sync enables it and uploads the first snapshot; if anything before that upload is stored fails, the setup is abandoned so it can be retried with a new graph. A graph that has pushed or pulled anything is never abandoned this way.
- Joining an existing graph requires an empty database and goes through `load_snapshot`. A non-empty database is refused with a typed error. Apps therefore open a joined graph as a new tree (its own database file and its own sync credentials) and never merge it into the open one; a tree that already syncs one graph is never pointed at another.

---

## 5. Encryption (`pith-sync`)

- **Graph key:** 32 random bytes, created by the first device.
- **Derived keys:** HKDF-SHA256 with salt = the 16 `graph_id` bytes and info `"pith-sync-v1-enc"` → `enc_key` (32 bytes), info `"pith-sync-v1-mac"` → `mac_key` (32 bytes).
- **Body layout:** `0x01 || nonce (24 bytes) || ciphertext || tag`. The leading byte is the envelope version; an unknown value is `SyncFormatTooNew`.
- **Entry body:** XChaCha20-Poly1305 over the entry JSON with a random nonce; associated data is `graph_id || entry_id` (raw 16-byte ids). The plaintext carries `prev_hash`.
- **Hash chain:** `prev_hash` is the SHA-256 of the previous entry's complete raw body bytes as laid out above (not a text encoding of them); 32 zero bytes for the first entry. The client verifies the chain on every pull against `sync_state.head_hash` and fails with `Error::SyncLogTampered` on a break. This detects change, reorder, splice and mid-log removal. It does not detect withholding of the newest entries (threat model in ARCHITECTURE.md §6).
- **Snapshot body:** the snapshot is zstd-compressed, then encrypted the same way with associated data `graph_id || "snapshot" || seq (u64 big-endian)`.
- **Checkpoint:** `HMAC-SHA256(mac_key, graph_id || seq (u64 big-endian) || canonical_state)`, so a checkpoint cannot be replayed for another graph or seq.
- **Key transfer:** the key is shown as grouped base32 text (52 characters, four groups of four per line). A device that already syncs offers an invite, `pith-sync://join?server=<url>&graph=<uuid>&key=<base32>&token=<server token>`, as a QR code and a link. The token is included so a new device joins without typing it; it adds little exposure because the invite already carries the graph key, which is the more sensitive secret. `token` is optional: an invite without it still reads, and the joining device then asks for the token. Apps show an invite only on request, hide it again after a minute, keep it out of screenshots and screen sharing where the platform allows, and mark a copied invite as sensitive. Per-device tokens with a short-lived pairing code would remove the shared token from invites, and are the intended successor once the server issues per-device tokens. Encoding, decoding, key cleanup and grouping, and server-address normalisation (a bare host gets `https://`) live in `pith-sync::invite` so every app reads and writes the same invite. Storage is the app's job (Keychain, Android Keystore); the CLI reads it from `--key`/`PITH_SYNC_KEY` or a `0600` file via `--key-file`/`PITH_SYNC_KEY_FILE`.
- Use maintained crates (`chacha20poly1305`, `hkdf`, `sha2`, `hmac`, `zstd`). Do not write primitives.

---

## 6. Server protocol (`pith-server`)

All bodies are opaque to the server. Every request carries a bearer token; TLS is terminated by a reverse proxy.

**Auth is one function: token → the graphs it may use.** Today that function knows a single token of at least 32 characters, read from an environment variable or a file (never a command-line argument, which other users of the machine can see) and compared in constant time, which may use every graph. It runs as middleware before any request body is read, so an unauthenticated request costs the server nothing but its headers. Handlers never compare tokens themselves, so per-device tokens and accounts can replace it later without touching the routes or the clients.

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

`pith-server` only sends `401`, `403` and `413` from this list, plus `400` for a request no correct client makes (a body that is not valid base64, a snapshot labelled with a seq outside `0..=head`, or an upload whose connection broke off) and `408` for an upload that sent nothing for the idle timeout; the client handles all of them.

| Request | Behaviour |
|---|---|
| `POST /v1/graphs/{graph}/entries` `{ "after": N, "entries": [{ "id", "body" }] }` (JSON, bodies base64) | If head ≠ N → `409 { "error": "head_moved", "head" }`. If any entry id already exists in the graph → `409 { "error": "duplicate_entry", "id" }`. In both cases nothing is appended. Else append all in order and return `200 { "head" }`. |
| `GET /v1/graphs/{graph}/entries?after=N&limit=K&wait=S` | `{ "entries": [{ "seq", "id", "body" }], "head", "snapshot_seq" }` with entries of seq > N, at most K. With `wait` and none available, hold the request up to S seconds until the head moves. |
| `PUT /v1/graphs/{graph}/snapshot?seq=N` (`application/octet-stream`) | Refuse with `400` if N is outside `0..=head`, since a snapshot can only describe a state the log has reached. Both refusals are checked before the body is read and again when it is stored. Store the body as the latest snapshot if N is greater than the stored one's seq, or none is stored. Otherwise `409 { "snapshot_seq" }`: another device already uploaded one at least as new. The client records that seq and treats it as success. |
| `GET /v1/graphs/{graph}/snapshot` | Raw snapshot body with its seq in a response header, or `404`. |
| `PUT /v1/graphs/{graph}/checkpoints/{seq}` `{ "device", "mac" }` | Store this device's checkpoint for that seq. |
| `GET /v1/graphs/{graph}/checkpoints?seq=N` | Every device's checkpoint for exactly seq N. |

- **No partial appends and no silent dedupe.** Skipping an existing entry inside a batch would break the hash chain for every client, because each entry's `prev_hash` covers the bytes of the one before it. A retried push is safe without dedupe: after a lost `200` the head has moved, the retry gets `head_moved`, and the following pull returns the client's own entries, which `apply_remote` marks as pushed. `duplicate_entry` is a client bug and is surfaced, not retried.
- **Limits, all configurable:** `wait` capped at 30 s (a cap of 0 turns long-polling off), and these at least 1: `limit` capped at 1,000, a pull page stops before it would pass 4 MiB of entry bodies (it always carries at least one entry, and clients pull until they reach `head`), entries request body 8 MiB, snapshot body 256 MiB, and an upload that sends nothing for 60 s is dropped. The entries limit is set on its route because the framework default is too small; snapshot bodies are streamed and counted as they arrive.
- **Storage** is one SQLite file, `entries(graph, seq, id, body)` with `UNIQUE(graph, id)`, `snapshot_files(graph, seq, file)` and `checkpoints(graph, seq, device, mac)`, plus a directory of snapshot files. Snapshot bodies live in files, not in SQLite, so they stream to and from disk in fixed-size chunks (server memory does not grow with snapshot size) and a replaced snapshot gives its space back. An upload is written under a fresh name and fsynced, then a transaction points the graph's row at it, then the replaced file is deleted; a file no row points to (an upload that failed or was refused, or a crash between those steps) is deleted when the upload ends or the server next opens the database. The schema version is `PRAGMA user_version`; opening migrates older layouts forward and refuses a database written by a newer server. Appends for one graph are serialised.
- **Runtime:** SQLite work runs off the async workers (`spawn_blocking` or one writer thread). Long-poll waits on a per-graph notifier, never by polling the database. On `SIGTERM` or `SIGINT` the server stops accepting connections, answers waiting long-polls at once, finishes requests in flight for up to a grace period (30 s) and closes the database. Logging never fails a request: if stderr goes away, log lines are dropped. `GET /healthz` answers `200 ok` without a token once the database answers a query. Failed and refused requests are logged to stderr; `409` is normal protocol flow and is not.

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
- **One rebase per cycle.** With pending entries, the whole remote tail is applied in a single `apply_remote`, so pending txns are unapplied and re-applied once and conflict outcomes do not depend on page size. This holds the write lock for the length of the tail; `pith-bench --check` gates it. With nothing pending there is no rebase, so pages are applied in short transactions.
- A cycle is safe to kill at any point and safe to run from two processes at once: every store step is one transaction guarded by `after_seq`, and a push either appends a whole batch or nothing.
- `snapshot_seq` is refreshed from every pull response, so a device does not upload a snapshot another device already uploaded.
- A checkpoint mismatch returns `SyncOutcome::Diverged`. The app tells the user. Repair is: export any text written since, re-bootstrap from snapshot. Nothing is repaired silently.
- `Transport` is a trait with two implementations: `HttpTransport` and `MemoryServer` (for tests; can be told to fail, delay, duplicate, lose the response of any call, or answer with any refusal in §6).
- A refusal never touches local data. Editing continues, entries stay pending, and the outcome is reported for the app to show.
- Apps trigger cycles: on launch, about 1–2 s after local writes go idle, when a long-poll reports the head moved, and on network return.

---

## 8. What later work can rely on

- **Android** links the same `pith-sync` through `pith-ffi`. It supplies Keystore storage and triggers: app foreground, connectivity change, and a WorkManager job. Background sync is best-effort; quick capture is a local write that syncs when the app next runs.
- **Planning data** (scheduled day, estimate, time spent) is `key:: value` text and syncs as ordinary block edits.
- **Calendar** is read and written on each device through the OS calendar store. Events are not stored in the graph; a block that is time-boxed holds a link to its event.
- **Focus timer:** the running timer is a new view-state op (synced, not undoable, last write wins), added when that feature is built. A finished session is written into the block as a property.
- **A hosted service for many users** needs no change to the client, the protocol or the core. Three choices keep that true: every route is keyed by graph id and graphs share nothing; auth is one function from token to allowed graphs (§6); and clients already understand every refusal a hosted server would send (§6). What it would add is server-side only, with one exception: accounts and per-device tokens, quotas, storage that scales past one SQLite file, and billing. The exception is log pruning. A device that has been offline past the prune point cannot catch up from the log; the `410` refusal is reserved for that now, but the client-side recovery (re-bootstrap from the snapshot while preserving unsynced text) is unbuilt and would be part of that work. Assumptions the protocol bakes in, to revisit then: tokens are long-lived and revocable per device, with no refresh flow in the client; a graph comes into existence on its first write, so a hosted server must decide who may claim a new graph id; and revoking a device does not rotate the graph key, so a revoked device keeps the ability to read anything it can still obtain. The server's storage is an internal detail and can be replaced without a protocol change, so it is not abstracted. It would still be a blind service: no web access without the key, no server-side search or sharing, and no way to recover data for a user who loses every device and their key.
- **A headless device** (`pith sync --watch` on a server, holding the key) is just another replica. It is the place for agents that run while every other device is asleep, or for a future bridge to a calendar API.
