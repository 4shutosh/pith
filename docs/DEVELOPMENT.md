# Development

Install Rust from [rustup.rs](https://rustup.rs), then `cargo install --path crates/cli` (re-run after pulling). Use a scratch database (`PITH_DB=/tmp/pith-play.db`) so your real notes in `~/.pith/pith.db` stay untouched. [README.md](../README.md) has a CLI walkthrough; `python3 scripts/seed-demo.py [db]` fills a database with demo content (needs `cargo build --release -p pith-cli` first).

## Try sync locally

Start the blind sync server in one terminal:

```sh
cargo run -p pith-server -- --bind 127.0.0.1:8787 --db /tmp/pith-server.db --token dev-token
```

Initialize sync on database A and join from an empty database B:

```sh
export PITH_SYNC_SERVER=http://127.0.0.1:8787
export PITH_SYNC_TOKEN=dev-token

pith --db /tmp/pith-a.db journal "Kickoff on A"
pith --db /tmp/pith-a.db sync init --key-file /tmp/pith.key --output json
# copy graph_id from the output above:
pith --db /tmp/pith-b.db sync join --graph <GRAPH_ID> --key-file /tmp/pith.key

pith --db /tmp/pith-a.db journal "Offline edit on A"
pith --db /tmp/pith-b.db journal "Offline edit on B"

pith --db /tmp/pith-a.db sync
pith --db /tmp/pith-b.db sync
pith --db /tmp/pith-a.db sync

pith --db /tmp/pith-a.db sync status
pith --db /tmp/pith-b.db sync status
```

`sync --watch` keeps a replica continuously synced via long-poll.

## macOS app

```sh
./scripts/build-swift.sh                         # Rust core → Swift bindings + XCFramework; re-run after any Rust change
cd apps/macos && PITH_DB=/tmp/pith-play.db swift run PithMacApp
```

To build a standalone `Pith.app` (icon and embedded resources):

```sh
./scripts/build-macos-app.sh --install           # builds dist/Pith.app and installs it to /Applications
./scripts/build-macos-app.sh --dmg               # also creates dist/Pith-<version>.dmg
```

`--skip-rust` reuses the existing XCFramework; `--regenerate-icon` rebuilds `apps/macos/Resources/AppIcon.icns` from `scripts/generate-icon.swift`.

The bundle registers Pith as a Markdown viewer. **Make Pith the Default Markdown Viewer** (⌘K, or Settings → Import & Export) makes it the default for `.md` files; it has no effect under `swift run`, which is not a bundle.

## Android app

Needs the Android SDK and NDK (found via `ANDROID_HOME`/`ANDROID_SDK_ROOT`, or `ANDROID_NDK_HOME`) and the Rust targets:

```sh
rustup target add aarch64-linux-android x86_64-linux-android
./scripts/build-android-ffi.sh                   # libpith_ffi.so + Kotlin bindings; re-run after any Rust change
cd apps/android && ./gradlew installDebug
```

## Check your work

```sh
cargo fmt --all
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
cargo run --release -p pith-bench -- --check    # speed budgets
(cd apps/macos && swift test)                   # after ./scripts/build-swift.sh
(cd apps/macos && PITH_PERF=1 swift test -c release --filter PerformanceTests)    # app latencies on a 50k-block graph
cd apps/macos && PITH_DB=/tmp/pith-play.db PITH_SNAPSHOT=/tmp/pith-shots swift run PithMacApp    # renders key screens in both themes to PNGs, then quits
```

All of these must pass before committing; check the snapshots by eye for UI changes ([DESIGN.md](DESIGN.md#checking-a-change)).

`./scripts/clean.sh` trims old build caches (`--all` for a full clean, `--dry-run` to preview).
