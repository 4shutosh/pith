# Self-Hosting & Sync Guide

`pith` syncs devices through **`pith-server`**, a single-binary blind relay backed by its own SQLite file. All entries and snapshots are encrypted on your device (`XChaCha20-Poly1305`) before upload—the server only sees opaque blobs, sizes, timestamps, and IDs.

For protocol internals and conflict/rebase rules, see [SYNC.md](SYNC.md).

---

## 1. Run `pith-server`

Build and install from the repo:

```sh
cargo install --path crates/server
```

Start it with a bearer token and a database path. The token must be at least 32 characters with no whitespace and is read from `PITH_SERVER_TOKEN` or from a file given with `--token-file`, never from a command-line argument (other users of the machine can read those):

```sh
openssl rand -hex 32 > /etc/pith/token && chmod 600 /etc/pith/token
pith-server \
  --bind 127.0.0.1:8787 \
  --db /var/lib/pith/pith-server.db \
  --token-file /etc/pith/token
```

Every option also accepts an environment variable:

| Flag | Env var | Default |
| :--- | :--- | :--- |
| `--bind` | `PITH_SERVER_BIND` | `127.0.0.1:8080` |
| `--db` | `PITH_SERVER_DB` | `pith-server.db` |
| `--snapshot-dir` | `PITH_SERVER_SNAPSHOT_DIR` | the database path with extension `.snapshots` |
| `--token-file` | `PITH_SERVER_TOKEN_FILE` | — |
| *(env only)* | `PITH_SERVER_TOKEN` | — (set exactly one of the two) |
| `--max-wait-secs` | `PITH_SERVER_MAX_WAIT_SECS` | `30` |
| `--max-limit` | `PITH_SERVER_MAX_LIMIT` | `1000` |
| `--max-page-bytes` | `PITH_SERVER_MAX_PAGE_BYTES` | `4194304` (4 MiB) |
| `--entries-body-limit` | `PITH_SERVER_ENTRIES_BODY_LIMIT` | `8388608` (8 MiB) |
| `--snapshot-body-limit` | `PITH_SERVER_SNAPSHOT_BODY_LIMIT` | `268435456` (256 MiB) |
| `--body-idle-timeout-secs` | `PITH_SERVER_BODY_IDLE_TIMEOUT_SECS` | `60` |
| `--shutdown-grace-secs` | `PITH_SERVER_SHUTDOWN_GRACE_SECS` | `30` |

Snapshots are stored as files in the snapshot directory and streamed, so memory stays flat whatever their size; the database holds the log. `GET /healthz` answers `200 ok` without a token for uptime checks. The server logs failed and refused requests to stderr and shuts down cleanly on `SIGTERM`, so it runs as-is under systemd.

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

- **Public domain with nginx:** nginx's defaults break sync. It caps request bodies at 1 MB and stores each upload on disk before passing it on, which both refuses snapshots and lets a stranger make nginx store a large upload that `pith-server` would have refused from its headers. Stream requests through and raise the cap to the snapshot limit, then add TLS with `certbot --nginx -d sync.example.com`:

```nginx
server {
    listen 80;
    server_name sync.example.com;
    client_max_body_size 64m;

    location / {
        proxy_pass http://127.0.0.1:8787;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_request_buffering off;
        proxy_buffering off;
        proxy_read_timeout 60s;
        proxy_send_timeout 60s;
    }
}
```

`proxy_read_timeout` must stay above the 30 s long-poll.

### Running it as a service

Build a static Linux binary on your own machine (`cargo zigbuild --release -p pith-server --target x86_64-unknown-linux-musl`, needs `zig` and `cargo-zigbuild`), copy it to `/usr/local/bin/pith-server`, put the token in `/etc/pith/token` (`0600`, root) and install this unit as `/etc/systemd/system/pith-server.service`:

```ini
[Unit]
Description=pith sync server
After=network.target

[Service]
ExecStart=/usr/local/bin/pith-server
Environment=PITH_SERVER_BIND=127.0.0.1:8787
Environment=PITH_SERVER_DB=/var/lib/pith/pith-server.db
Environment=PITH_SERVER_SNAPSHOT_BODY_LIMIT=67108864
LoadCredential=token:/etc/pith/token
Environment=PITH_SERVER_TOKEN_FILE=%d/token
DynamicUser=yes
StateDirectory=pith
StateDirectoryMode=0700
UMask=0077
Restart=on-failure
RestartSec=2
TimeoutStopSec=45
MemoryMax=96M
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes

[Install]
WantedBy=multi-user.target
```

Then `systemctl enable --now pith-server`. The service runs as its own unprivileged user, keeps its data private in `/var/lib/pith`, and is capped at 96 MB (its own use stays under 10 MB; the cap also bounds the file cache it is charged for). Keep the snapshot limit and nginx's `client_max_body_size` equal. Logs are in `journalctl -u pith-server`.

---

## 2. Connect the macOS App

Open **Settings → Sync** in the app:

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
- **Back up `pith-server.db` together with its snapshot directory** (`pith-server.snapshots/` by default), or any synced device's local `pith.db`. Stop the server while copying both, so the database and the snapshot files match; a snapshot uploaded during a live copy can replace the file the copied database points to. Opening a database written by an older server migrates it in place (snapshots move out of the database into the snapshot directory), so back it up before upgrading.
- **Conflicts** are never dropped: concurrent edits to the same block create a sibling conflict-copy block, listed under **Settings → Sync conflicts** and `pith sync status`.
