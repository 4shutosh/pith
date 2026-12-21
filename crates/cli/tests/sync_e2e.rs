use std::net::SocketAddr;
use std::path::Path;
use std::process::Command;

use anyhow::Result;
use pith_core::Id;
use pith_server::auth::single_token_auth;
use pith_server::db::ServerDb;
use pith_server::router::{AppState, ServerConfig, build_router};
use rusqlite::Connection;
use serde_json::Value;

fn pith_bin() -> &'static str {
    env!("CARGO_BIN_EXE_pith")
}

struct ScratchDir(std::path::PathBuf);

impl Drop for ScratchDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn scratch_dir(label: &str) -> ScratchDir {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("clock after epoch")
        .as_nanos();
    ScratchDir(std::env::temp_dir().join(format!("pith-{label}-{}-{nanos}", std::process::id())))
}

fn spawn_test_server(token: &str) -> Result<(SocketAddr, ScratchDir)> {
    let token = token.to_string();
    let snapshots = scratch_dir("e2e-snapshots");
    let snapshot_path = snapshots.0.clone();
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("tokio rt");
        rt.block_on(async move {
            let db = ServerDb::open_in_memory(snapshot_path).expect("server db");
            let router = build_router(
                AppState::new(db, single_token_auth(token), ServerConfig::default())
                    .expect("valid server config"),
            );
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind");
            let addr = listener.local_addr().expect("addr");
            let _ = tx.send(addr);
            let _ = axum::serve(listener, router).await;
        });
    });
    Ok((rx.recv()?, snapshots))
}

fn run_pith(db: &Path, args: &[&str]) -> Result<std::process::Output> {
    let out = Command::new(pith_bin())
        .arg("--db")
        .arg(db)
        .args(args)
        .output()?;
    Ok(out)
}

#[test]
fn cli_sync_end_to_end_init_join_offline_edits_converge_and_detects_divergence() -> Result<()> {
    let token = "e2e-secret";
    let (addr, _server_snapshots) = spawn_test_server(token)?;
    let server_url = format!("http://{addr}");

    let dir = std::env::temp_dir().join(format!("pith-cli-sync-{}", Id::new()));
    std::fs::create_dir_all(&dir)?;
    let db_a = dir.join("a.db");
    let db_b = dir.join("b.db");
    let key_file = dir.join("sync.key");

    let outcome = (|| -> Result<()> {
        let seed = run_pith(&db_a, &["journal", "Initial note", "--date", "2026-12-01"])?;
        assert!(
            seed.status.success(),
            "{}",
            String::from_utf8_lossy(&seed.stderr)
        );

        let init = run_pith(
            &db_a,
            &[
                "--output",
                "json",
                "sync",
                "init",
                "--server",
                &server_url,
                "--token",
                token,
                "--key-file",
                key_file.to_str().expect("utf8 path"),
            ],
        )?;
        assert!(
            init.status.success(),
            "{}",
            String::from_utf8_lossy(&init.stderr)
        );
        let init_json: Value = serde_json::from_slice(&init.stdout)?;
        let graph_id = init_json["graph_id"].as_str().expect("graph_id");
        let key_str = init_json["key"].as_str().expect("key");
        assert!(!key_str.is_empty());

        let join = run_pith(
            &db_b,
            &[
                "--output",
                "json",
                "sync",
                "join",
                "--server",
                &server_url,
                "--token",
                token,
                "--graph",
                graph_id,
                "--key-file",
                key_file.to_str().expect("utf8 path"),
            ],
        )?;
        assert!(
            join.status.success(),
            "{}",
            String::from_utf8_lossy(&join.stderr)
        );

        let edit_a = run_pith(&db_a, &["journal", "From Mac", "--date", "2026-12-01"])?;
        assert!(edit_a.status.success());
        let edit_b = run_pith(&db_b, &["journal", "From Android", "--date", "2026-12-01"])?;
        assert!(edit_b.status.success());

        for db in [&db_a, &db_b, &db_a] {
            let sync_out = run_pith(
                db,
                &[
                    "--output",
                    "json",
                    "sync",
                    "--server",
                    &server_url,
                    "--token",
                    token,
                    "--key",
                    key_str,
                ],
            )?;
            assert!(
                sync_out.status.success(),
                "{}",
                String::from_utf8_lossy(&sync_out.stderr)
            );
            let parsed: Value = serde_json::from_slice(&sync_out.stdout)?;
            assert_eq!(parsed["outcome"], "synced");
        }

        let show_a = run_pith(&db_a, &["show", "2026-12-01"])?;
        let show_b = run_pith(&db_b, &["show", "2026-12-01"])?;
        assert!(show_a.status.success());
        assert!(show_b.status.success());
        let text_a = String::from_utf8(show_a.stdout)?;
        let text_b = String::from_utf8(show_b.stdout)?;
        assert!(text_a.contains("Initial note"));
        assert!(text_a.contains("From Mac"));
        assert!(text_a.contains("From Android"));
        assert_eq!(text_a, text_b);

        let status_b = run_pith(&db_b, &["--output", "json", "sync", "status"])?;
        assert!(status_b.status.success());
        let st_json: Value = serde_json::from_slice(&status_b.stdout)?;
        assert_eq!(st_json["enabled"], true);
        assert_eq!(st_json["pending_count"], 0);
        assert_eq!(st_json["pulled_seq"], 2);

        let raw_b = Connection::open(&db_b)?;
        raw_b.execute(
            "UPDATE blocks SET content = 'tampered locally' WHERE content = 'Initial note'",
            [],
        )?;
        drop(raw_b);

        let edit_a2 = run_pith(&db_a, &["journal", "Trigger check", "--date", "2026-12-01"])?;
        assert!(edit_a2.status.success());
        let sync_a2 = run_pith(
            &db_a,
            &[
                "--output",
                "json",
                "sync",
                "--server",
                &server_url,
                "--token",
                token,
                "--key",
                key_str,
            ],
        )?;
        assert!(sync_a2.status.success());

        let sync_b_div = run_pith(
            &db_b,
            &[
                "--output",
                "json",
                "sync",
                "--server",
                &server_url,
                "--token",
                token,
                "--key",
                key_str,
            ],
        )?;
        assert!(!sync_b_div.status.success());
        let div_json: Value = serde_json::from_slice(&sync_b_div.stdout)?;
        assert_eq!(div_json["outcome"], "diverged");

        Ok(())
    })();

    let _ = std::fs::remove_dir_all(&dir);
    outcome
}

#[test]
fn http_transport_error_mapping_cas_retry_and_snapshot_roundtrip() -> Result<()> {
    use pith_sync::error::TransportError;
    use pith_sync::http::HttpTransport;
    use pith_sync::transport::{PushEntry, PushResponse, SnapshotUploadResponse, Transport};

    let server_snapshots = scratch_dir("e2e-snapshots");
    let snapshot_path = server_snapshots.0.clone();
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("tokio rt");
        rt.block_on(async move {
            let db = ServerDb::open_in_memory(snapshot_path).expect("server db");
            let router = build_router(
                AppState::new(
                    db,
                    single_token_auth("good-tok".to_string()),
                    ServerConfig {
                        snapshot_body_limit: 2048,
                        ..ServerConfig::default()
                    },
                )
                .expect("valid server config"),
            );
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
                .await
                .expect("bind");
            let addr = listener.local_addr().expect("addr");
            let _ = tx.send(addr);
            let _ = axum::serve(listener, router).await;
        });
    });
    let addr = rx.recv()?;
    let url = format!("http://{addr}");
    let graph_id = Id::new();

    let bad_client = HttpTransport::new(&url, "wrong-tok");
    assert!(matches!(
        bad_client.get_entries(graph_id, 0, 10, 0),
        Err(TransportError::Unauthorized)
    ));

    let client = HttpTransport::new(&url, "good-tok");
    let e1 = Id::new();
    let e2 = Id::new();
    assert_eq!(
        client.post_entries(
            graph_id,
            0,
            &[PushEntry {
                id: e1,
                body: b"cipher-1".to_vec(),
            }],
        )?,
        PushResponse::Appended { head: 1 }
    );
    assert_eq!(
        client.post_entries(
            graph_id,
            0,
            &[PushEntry {
                id: e2,
                body: b"cipher-2".to_vec(),
            }],
        )?,
        PushResponse::HeadMoved { head: 1 }
    );
    assert_eq!(
        client.post_entries(
            graph_id,
            1,
            &[PushEntry {
                id: e1,
                body: b"dup".to_vec(),
            }],
        )?,
        PushResponse::DuplicateEntry { id: e1 }
    );

    let pulled = client.get_entries(graph_id, 0, 10, 0)?;
    assert_eq!(pulled.head, 1);
    assert_eq!(pulled.entries.len(), 1);
    assert_eq!(pulled.entries[0].id, e1);
    assert_eq!(pulled.entries[0].body, b"cipher-1");

    assert!(client.get_snapshot(graph_id)?.is_none());
    assert_eq!(
        client.put_snapshot(graph_id, 1, b"snap-bytes")?,
        SnapshotUploadResponse::Stored { snapshot_seq: 1 }
    );
    let snap = client
        .get_snapshot(graph_id)?
        .expect("snapshot should exist");
    assert_eq!(snap.seq, 1);
    assert_eq!(snap.body, b"snap-bytes");

    assert_eq!(
        client.put_snapshot(graph_id, 1, b"stale-snap")?,
        SnapshotUploadResponse::AlreadyNewer { snapshot_seq: 1 }
    );

    let oversized = vec![0xEEu8; 4096];
    assert!(matches!(
        client.put_snapshot(graph_id, 2, &oversized),
        Err(TransportError::TooLarge)
    ));

    Ok(())
}
