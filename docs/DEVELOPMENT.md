# Development

## Setup

Install Rust from [rustup.rs](https://rustup.rs), then:

```sh
cargo install --path crates/cli    # installs `pith`
```

Re-run after pulling changes.

## Try it

Use a scratch database so your real notes (`~/.pith/pith.db`) stay untouched:

```sh
export PITH_DB=/tmp/pith-play.db

pith journal "Kickoff for [[Pith]] #planning"
pith show Pith
pith search kickoff
pith history
pith example          # more commands
```

Act as an agent with `--actor agent:claude --origin agent`. Add `--output json` for machine-readable output.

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

Use `pith --db /tmp/pith-a.db sync --watch` to keep a replica continuously synced via long-poll.

## macOS app

```sh
./scripts/build-swift.sh                         # Rust core → Swift bindings + XCFramework
cd apps/macos && PITH_DB=/tmp/pith-play.db swift run PithMacApp
```

Re-run the script after any Rust change.

To build and install a standalone `Pith.app` bundle (with icon and embedded resources):

```sh
./scripts/build-macos-app.sh --install           # builds dist/Pith.app and installs to /Applications/Pith.app
./scripts/build-macos-app.sh --dmg               # also creates dist/Pith-<version>.dmg
```

The bundle registers Pith as a viewer for Markdown files. To make it the default app for `.md` files, run **Make Pith the Default Markdown Viewer** from ⌘K (or Settings → Import & Export) in the installed app; it has no effect under `swift run`, which is not a bundle. Files opened this way are shown read-only and never enter the tree.

Pass `--skip-rust` to reuse the existing XCFramework, or `--regenerate-icon` to rebuild `apps/macos/Resources/AppIcon.icns` from `scripts/generate-icon.swift`.

## Check your work

```sh
cargo fmt --all
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
cargo run --release -p pith-bench -- --check    # speed budgets
(cd apps/macos && PITH_PERF=1 swift test -c release --filter PerformanceTests)    # app latencies on a 50k-block graph
cd apps/macos && PITH_DB=/tmp/pith-play.db PITH_SNAPSHOT=/tmp/pith-shots swift run PithMacApp    # renders key screens in both themes to PNGs, then quits
(cd apps/macos && swift test)                   # after ./scripts/build-swift.sh
```

All five must pass before committing.
