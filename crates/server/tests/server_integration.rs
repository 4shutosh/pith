use std::net::SocketAddr;
use std::sync::Arc;
use std::time::{Duration, Instant};

use anyhow::Result;
use base64::Engine;
use base64::engine::general_purpose::STANDARD as BASE64;
use pith_server::auth::{AuthDecision, AuthFn, single_token_auth};
use pith_server::db::ServerDb;
use pith_server::protocol::{
    GetCheckpointsResponse, GetEntriesResponse, PostEntriesConflict, PostEntriesRequest,
    PostEntriesResponse, PutCheckpointRequest, SNAPSHOT_SEQ_HEADER, SnapshotSeqResponse, WireEntry,
};
use pith_server::router::{AppState, ServerConfig, build_router};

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

async fn spawn_server(auth: AuthFn, config: ServerConfig) -> Result<(SocketAddr, ScratchDir)> {
    let snapshots = scratch_dir("server-snapshots");
    let db = ServerDb::open_in_memory(&snapshots.0)?;
    let router = build_router(AppState::new(db, auth, config)?);
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let addr = listener.local_addr()?;
    tokio::spawn(async move {
        let _ = axum::serve(listener, router).await;
    });
    Ok((addr, snapshots))
}

#[tokio::test]
async fn server_cas_dedupe_longpoll_limits_auth_snapshots_and_checkpoints() -> Result<()> {
    let config = ServerConfig {
        max_wait_secs: 1,
        max_limit: 2,
        max_page_bytes: 4 * 1024 * 1024,
        entries_body_limit: 8 * 1024 * 1024,
        snapshot_body_limit: 70 * 1024 * 1024,
        body_idle_timeout_secs: 60,
    };
    let (addr, _snapshots) =
        spawn_server(single_token_auth("secret-tok".to_string()), config).await?;
    let base = format!("http://{addr}/v1/graphs/g1");

    tokio::task::spawn_blocking(move || -> Result<()> {
        let no_auth = ureq::get(&format!("{base}/entries")).call();
        assert!(matches!(no_auth, Err(ureq::Error::Status(401, _))));

        let bad_auth = ureq::get(&format!("{base}/entries"))
            .set("Authorization", "Bearer wrong")
            .call();
        assert!(matches!(bad_auth, Err(ureq::Error::Status(401, _))));

        let post1 = ureq::post(&format!("{base}/entries"))
            .set("Authorization", "Bearer secret-tok")
            .send_json(serde_json::to_value(PostEntriesRequest {
                after: 0,
                entries: vec![
                    WireEntry {
                        id: "e1".to_string(),
                        body: BASE64.encode(b"body1"),
                    },
                    WireEntry {
                        id: "e2".to_string(),
                        body: BASE64.encode(b"body2"),
                    },
                    WireEntry {
                        id: "e3".to_string(),
                        body: BASE64.encode(b"body3"),
                    },
                ],
            })?)?;
        let r1: PostEntriesResponse = post1.into_json()?;
        assert_eq!(r1.head, 3);

        let stale = ureq::post(&format!("{base}/entries"))
            .set("Authorization", "Bearer secret-tok")
            .send_json(serde_json::to_value(PostEntriesRequest {
                after: 1,
                entries: vec![WireEntry {
                    id: "e4".to_string(),
                    body: BASE64.encode(b"body4"),
                }],
            })?);
        match stale {
            Err(ureq::Error::Status(409, resp)) => {
                let conflict: PostEntriesConflict = resp.into_json()?;
                assert_eq!(conflict, PostEntriesConflict::HeadMoved { head: 3 });
            }
            other => panic!("expected 409 head_moved, got {other:?}"),
        }

        let dup = ureq::post(&format!("{base}/entries"))
            .set("Authorization", "Bearer secret-tok")
            .send_json(serde_json::to_value(PostEntriesRequest {
                after: 3,
                entries: vec![
                    WireEntry {
                        id: "e4-new".to_string(),
                        body: BASE64.encode(b"body4"),
                    },
                    WireEntry {
                        id: "e2".to_string(),
                        body: BASE64.encode(b"dup"),
                    },
                ],
            })?);
        match dup {
            Err(ureq::Error::Status(409, resp)) => {
                let conflict: PostEntriesConflict = resp.into_json()?;
                assert_eq!(
                    conflict,
                    PostEntriesConflict::DuplicateEntry {
                        id: "e2".to_string()
                    }
                );
            }
            other => panic!("expected 409 duplicate_entry, got {other:?}"),
        }

        let pulled: GetEntriesResponse = ureq::get(&format!("{base}/entries?after=0&limit=9999"))
            .set("Authorization", "Bearer secret-tok")
            .call()?
            .into_json()?;
        assert_eq!(pulled.head, 3);
        assert_eq!(pulled.entries.len(), 2);

        let start = Instant::now();
        let timed_out: GetEntriesResponse = ureq::get(&format!("{base}/entries?after=3&wait=99"))
            .set("Authorization", "Bearer secret-tok")
            .call()?
            .into_json()?;
        assert!(timed_out.entries.is_empty());
        assert!(start.elapsed() >= Duration::from_millis(800));
        assert!(start.elapsed() < Duration::from_secs(3));

        let base_for_pusher = base.clone();
        let pusher = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(150));
            let _ = ureq::post(&format!("{base_for_pusher}/entries"))
                .set("Authorization", "Bearer secret-tok")
                .send_json(
                    serde_json::to_value(PostEntriesRequest {
                        after: 3,
                        entries: vec![WireEntry {
                            id: "e4-live".to_string(),
                            body: BASE64.encode(b"live"),
                        }],
                    })
                    .expect("json"),
                );
        });
        let woke: GetEntriesResponse = ureq::get(&format!("{base}/entries?after=3&wait=1"))
            .set("Authorization", "Bearer secret-tok")
            .call()?
            .into_json()?;
        pusher.join().expect("join");
        assert_eq!(woke.entries.len(), 1);
        assert_eq!(woke.entries[0].seq, 4);
        assert_eq!(woke.entries[0].id, "e4-live");

        let big_snap = vec![0xABu8; 64 * 1024 * 1024];
        let put_snap: SnapshotSeqResponse = ureq::put(&format!("{base}/snapshot?seq=4"))
            .set("Authorization", "Bearer secret-tok")
            .set("Content-Type", "application/octet-stream")
            .send_bytes(&big_snap)?
            .into_json()?;
        assert_eq!(put_snap.snapshot_seq, 4);

        let snap_resp = ureq::get(&format!("{base}/snapshot"))
            .set("Authorization", "Bearer secret-tok")
            .call()?;
        assert_eq!(snap_resp.header(SNAPSHOT_SEQ_HEADER), Some("4"));
        let mut got_bytes = Vec::new();
        std::io::Read::read_to_end(&mut snap_resp.into_reader(), &mut got_bytes)?;
        assert_eq!(got_bytes.len(), big_snap.len());

        let stale_snap = ureq::put(&format!("{base}/snapshot?seq=4"))
            .set("Authorization", "Bearer secret-tok")
            .set("Content-Type", "application/octet-stream")
            .send_bytes(b"older");
        match stale_snap {
            Err(ureq::Error::Status(409, resp)) => {
                let s: SnapshotSeqResponse = resp.into_json()?;
                assert_eq!(s.snapshot_seq, 4);
            }
            other => panic!("expected 409 snapshot conflict, got {other:?}"),
        }

        ureq::put(&format!("{base}/checkpoints/4"))
            .set("Authorization", "Bearer secret-tok")
            .send_json(serde_json::to_value(PutCheckpointRequest {
                device: "dev-a".to_string(),
                mac: "aa".repeat(32),
            })?)?;
        ureq::put(&format!("{base}/checkpoints/5"))
            .set("Authorization", "Bearer secret-tok")
            .send_json(serde_json::to_value(PutCheckpointRequest {
                device: "dev-b".to_string(),
                mac: "bb".repeat(32),
            })?)?;

        let cps: GetCheckpointsResponse = ureq::get(&format!("{base}/checkpoints?seq=4"))
            .set("Authorization", "Bearer secret-tok")
            .call()?
            .into_json()?;
        assert_eq!(cps.checkpoints.len(), 1);
        assert_eq!(cps.checkpoints[0].seq, 4);
        assert_eq!(cps.checkpoints[0].device, "dev-a");

        Ok(())
    })
    .await??;

    let (small_limit_addr, _small_limit_snapshots) = spawn_server(
        single_token_auth("secret-tok".to_string()),
        ServerConfig {
            snapshot_body_limit: 4096,
            ..ServerConfig::default()
        },
    )
    .await?;
    tokio::task::spawn_blocking(move || -> Result<()> {
        let too_big = vec![0xCDu8; 8192];
        let over_limit = ureq::put(&format!(
            "http://{small_limit_addr}/v1/graphs/g1/snapshot?seq=1"
        ))
        .set("Authorization", "Bearer secret-tok")
        .set("Content-Type", "application/octet-stream")
        .send_bytes(&too_big);
        assert!(matches!(over_limit, Err(ureq::Error::Status(413, _))));
        Ok(())
    })
    .await??;

    Ok(())
}

#[tokio::test]
async fn custom_auth_function_denies_forbidden_graph_on_every_route() -> Result<()> {
    let auth: AuthFn = Arc::new(|token, graph| {
        if token != "valid" {
            return AuthDecision::Unauthorized;
        }
        if graph == "allowed" {
            AuthDecision::Allow
        } else {
            AuthDecision::Forbidden
        }
    });
    let (addr, _snapshots) = spawn_server(auth, ServerConfig::default()).await?;

    tokio::task::spawn_blocking(move || -> Result<()> {
        let denied = format!("http://{addr}/v1/graphs/denied");
        let allowed = format!("http://{addr}/v1/graphs/allowed");

        let ok: GetEntriesResponse = ureq::get(&format!("{allowed}/entries"))
            .set("Authorization", "Bearer valid")
            .call()?
            .into_json()?;
        assert_eq!(ok.head, 0);

        assert!(matches!(
            ureq::get(&format!("{denied}/entries"))
                .set("Authorization", "Bearer valid")
                .call(),
            Err(ureq::Error::Status(403, _))
        ));
        assert!(matches!(
            ureq::post(&format!("{denied}/entries"))
                .set("Authorization", "Bearer valid")
                .send_json(serde_json::json!({"after": 0, "entries": []})),
            Err(ureq::Error::Status(403, _))
        ));
        assert!(matches!(
            ureq::put(&format!("{denied}/snapshot?seq=0"))
                .set("Authorization", "Bearer valid")
                .send_bytes(b"x"),
            Err(ureq::Error::Status(403, _))
        ));
        assert!(matches!(
            ureq::get(&format!("{denied}/snapshot"))
                .set("Authorization", "Bearer valid")
                .call(),
            Err(ureq::Error::Status(403, _))
        ));
        assert!(matches!(
            ureq::put(&format!("{denied}/checkpoints/1"))
                .set("Authorization", "Bearer valid")
                .send_json(serde_json::json!({"device": "d", "mac": "m"})),
            Err(ureq::Error::Status(403, _))
        ));
        assert!(matches!(
            ureq::get(&format!("{denied}/checkpoints?seq=1"))
                .set("Authorization", "Bearer valid")
                .call(),
            Err(ureq::Error::Status(403, _))
        ));
        Ok(())
    })
    .await??;

    Ok(())
}

#[tokio::test]
async fn file_backed_db_persists_across_reopen_and_isolates_graphs() -> Result<()> {
    let dir = std::env::temp_dir().join(format!(
        "pith-server-persist-{}",
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)?
            .as_nanos()
    ));
    std::fs::create_dir_all(&dir)?;
    let db_path = dir.join("server.db");

    let outcome: Result<()> = async {
        {
            let db = ServerDb::open(&db_path, dir.join("snapshots"))?;
            let router = build_router(AppState::new(
                db,
                single_token_auth("tok".to_string()),
                ServerConfig::default(),
            )?);
            let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
            let addr = listener.local_addr()?;
            let handle = tokio::spawn(async move {
                let _ = axum::serve(listener, router).await;
            });

            tokio::task::spawn_blocking(move || -> Result<()> {
                let g1 = format!("http://{addr}/v1/graphs/graph-one");
                let g2 = format!("http://{addr}/v1/graphs/graph-two");

                let r1: PostEntriesResponse = ureq::post(&format!("{g1}/entries"))
                    .set("Authorization", "Bearer tok")
                    .send_json(serde_json::to_value(PostEntriesRequest {
                        after: 0,
                        entries: vec![WireEntry {
                            id: "g1-e1".to_string(),
                            body: BASE64.encode(b"payload-g1"),
                        }],
                    })?)?
                    .into_json()?;
                assert_eq!(r1.head, 1);

                let r2: PostEntriesResponse = ureq::post(&format!("{g2}/entries"))
                    .set("Authorization", "Bearer tok")
                    .send_json(serde_json::to_value(PostEntriesRequest {
                        after: 0,
                        entries: vec![WireEntry {
                            id: "g2-e1".to_string(),
                            body: BASE64.encode(b"payload-g2"),
                        }],
                    })?)?
                    .into_json()?;
                assert_eq!(r2.head, 1);

                ureq::put(&format!("{g1}/snapshot?seq=1"))
                    .set("Authorization", "Bearer tok")
                    .set("Content-Type", "application/octet-stream")
                    .send_bytes(b"snap-g1")?;
                ureq::put(&format!("{g2}/snapshot?seq=1"))
                    .set("Authorization", "Bearer tok")
                    .set("Content-Type", "application/octet-stream")
                    .send_bytes(b"snap-g2")?;

                ureq::put(&format!("{g1}/checkpoints/1"))
                    .set("Authorization", "Bearer tok")
                    .send_json(serde_json::to_value(PutCheckpointRequest {
                        device: "dev-1".to_string(),
                        mac: "11".repeat(32),
                    })?)?;
                ureq::put(&format!("{g2}/checkpoints/1"))
                    .set("Authorization", "Bearer tok")
                    .send_json(serde_json::to_value(PutCheckpointRequest {
                        device: "dev-2".to_string(),
                        mac: "22".repeat(32),
                    })?)?;
                Ok(())
            })
            .await??;

            handle.abort();
        }

        let db_reopened = ServerDb::open(&db_path, dir.join("snapshots"))?;
        let router = build_router(AppState::new(
            db_reopened,
            single_token_auth("tok".to_string()),
            ServerConfig::default(),
        )?);
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
        let addr = listener.local_addr()?;
        let handle = tokio::spawn(async move {
            let _ = axum::serve(listener, router).await;
        });

        tokio::task::spawn_blocking(move || -> Result<()> {
            let g1 = format!("http://{addr}/v1/graphs/graph-one");
            let g2 = format!("http://{addr}/v1/graphs/graph-two");

            let pulled1: GetEntriesResponse = ureq::get(&format!("{g1}/entries?after=0"))
                .set("Authorization", "Bearer tok")
                .call()?
                .into_json()?;
            assert_eq!(pulled1.head, 1);
            assert_eq!(pulled1.entries.len(), 1);
            assert_eq!(pulled1.entries[0].id, "g1-e1");

            let pulled2: GetEntriesResponse = ureq::get(&format!("{g2}/entries?after=0"))
                .set("Authorization", "Bearer tok")
                .call()?
                .into_json()?;
            assert_eq!(pulled2.head, 1);
            assert_eq!(pulled2.entries.len(), 1);
            assert_eq!(pulled2.entries[0].id, "g2-e1");

            let mut snap1 = Vec::new();
            std::io::Read::read_to_end(
                &mut ureq::get(&format!("{g1}/snapshot"))
                    .set("Authorization", "Bearer tok")
                    .call()?
                    .into_reader(),
                &mut snap1,
            )?;
            assert_eq!(snap1, b"snap-g1");

            let mut snap2 = Vec::new();
            std::io::Read::read_to_end(
                &mut ureq::get(&format!("{g2}/snapshot"))
                    .set("Authorization", "Bearer tok")
                    .call()?
                    .into_reader(),
                &mut snap2,
            )?;
            assert_eq!(snap2, b"snap-g2");

            let cp1: GetCheckpointsResponse = ureq::get(&format!("{g1}/checkpoints?seq=1"))
                .set("Authorization", "Bearer tok")
                .call()?
                .into_json()?;
            assert_eq!(cp1.checkpoints.len(), 1);
            assert_eq!(cp1.checkpoints[0].device, "dev-1");

            let cp2: GetCheckpointsResponse = ureq::get(&format!("{g2}/checkpoints?seq=1"))
                .set("Authorization", "Bearer tok")
                .call()?
                .into_json()?;
            assert_eq!(cp2.checkpoints.len(), 1);
            assert_eq!(cp2.checkpoints[0].device, "dev-2");
            Ok(())
        })
        .await??;

        handle.abort();
        Ok(())
    }
    .await;

    let _ = std::fs::remove_dir_all(&dir);
    outcome
}
