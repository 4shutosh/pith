use std::io::{BufRead, BufReader, Read, Write};
use std::net::{SocketAddr, TcpStream};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use anyhow::{Result, bail};
use base64::Engine;
use base64::engine::general_purpose::STANDARD as BASE64;
use pith_server::auth::single_token_auth;
use pith_server::db::ServerDb;
use pith_server::protocol::{
    GetEntriesResponse, PostEntriesRequest, PostEntriesResponse, SnapshotSeqResponse, WireEntry,
};
use pith_server::router::{AppState, ServerConfig, build_router};

const TOKEN: &str = "tok";

struct ScratchDir(PathBuf);

impl Drop for ScratchDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

impl std::ops::Deref for ScratchDir {
    type Target = Path;
    fn deref(&self) -> &Path {
        &self.0
    }
}

impl AsRef<Path> for ScratchDir {
    fn as_ref(&self) -> &Path {
        &self.0
    }
}

fn scratch_dir(label: &str) -> Result<ScratchDir> {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)?
        .as_nanos();
    let dir = std::env::temp_dir().join(format!(
        "pith-server-hardening-{label}-{}-{nanos}",
        std::process::id()
    ));
    std::fs::create_dir_all(&dir)?;
    Ok(ScratchDir(dir))
}

async fn spawn_server(snapshot_dir: &Path, config: ServerConfig) -> Result<SocketAddr> {
    let db = ServerDb::open_in_memory(snapshot_dir)?;
    let router = build_router(AppState::new(
        db,
        single_token_auth(TOKEN.to_string()),
        config,
    )?);
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let addr = listener.local_addr()?;
    tokio::spawn(async move {
        let _ = axum::serve(listener, router).await;
    });
    Ok(addr)
}

fn push_entries(base: &str, ids: &[&str]) -> Result<i64> {
    let entries = ids
        .iter()
        .map(|id| WireEntry {
            id: id.to_string(),
            body: BASE64.encode(id.as_bytes()),
        })
        .collect();
    let pushed: PostEntriesResponse = ureq::post(&format!("{base}/entries"))
        .set("Authorization", "Bearer tok")
        .send_json(serde_json::to_value(PostEntriesRequest {
            after: 0,
            entries,
        })?)?
        .into_json()?;
    Ok(pushed.head)
}

fn snapshot_files(dir: &Path) -> Result<Vec<String>> {
    let mut names = Vec::new();
    for entry in std::fs::read_dir(dir)? {
        names.push(entry?.file_name().to_string_lossy().into_owned());
    }
    names.sort();
    Ok(names)
}

fn status_after_partial_body(addr: SocketAddr, head: &str) -> Result<String> {
    let mut stream = TcpStream::connect(addr)?;
    stream.set_read_timeout(Some(Duration::from_secs(5)))?;
    stream.write_all(head.as_bytes())?;
    stream.write_all(b"only a few bytes of a much larger body")?;
    let mut buf = [0u8; 64];
    let n = stream.read(&mut buf)?;
    let text = String::from_utf8_lossy(&buf[..n]).into_owned();
    Ok(text.lines().next().unwrap_or_default().to_string())
}

#[tokio::test]
async fn unauthenticated_uploads_are_refused_before_the_body_arrives() -> Result<()> {
    let dir = scratch_dir("auth-first")?;
    let addr = spawn_server(&dir, ServerConfig::default()).await?;

    let lines = tokio::task::spawn_blocking(move || -> Result<Vec<String>> {
        Ok(vec![
            status_after_partial_body(
                addr,
                "PUT /v1/graphs/g/snapshot?seq=1 HTTP/1.1\r\nHost: x\r\n\
                 Content-Type: application/octet-stream\r\nContent-Length: 200000000\r\n\r\n",
            )?,
            status_after_partial_body(
                addr,
                "POST /v1/graphs/g/entries HTTP/1.1\r\nHost: x\r\n\
                 Content-Type: application/json\r\nContent-Length: 7000000\r\n\r\n",
            )?,
            status_after_partial_body(
                addr,
                "PUT /v1/graphs/g/snapshot?seq=1 HTTP/1.1\r\nHost: x\r\n\
                 Authorization: Bearer wrong\r\nContent-Length: 200000000\r\n\r\n",
            )?,
        ])
    })
    .await??;

    assert_eq!(
        lines,
        vec![
            "HTTP/1.1 401 Unauthorized",
            "HTTP/1.1 401 Unauthorized",
            "HTTP/1.1 401 Unauthorized",
        ]
    );
    assert_eq!(snapshot_files(&dir)?, Vec::<String>::new());
    Ok(())
}

#[tokio::test]
async fn pull_pages_stop_at_the_byte_budget_but_always_carry_one_entry() -> Result<()> {
    let dir = scratch_dir("page-bytes")?;
    let config = ServerConfig {
        max_page_bytes: 10,
        ..ServerConfig::default()
    };
    let addr = spawn_server(&dir, config).await?;
    let base = format!("http://{addr}/v1/graphs/g");

    let pages = tokio::task::spawn_blocking(move || -> Result<Vec<(Vec<i64>, i64)>> {
        let entries = [
            ("a", "123456"),
            ("b", "1234"),
            ("c", "123456789012"),
            ("d", "1"),
        ]
        .iter()
        .map(|(id, body)| WireEntry {
            id: id.to_string(),
            body: BASE64.encode(body.as_bytes()),
        })
        .collect();
        let pushed: PostEntriesResponse = ureq::post(&format!("{base}/entries"))
            .set("Authorization", "Bearer tok")
            .send_json(serde_json::to_value(PostEntriesRequest {
                after: 0,
                entries,
            })?)?
            .into_json()?;
        assert_eq!(pushed.head, 4);

        let mut pages = Vec::new();
        for after in [0, 2, 3] {
            let page: GetEntriesResponse =
                ureq::get(&format!("{base}/entries?after={after}&limit=100"))
                    .set("Authorization", "Bearer tok")
                    .call()?
                    .into_json()?;
            pages.push((page.entries.iter().map(|e| e.seq).collect(), page.head));
        }
        Ok(pages)
    })
    .await??;

    assert_eq!(pages, vec![(vec![1, 2], 4), (vec![3], 4), (vec![4], 4)]);
    Ok(())
}

#[tokio::test]
async fn snapshots_stream_through_files_and_keep_only_the_newest() -> Result<()> {
    let dir = scratch_dir("snapshot-files")?;
    let config = ServerConfig {
        snapshot_body_limit: 1024,
        ..ServerConfig::default()
    };
    let addr = spawn_server(&dir, config).await?;
    let base = format!("http://{addr}/v1/graphs/g");
    let probe_dir = dir.to_path_buf();

    tokio::task::spawn_blocking(move || -> Result<()> {
        assert_eq!(
            push_entries(&base, &["1", "2", "3", "4", "5", "6", "7", "8", "9"])?,
            9
        );
        let chunked_too_large = ureq::put(&format!("{base}/snapshot?seq=1"))
            .set("Authorization", "Bearer tok")
            .send(std::io::repeat(b'x').take(4096));
        assert!(matches!(
            chunked_too_large,
            Err(ureq::Error::Status(413, _))
        ));
        assert_eq!(snapshot_files(&probe_dir)?, Vec::<String>::new());

        let first = vec![7u8; 1000];
        ureq::put(&format!("{base}/snapshot?seq=5"))
            .set("Authorization", "Bearer tok")
            .send_bytes(&first)?;
        let resp = ureq::get(&format!("{base}/snapshot"))
            .set("Authorization", "Bearer tok")
            .call()?;
        assert_eq!(resp.header("x-pith-snapshot-seq"), Some("5"));
        assert_eq!(resp.header("content-length"), Some("1000"));
        let mut got = Vec::new();
        resp.into_reader().read_to_end(&mut got)?;
        assert_eq!(got, first);
        let after_first = snapshot_files(&probe_dir)?;
        assert_eq!(after_first.len(), 1);

        let stale = ureq::put(&format!("{base}/snapshot?seq=5"))
            .set("Authorization", "Bearer tok")
            .send_bytes(b"older");
        match stale {
            Err(ureq::Error::Status(409, resp)) => {
                let body: SnapshotSeqResponse = resp.into_json()?;
                assert_eq!(body.snapshot_seq, 5);
            }
            other => bail!("expected 409, got {other:?}"),
        }
        assert_eq!(snapshot_files(&probe_dir)?, after_first);

        ureq::put(&format!("{base}/snapshot?seq=9"))
            .set("Authorization", "Bearer tok")
            .send_bytes(b"newer")?;
        let after_second = snapshot_files(&probe_dir)?;
        assert_eq!(after_second.len(), 1);
        assert_ne!(after_second, after_first);

        let entries: GetEntriesResponse = ureq::get(&format!("{base}/entries"))
            .set("Authorization", "Bearer tok")
            .call()?
            .into_json()?;
        assert_eq!(entries.snapshot_seq, 9);
        Ok(())
    })
    .await??;

    Ok(())
}

#[tokio::test]
async fn snapshots_labelled_outside_the_log_are_refused() -> Result<()> {
    let dir = scratch_dir("snapshot-seq")?;
    let addr = spawn_server(&dir, ServerConfig::default()).await?;
    let base = format!("http://{addr}/v1/graphs/g");
    let probe_dir = dir.to_path_buf();

    let statuses = tokio::task::spawn_blocking(move || -> Result<Vec<u16>> {
        assert_eq!(push_entries(&base, &["a", "b"])?, 2);
        let mut statuses = Vec::new();
        for seq in ["-1", "3", "9223372036854775807", "0", "2"] {
            let status = match ureq::put(&format!("{base}/snapshot?seq={seq}"))
                .set("Authorization", "Bearer tok")
                .send_bytes(b"snap")
            {
                Ok(resp) => resp.status(),
                Err(ureq::Error::Status(code, _)) => code,
                Err(other) => return Err(other.into()),
            };
            statuses.push(status);
        }
        Ok(statuses)
    })
    .await??;

    assert_eq!(statuses, vec![400, 400, 400, 200, 200]);
    assert_eq!(snapshot_files(&probe_dir)?.len(), 1);
    Ok(())
}

#[test]
fn server_config_rejects_zero_limits() -> Result<()> {
    let dir = scratch_dir("config")?;
    let db = ServerDb::open_in_memory(&dir)?;
    let attempt = |config: ServerConfig| {
        AppState::new(db.clone(), single_token_auth(TOKEN.to_string()), config)
            .err()
            .map(|e| e.to_string())
    };
    let defaults = ServerConfig::default();
    let outcomes = [
        attempt(ServerConfig {
            max_limit: 0,
            ..defaults
        }),
        attempt(ServerConfig {
            max_page_bytes: 0,
            ..defaults
        }),
        attempt(ServerConfig {
            entries_body_limit: 0,
            ..defaults
        }),
        attempt(ServerConfig {
            snapshot_body_limit: 0,
            ..defaults
        }),
        attempt(ServerConfig {
            body_idle_timeout_secs: 0,
            ..defaults
        }),
        attempt(defaults),
    ];
    assert_eq!(
        outcomes,
        [
            Some("max_limit must be at least 1".to_string()),
            Some("max_page_bytes must be at least 1".to_string()),
            Some("entries_body_limit must be at least 1".to_string()),
            Some("snapshot_body_limit must be at least 1".to_string()),
            Some("body_idle_timeout_secs must be at least 1".to_string()),
            None,
        ]
    );
    Ok(())
}

fn create_v0_database(path: &Path, snapshots: &[(&str, i64, &[u8])]) -> Result<()> {
    let conn = rusqlite::Connection::open(path)?;
    conn.execute_batch(
        "CREATE TABLE entries (graph TEXT NOT NULL, seq INTEGER NOT NULL, id TEXT NOT NULL,
             body BLOB NOT NULL, PRIMARY KEY (graph, seq), UNIQUE (graph, id));
         CREATE TABLE snapshots (graph TEXT PRIMARY KEY, seq INTEGER NOT NULL, body BLOB NOT NULL);
         CREATE TABLE checkpoints (graph TEXT NOT NULL, seq INTEGER NOT NULL, device TEXT NOT NULL,
             mac TEXT NOT NULL, PRIMARY KEY (graph, seq, device));
         INSERT INTO entries VALUES ('g', 1, 'e1', x'01'), ('g', 2, 'e2', x'02');",
    )?;
    for (graph, seq, body) in snapshots {
        conn.execute(
            "INSERT INTO snapshots VALUES (?1, ?2, ?3)",
            rusqlite::params![graph, seq, body],
        )?;
    }
    Ok(())
}

fn snapshots_on_disk(db_path: &Path, snapshot_dir: &Path) -> Result<Vec<(String, i64, Vec<u8>)>> {
    let conn = rusqlite::Connection::open(db_path)?;
    let rows: Vec<(String, i64, String)> = conn
        .prepare("SELECT graph, seq, file FROM snapshot_files ORDER BY graph")?
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
        .collect::<Result<_, _>>()?;
    rows.into_iter()
        .map(|(graph, seq, file)| Ok((graph, seq, std::fs::read(snapshot_dir.join(file))?)))
        .collect()
}

#[test]
fn opening_a_v0_database_moves_every_snapshot_blob_into_a_file_once() -> Result<()> {
    let dir = scratch_dir("migrate")?;
    let db_path = dir.join("server.db");
    let snapshots = dir.join("snapshots");
    let small: Vec<u8> = (0..=255u8).cycle().take(5000).collect();
    let large = vec![0xABu8; 1024 * 1024];
    create_v0_database(&db_path, &[("g", 2, &small), ("h", 0, &large)])?;
    let v0_size = std::fs::metadata(&db_path)?.len();

    let expected = vec![
        ("g".to_string(), 2, small.clone()),
        ("h".to_string(), 0, large.clone()),
    ];

    drop(ServerDb::open(&db_path, &snapshots)?);
    assert_eq!(snapshots_on_disk(&db_path, &snapshots)?, expected);
    let files_after_migration = snapshot_files(&snapshots)?;
    assert_eq!(files_after_migration.len(), 2);

    drop(ServerDb::open(&db_path, &snapshots)?);
    assert_eq!(snapshots_on_disk(&db_path, &snapshots)?, expected);
    assert_eq!(snapshot_files(&snapshots)?, files_after_migration);

    let conn = rusqlite::Connection::open(&db_path)?;
    let version: i64 = conn.pragma_query_value(None, "user_version", |r| r.get(0))?;
    let blob_tables: i64 = conn.query_row(
        "SELECT COUNT(*) FROM sqlite_master WHERE name = 'snapshots'",
        [],
        |r| r.get(0),
    )?;
    assert_eq!((version, blob_tables), (1, 0));
    assert!(v0_size > 1024 * 1024);
    assert!(std::fs::metadata(&db_path)?.len() < 64 * 1024);
    Ok(())
}

#[test]
fn opening_a_database_from_a_newer_server_is_refused() -> Result<()> {
    let dir = scratch_dir("newer-schema")?;
    let db_path = dir.join("server.db");
    rusqlite::Connection::open(&db_path)?.pragma_update(None, "user_version", 2)?;

    let refused = ServerDb::open(&db_path, dir.join("snapshots")).err();

    assert_eq!(
        refused.map(|e| e.to_string()),
        Some("database schema version 2 is newer than this server supports (1)".to_string())
    );
    Ok(())
}

#[test]
fn opening_removes_snapshot_files_no_row_points_to() -> Result<()> {
    let dir = scratch_dir("orphans")?;
    let snapshots = dir.join("snapshots");
    std::fs::create_dir_all(&snapshots)?;
    std::fs::write(snapshots.join("orphan.snap"), b"left by a crash")?;
    std::fs::write(snapshots.join("notes.txt"), b"not ours")?;

    ServerDb::open(dir.join("server.db"), &snapshots)?;

    assert_eq!(snapshot_files(&snapshots)?, vec!["notes.txt".to_string()]);
    Ok(())
}

#[tokio::test]
async fn health_answers_without_a_token() -> Result<()> {
    let dir = scratch_dir("health")?;
    let addr = spawn_server(&dir, ServerConfig::default()).await?;
    let body = tokio::task::spawn_blocking(move || -> Result<(u16, String)> {
        let resp = ureq::get(&format!("http://{addr}/healthz")).call()?;
        Ok((resp.status(), resp.into_string()?))
    })
    .await??;
    assert_eq!(body, (200, "ok".to_string()));
    Ok(())
}

fn server_command(dir: &Path) -> Command {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_pith-server"));
    cmd.arg("--bind")
        .arg("127.0.0.1:0")
        .arg("--db")
        .arg(dir.join("server.db"))
        .env_remove("PITH_SERVER_TOKEN")
        .env_remove("PITH_SERVER_TOKEN_FILE")
        .stdout(Stdio::null())
        .stderr(Stdio::piped());
    cmd
}

fn exit_within(mut cmd: Command, limit: Duration) -> Result<(bool, String)> {
    let mut child = cmd.spawn()?;
    let deadline = Instant::now() + limit;
    while child.try_wait()?.is_none() {
        if Instant::now() > deadline {
            child.kill()?;
            child.wait()?;
            bail!("server was still running after {limit:?}");
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    let out = child.wait_with_output()?;
    Ok((
        out.status.success(),
        String::from_utf8_lossy(&out.stderr).trim().to_string(),
    ))
}

#[test]
fn binary_refuses_missing_short_or_doubled_tokens() -> Result<()> {
    let dir = scratch_dir("token-rules")?;
    let token_file = dir.join("token");
    std::fs::write(&token_file, format!("{}\n", "f".repeat(32)))?;

    let limit = Duration::from_secs(5);
    let missing = exit_within(server_command(&dir), limit)?;
    let mut short = server_command(&dir);
    short.env("PITH_SERVER_TOKEN", "x".repeat(31));
    let short = exit_within(short, limit)?;
    let mut doubled = server_command(&dir);
    doubled
        .env("PITH_SERVER_TOKEN", "x".repeat(32))
        .arg("--token-file")
        .arg(&token_file);
    let doubled = exit_within(doubled, limit)?;
    let mut spaced = server_command(&dir);
    spaced.env(
        "PITH_SERVER_TOKEN",
        format!("{} {}", "x".repeat(20), "y".repeat(20)),
    );
    let spaced = exit_within(spaced, limit)?;
    let mut invalid_limit = server_command(&dir);
    invalid_limit
        .env("PITH_SERVER_TOKEN", "x".repeat(32))
        .arg("--max-limit")
        .arg("0");
    let invalid_limit = exit_within(invalid_limit, limit)?;

    assert_eq!(
        missing,
        (
            false,
            "Error: set PITH_SERVER_TOKEN or --token-file".to_string()
        )
    );
    assert_eq!(
        short,
        (
            false,
            "Error: token must be at least 32 characters".to_string()
        )
    );
    assert_eq!(
        doubled,
        (
            false,
            "Error: set either PITH_SERVER_TOKEN or --token-file, not both".to_string()
        )
    );
    assert_eq!(
        spaced,
        (
            false,
            "Error: token must not contain whitespace or control characters".to_string()
        )
    );
    assert_eq!(
        invalid_limit,
        (false, "Error: max_limit must be at least 1".to_string())
    );
    assert!(!dir.join("server.db").exists());
    assert!(!dir.join("server.snapshots").exists());
    Ok(())
}

#[test]
fn binary_reads_a_token_file_and_sigterm_ends_long_polls_and_exits_cleanly() -> Result<()> {
    let dir = scratch_dir("sigterm")?;
    let token_file = dir.join("token");
    std::fs::write(&token_file, format!("{}\n", "f".repeat(32)))?;

    let mut child = server_command(&dir)
        .arg("--token-file")
        .arg(&token_file)
        .spawn()?;
    let mut stderr = BufReader::new(child.stderr.take().expect("stderr is piped"));
    let mut banner = String::new();
    stderr.read_line(&mut banner)?;
    let addr = banner
        .split_once("listening on ")
        .and_then(|(_, rest)| rest.split_whitespace().next())
        .expect("banner names the bound address")
        .to_string();

    let poll_started = Instant::now();
    let long_poll = std::thread::spawn(move || {
        ureq::get(&format!(
            "http://{addr}/v1/graphs/g/entries?after=0&wait=30"
        ))
        .set("Authorization", &format!("Bearer {}", "f".repeat(32)))
        .call()
        .map(|resp| resp.status())
        .map_err(|e| e.to_string())
    });
    std::thread::sleep(Duration::from_millis(300));

    let killed = Command::new("kill")
        .arg("-TERM")
        .arg(child.id().to_string())
        .status()?;
    assert!(killed.success());

    let deadline = Instant::now() + Duration::from_secs(5);
    let status = loop {
        if let Some(status) = child.try_wait()? {
            break status;
        }
        if Instant::now() > deadline {
            child.kill()?;
            bail!("server did not exit within 5s of SIGTERM");
        }
        std::thread::sleep(Duration::from_millis(20));
    };
    assert_eq!(status.code(), Some(0));
    assert_eq!(long_poll.join().expect("long poll thread"), Ok(200));
    assert!(poll_started.elapsed() < Duration::from_secs(5));
    assert!(dir.join("server.snapshots").is_dir());
    Ok(())
}

fn spawn_binary(dir: &Path, extra: &[&str]) -> Result<(std::process::Child, String)> {
    let mut child = server_command(dir)
        .env("PITH_SERVER_TOKEN", "")
        .env("PITH_SERVER_TOKEN_FILE", dir.join("token"))
        .args(extra)
        .spawn()?;
    let mut stderr = BufReader::new(child.stderr.take().expect("stderr is piped"));
    let mut banner = String::new();
    stderr.read_line(&mut banner)?;
    let addr = banner
        .split_once("listening on ")
        .and_then(|(_, rest)| rest.split_whitespace().next())
        .expect("banner names the bound address")
        .to_string();
    Ok((child, addr))
}

fn wait_for_exit(child: &mut std::process::Child, limit: Duration) -> Result<Option<i32>> {
    let deadline = Instant::now() + limit;
    loop {
        if let Some(status) = child.try_wait()? {
            return Ok(status.code());
        }
        if Instant::now() > deadline {
            child.kill()?;
            child.wait()?;
            bail!("server did not exit within {limit:?}");
        }
        std::thread::sleep(Duration::from_millis(20));
    }
}

#[test]
fn binary_accepts_a_token_from_the_environment_and_ignores_an_empty_one() -> Result<()> {
    let dir = scratch_dir("env-token")?;
    let mut child = server_command(&dir)
        .env("PITH_SERVER_TOKEN", "e".repeat(40))
        .spawn()?;
    let mut stderr = BufReader::new(child.stderr.take().expect("stderr is piped"));
    let mut banner = String::new();
    stderr.read_line(&mut banner)?;
    let addr = banner
        .split_once("listening on ")
        .and_then(|(_, rest)| rest.split_whitespace().next())
        .expect("banner names the bound address")
        .to_string();
    let status = ureq::get(&format!("http://{addr}/v1/graphs/g/entries"))
        .set("Authorization", &format!("Bearer {}", "e".repeat(40)))
        .call()?
        .status();
    child.kill()?;
    child.wait()?;
    assert_eq!(status, 200);

    std::fs::write(dir.join("token"), format!("{}\r\n", "f".repeat(32)))?;
    let (mut child, addr) = spawn_binary(&dir, &[])?;
    let status = ureq::get(&format!("http://{addr}/v1/graphs/g/entries"))
        .set("Authorization", &format!("Bearer {}", "f".repeat(32)))
        .call()?
        .status();
    child.kill()?;
    child.wait()?;
    assert_eq!(status, 200);
    Ok(())
}

#[test]
fn shutdown_stops_waiting_for_a_stalled_upload_after_the_grace_period() -> Result<()> {
    let dir = scratch_dir("grace")?;
    std::fs::write(dir.join("token"), "f".repeat(32))?;
    let (mut child, addr) = spawn_binary(&dir, &["--shutdown-grace-secs", "1"])?;

    let mut stalled = TcpStream::connect(&addr)?;
    stalled.write_all(
        format!(
            "POST /v1/graphs/g/entries HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer {}\r\n\
             Content-Type: application/json\r\nContent-Length: 1000\r\n\r\n{{\"after\"",
            "f".repeat(32)
        )
        .as_bytes(),
    )?;
    std::thread::sleep(Duration::from_millis(300));

    let signalled = Instant::now();
    let killed = Command::new("kill")
        .arg("-TERM")
        .arg(child.id().to_string())
        .status()?;
    assert!(killed.success());
    let code = wait_for_exit(&mut child, Duration::from_secs(10))?;
    let took = signalled.elapsed();

    assert_eq!(code, Some(0));
    assert!(took >= Duration::from_millis(900), "exited after {took:?}");
    assert!(took < Duration::from_secs(5), "exited after {took:?}");
    drop(stalled);
    Ok(())
}

#[tokio::test]
async fn refused_graphs_and_refused_snapshot_seqs_are_answered_before_the_body() -> Result<()> {
    let dir = scratch_dir("early-refusals")?;
    let db = ServerDb::open_in_memory(&dir)?;
    let auth: pith_server::auth::AuthFn = std::sync::Arc::new(|token, graph| {
        use pith_server::auth::AuthDecision;
        match (token, graph) {
            ("tok", "g") => AuthDecision::Allow,
            ("tok", _) => AuthDecision::Forbidden,
            _ => AuthDecision::Unauthorized,
        }
    });
    let router = build_router(AppState::new(db, auth, ServerConfig::default())?);
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let addr = listener.local_addr()?;
    tokio::spawn(async move {
        let _ = axum::serve(listener, router).await;
    });
    let probe_dir = dir.to_path_buf();

    let lines = tokio::task::spawn_blocking(move || -> Result<Vec<String>> {
        let base = format!("http://{addr}/v1/graphs/g");
        assert_eq!(push_entries(&base, &["a", "b"])?, 2);
        ureq::put(&format!("{base}/snapshot?seq=2"))
            .set("Authorization", "Bearer tok")
            .send_bytes(b"stored")?;
        let upload = |graph: &str, seq: &str| {
            status_after_partial_body(
                addr,
                &format!(
                    "PUT /v1/graphs/{graph}/snapshot?seq={seq} HTTP/1.1\r\nHost: x\r\n\
                     Authorization: Bearer tok\r\nContent-Length: 200000000\r\n\r\n"
                ),
            )
        };
        Ok(vec![
            upload("other", "1")?,
            upload("g", "3")?,
            upload("g", "2")?,
        ])
    })
    .await??;

    assert_eq!(
        lines,
        vec![
            "HTTP/1.1 403 Forbidden",
            "HTTP/1.1 400 Bad Request",
            "HTTP/1.1 409 Conflict",
        ]
    );
    assert_eq!(snapshot_files(&probe_dir)?.len(), 1);
    Ok(())
}

async fn wait_until_no_staged_files(dir: &Path, expected: usize) -> Result<Vec<String>> {
    let deadline = Instant::now() + Duration::from_secs(5);
    loop {
        let files = snapshot_files(dir)?;
        if files.len() == expected || Instant::now() > deadline {
            return Ok(files);
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

#[tokio::test]
async fn an_upload_cut_off_or_stalled_midway_leaves_no_file_behind() -> Result<()> {
    let dir = scratch_dir("broken-uploads")?;
    let config = ServerConfig {
        body_idle_timeout_secs: 1,
        ..ServerConfig::default()
    };
    let addr = spawn_server(&dir, config).await?;
    let base = format!("http://{addr}/v1/graphs/g");
    tokio::task::spawn_blocking(move || push_entries(&base, &["a"])).await??;

    let head = "PUT /v1/graphs/g/snapshot?seq=1 HTTP/1.1\r\nHost: x\r\n\
                Authorization: Bearer tok\r\nContent-Length: 1000000\r\n\r\n";
    let cut_off = {
        let mut stream = TcpStream::connect(addr)?;
        stream.write_all(head.as_bytes())?;
        stream.write_all(&[1u8; 300_000])?;
        stream
    };
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert_eq!(snapshot_files(&dir)?.len(), 1);
    drop(cut_off);
    assert_eq!(
        wait_until_no_staged_files(&dir, 0).await?,
        Vec::<String>::new()
    );

    let status_line = tokio::task::spawn_blocking(move || -> Result<String> {
        let mut stream = TcpStream::connect(addr)?;
        stream.set_read_timeout(Some(Duration::from_secs(5)))?;
        stream.write_all(head.as_bytes())?;
        stream.write_all(&[1u8; 1000])?;
        let started = Instant::now();
        let mut buf = [0u8; 64];
        let n = stream.read(&mut buf)?;
        assert!(started.elapsed() >= Duration::from_millis(900));
        Ok(String::from_utf8_lossy(&buf[..n])
            .lines()
            .next()
            .unwrap_or_default()
            .to_string())
    })
    .await??;
    assert_eq!(status_line, "HTTP/1.1 408 Request Timeout");
    assert_eq!(
        wait_until_no_staged_files(&dir, 0).await?,
        Vec::<String>::new()
    );
    Ok(())
}

#[tokio::test]
async fn long_polls_end_promptly_when_shutdown_begins_and_stop_watching_the_graph() -> Result<()> {
    let dir = scratch_dir("in-process-shutdown")?;
    let db = ServerDb::open_in_memory(&dir)?;
    let state = AppState::new(
        db,
        single_token_auth(TOKEN.to_string()),
        ServerConfig::default(),
    )?;
    let router = build_router(state.clone());
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let addr = listener.local_addr()?;
    tokio::spawn(async move {
        let _ = axum::serve(listener, router).await;
    });

    let started = Instant::now();
    let poll = tokio::task::spawn_blocking(move || -> Result<(u16, i64)> {
        let resp = ureq::get(&format!(
            "http://{addr}/v1/graphs/g/entries?after=0&wait=30"
        ))
        .set("Authorization", "Bearer tok")
        .call()?;
        let status = resp.status();
        let page: GetEntriesResponse = resp.into_json()?;
        Ok((status, page.head))
    });
    let deadline = Instant::now() + Duration::from_secs(5);
    while state.graphs_with_waiting_pulls() != 1 {
        assert!(Instant::now() < deadline, "long poll never started waiting");
        tokio::time::sleep(Duration::from_millis(10)).await;
    }

    state.begin_shutdown();
    let answered = poll.await??;

    assert_eq!(answered, (200, 0));
    assert!(started.elapsed() < Duration::from_secs(5));
    assert_eq!(state.graphs_with_waiting_pulls(), 0);
    Ok(())
}

#[test]
fn requests_are_still_answered_after_stderr_goes_away() -> Result<()> {
    let dir = scratch_dir("closed-stderr")?;
    std::fs::write(dir.join("token"), "f".repeat(32))?;
    let (mut child, addr) = spawn_binary(&dir, &[])?;

    let refused = match ureq::get(&format!("http://{addr}/v1/graphs/g/entries"))
        .set("Authorization", "Bearer wrong")
        .call()
    {
        Err(ureq::Error::Status(code, _)) => Some(code),
        Ok(_) => None,
        Err(err) => return Err(err.into()),
    };
    let accepted = ureq::get(&format!("http://{addr}/v1/graphs/g/entries"))
        .set("Authorization", &format!("Bearer {}", "f".repeat(32)))
        .call()?
        .status();
    child.kill()?;
    child.wait()?;

    assert_eq!((refused, accepted), (Some(401), 200));
    Ok(())
}
