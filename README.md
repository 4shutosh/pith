# pith

A local-first, **agent-native block outliner** built for speed.

`pith` pairs a Logseq-style outliner (nested blocks, daily journals, `[[page links]]`, `((block refs))`, `#tags`, backlinks, tasks) with a single **Rust + SQLite/FTS5 core**, native platform UIs over UniFFI, and a first-class **CLI** for AI agents.

## Why pith

- **Blocks all the way down.** Every block has a stable UUIDv7 ID, fractional ordering, and live backlinks.
- **Fast by design.** One SQLite + FTS5 trigram store, native UIs (SwiftUI + AppKit on macOS, Jetpack Compose on Android), and latency budgets checked by a benchmark.
- **Agent-native.** Agents read compact outlines and make version-checked, block-level edits through the CLI. Every edit is **attributed by actor and reversible with persistent undo**.
- **Local-first, zero lock-in.** Works offline with no daemon and no account. Logseq/Markdown import and export, and optional end-to-end encrypted self-hosted sync.

## Quick start

Requires [Rust](https://rustup.rs) (and Xcode Command Line Tools for the macOS app).

```sh
cargo install --path crates/cli

export PITH_DB=/tmp/pith-play.db
pith journal "Kickoff for [[Pith]] #planning"
pith show Pith
pith search kickoff
pith history
pith example          # more commands
```

Agents pass `--actor agent:<name> --origin agent --output json`; see [SKILL.md](SKILL.md).

Install the macOS app into `/Applications`:

```sh
./scripts/build-macos-app.sh --install
```

- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md): building the apps, tests, benchmarks
- [docs/HOSTING.md](docs/HOSTING.md): running `pith-server` and connecting devices
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): design; [docs/SYNC.md](docs/SYNC.md): sync protocol; [docs/DESIGN.md](docs/DESIGN.md): UI standards

## Architecture

```
            ┌────────────── pith-core (Rust) ──────────────┐
            │  SQLite · FTS5 · ops & inverses · undo log   │
            └──┬──────────────┬──────────────┬────────────┬┘
            pith-cli        macOS          Android    pith-sync
                       (SwiftUI/AppKit)   (Compose)       │
                         via UniFFI      via UniFFI   pith-server
                                                     (blind relay)
```

- **Single source of truth:** relational SQLite (`pages`, `blocks`, `refs`, `props`, `tasks`, FTS5) in WAL mode, no daemon.
- **One write path:** every mutation (UI, CLI, undo, sync) goes through `apply_ops(ops, TxMeta)`, which records exact inverses and updates derived indexes in the same transaction.
- **Core-owned editor logic:** splitting, merging, indenting, autocomplete and display tokenization live in `pith-core`; native apps stay thin.
- **Persistent, actor-scoped undo:** history lives in SQLite, survives restarts, and reverts human or agent sessions cleanly.
- **End-to-end encrypted sync:** client-side XChaCha20-Poly1305 entries over a blind, hash-chained, append-only HTTP log, with deterministic local rebase.

## Performance budgets

Gated, with sync and snapshot budgets, by `cargo run --release -p pith-bench -- --check` on a 100k-block graph:

| Interaction | Budget |
| :--- | :--- |
| Local capture saved | `< 16 ms` |
| Search | `< 30 ms` |
| Backlinks for a page | `< 10 ms` |

## License

[AGPL-3.0-only](LICENSE). You may use, modify, and share pith, provided any distributed or network-hosted version publishes its complete source under the same license.
