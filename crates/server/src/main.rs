use std::future::IntoFuture;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::time::Duration;

use anyhow::{Context, Result, bail};
use clap::Parser;
use pith_server::auth::single_token_auth;
use pith_server::db::ServerDb;
use pith_server::router::{AppState, ServerConfig, build_router};

const MIN_TOKEN_LEN: usize = 32;
const TOKEN_ENV: &str = "PITH_SERVER_TOKEN";

#[derive(Parser)]
#[command(
    name = "pith-server",
    after_help = "The bearer token (at least 32 characters, no whitespace) comes from the PITH_SERVER_TOKEN environment variable or from --token-file, never from an argument."
)]
struct Cli {
    #[arg(long, default_value = "127.0.0.1:8080", env = "PITH_SERVER_BIND")]
    bind: SocketAddr,

    #[arg(long, default_value = "pith-server.db", env = "PITH_SERVER_DB")]
    db: PathBuf,

    #[arg(long, env = "PITH_SERVER_SNAPSHOT_DIR")]
    snapshot_dir: Option<PathBuf>,

    #[arg(long, env = "PITH_SERVER_TOKEN_FILE")]
    token_file: Option<PathBuf>,

    #[arg(long, default_value_t = 30, env = "PITH_SERVER_MAX_WAIT_SECS")]
    max_wait_secs: u64,

    #[arg(long, default_value_t = 1_000, env = "PITH_SERVER_MAX_LIMIT")]
    max_limit: usize,

    #[arg(long, default_value_t = 4 * 1024 * 1024, env = "PITH_SERVER_MAX_PAGE_BYTES")]
    max_page_bytes: usize,

    #[arg(long, default_value_t = 8 * 1024 * 1024, env = "PITH_SERVER_ENTRIES_BODY_LIMIT")]
    entries_body_limit: usize,

    #[arg(long, default_value_t = 256 * 1024 * 1024, env = "PITH_SERVER_SNAPSHOT_BODY_LIMIT")]
    snapshot_body_limit: usize,

    #[arg(long, default_value_t = 60, env = "PITH_SERVER_BODY_IDLE_TIMEOUT_SECS")]
    body_idle_timeout_secs: u64,

    #[arg(long, default_value_t = 30, env = "PITH_SERVER_SHUTDOWN_GRACE_SECS")]
    shutdown_grace_secs: u64,
}

fn read_token(cli: &Cli) -> Result<String> {
    let from_env = std::env::var(TOKEN_ENV).ok().filter(|t| !t.is_empty());
    let token = match (&cli.token_file, from_env) {
        (Some(_), Some(_)) => bail!("set either {TOKEN_ENV} or --token-file, not both"),
        (Some(path), None) => std::fs::read_to_string(path)
            .with_context(|| format!("read token file {}", path.display()))?
            .trim_end_matches(['\r', '\n'])
            .to_string(),
        (None, Some(token)) => token,
        (None, None) => bail!("set {TOKEN_ENV} or --token-file"),
    };
    if token.chars().any(|c| c.is_whitespace() || c.is_control()) {
        bail!("token must not contain whitespace or control characters");
    }
    if token.chars().count() < MIN_TOKEN_LEN {
        bail!("token must be at least {MIN_TOKEN_LEN} characters");
    }
    Ok(token)
}

fn default_snapshot_dir(db: &Path) -> PathBuf {
    db.with_extension("snapshots")
}

#[cfg(unix)]
async fn terminate_signal() {
    match tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate()) {
        Ok(mut signal) => {
            signal.recv().await;
        }
        Err(err) => {
            tracing::error!("listen for SIGTERM: {err}");
            std::future::pending::<()>().await;
        }
    }
}

#[cfg(not(unix))]
async fn terminate_signal() {
    std::future::pending::<()>().await;
}

async fn shutdown_signal() {
    let ctrl_c = async {
        if let Err(err) = tokio::signal::ctrl_c().await {
            tracing::error!("listen for ctrl-c: {err}");
            std::future::pending::<()>().await;
        }
    };
    let terminate = terminate_signal();
    tokio::select! {
        () = ctrl_c => {},
        () = terminate => {},
    }
    tracing::info!("shutting down");
}

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_writer(std::io::stderr)
        .with_ansi(false)
        .with_target(false)
        .log_internal_errors(false)
        .init();
    let cli = Cli::parse();
    let token = read_token(&cli)?;
    let config = ServerConfig {
        max_wait_secs: cli.max_wait_secs,
        max_limit: cli.max_limit,
        max_page_bytes: cli.max_page_bytes,
        entries_body_limit: cli.entries_body_limit,
        snapshot_body_limit: cli.snapshot_body_limit,
        body_idle_timeout_secs: cli.body_idle_timeout_secs,
    };
    config.validate()?;
    let snapshot_dir = cli
        .snapshot_dir
        .clone()
        .unwrap_or_else(|| default_snapshot_dir(&cli.db));
    let db = ServerDb::open(&cli.db, &snapshot_dir)
        .with_context(|| format!("open database {}", cli.db.display()))?;
    let state = AppState::new(db, single_token_auth(token), config)?;
    let router = build_router(state.clone());
    let listener = tokio::net::TcpListener::bind(cli.bind)
        .await
        .with_context(|| format!("bind {}", cli.bind))?;
    tracing::info!(
        db = %cli.db.display(),
        snapshots = %snapshot_dir.display(),
        "listening on {}",
        listener.local_addr()?
    );
    let serve = axum::serve(listener, router)
        .with_graceful_shutdown(state.shutdown_requested())
        .into_future();
    tokio::pin!(serve);
    tokio::select! {
        served = &mut serve => return Ok(served?),
        () = shutdown_signal() => state.begin_shutdown(),
    }
    let grace = Duration::from_secs(cli.shutdown_grace_secs);
    match tokio::time::timeout(grace, serve).await {
        Ok(served) => served?,
        Err(_) => tracing::warn!(
            "requests still open after {}s of shutdown, closing them",
            grace.as_secs()
        ),
    }
    Ok(())
}
