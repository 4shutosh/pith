# Self-Hosting & Sync Guide

`pith` syncs devices through **`pith-server`**, a single-binary blind relay backed by its own SQLite file. All entries and snapshots are encrypted on your device (`XChaCha20-Poly1305`) before upload—the server only sees opaque blobs, sizes, timestamps, and IDs.

For protocol internals and conflict/rebase rules, see [docs/SYNC.md](SYNC.md).

---

## 1. Run `pith-server`

Build and install from the repo:

```sh
cargo install --path crates/server
```

Start it with a bearer token and a database path:

```sh
pith-server \
  --bind 127.0.0.1:8787 \
  --db /var/lib/pith/pith-server.db \
  --token "replace-with-a-long-random-token"
```

Every option also accepts an environment variable:

| Flag | Env var | Default |
| :--- | :--- | :--- |
| `--bind` | `PITH_SERVER_BIND` | `127.0.0.1:8080` |
| `--db` | `PITH_SERVER_DB` | `pith-server.db` |
| `--token` | `PITH_SERVER_TOKEN` | *(required)* |
| `--max-wait-secs` | — | `30` |
| `--max-limit` | — | `1000` |
| `--entries-body-limit` | — | `8388608` (8 MiB) |
| `--snapshot-body-limit` | — | `268435456` (256 MiB) |

### Exposing it over the network

`pith-server` speaks plain HTTP. Put it behind **Tailscale** or a **TLS reverse proxy**:

- **Tailscale (easiest for personal use):** bind to your Tailscale IP (e.g. `--bind 100.x.y.z:8787`) and use `http://100.x.y.z:8787` or `http://my-box.tailnet.ts.net:8787` as the Server URL.
- **Public domain with Caddy (automatic HTTPS):**

```caddyfile
sync.example.com {
    reverse_proxy 127.0.0.1:8787
}
```

Then use `https://sync.example.com` as the Server URL.

---

## 2. Connect the macOS App

Open **Settings → Sync** in `PithMacApp`:

1. **First device (`Set up`):**
   - Enter **Server URL** (e.g. `https://sync.example.com` or `http://100.x.y.z:8787`) and **Access token**.
   - Copy and save the generated **Recovery key** somewhere safe.
   - Click **Enable sync** (uploads an initial encrypted snapshot).
2. **Additional devices (`Join`):**
   - Start with an empty local database.
   - Enter the same **Server URL**, **Access token**, **Graph ID**, and **Recovery key** (or click **Show QR** on the first device to copy them).
   - Click **Join graph**.

Credentials (`serverUrl`, `token`, `key`, `graphId`) are stored in the macOS Keychain under service `app.pith.sync`.

---

## 3. Connect the CLI (or a headless device)

Set your server and token once:

```sh
export PITH_SYNC_SERVER=https://sync.example.com
export PITH_SYNC_TOKEN=replace-with-a-long-random-token
```

**First device (init):**

```sh
pith sync init --key-file ~/.pith/sync.key --output json
```

Save the printed `graph_id` and keep `~/.pith/sync.key` (`0600`) safe.

**Second device (join into an empty DB):**

```sh
pith sync join --graph <GRAPH_ID> --key-file ~/.pith/sync.key
```

**Sync on demand or continuously:**

```sh
pith sync            # one pull/rebase/push cycle
pith sync --watch    # stay synced via long-poll
pith sync status     # pulled seq, pending count, conflicts
```

`PITH_SYNC_KEY` or `PITH_SYNC_KEY_FILE` can be used in place of `--key` / `--key-file`.

---

## 4. Backups & Recovery

- **Keep your recovery key.** The server cannot decrypt your graph; losing all devices and the recovery key means the data on the server is unrecoverable.
- **Back up `pith-server.db`** (standard SQLite file) or any synced device's local `pith.db`.
- **Conflicts** are never dropped: concurrent edits to the same block create a sibling conflict-copy block, listed under **Settings → Sync conflicts** and `pith sync status`.
