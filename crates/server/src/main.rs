use std::net::SocketAddr;
use std::path::PathBuf;

use anyhow::Result;
use clap::Parser;
use pith_server::auth::single_token_auth;
use pith_server::db::ServerDb;
use pith_server::router::{AppState, ServerConfig, build_router};

#[derive(Parser)]
#[command(name = "pith-server")]
struct Cli {
    #[arg(long, default_value = "127.0.0.1:8080", env = "PITH_SERVER_BIND")]
    bind: SocketAddr,

    #[arg(long, default_value = "pith-server.db", env = "PITH_SERVER_DB")]
    db: PathBuf,

    #[arg(long, env = "PITH_SERVER_TOKEN")]
    token: String,

    #[arg(long, default_value_t = 30)]
    max_wait_secs: u64,

    #[arg(long, default_value_t = 1_000)]
    max_limit: usize,

    #[arg(long, default_value_t = 8 * 1024 * 1024)]
    entries_body_limit: usize,

    #[arg(long, default_value_t = 256 * 1024 * 1024)]
    snapshot_body_limit: usize,
}

#[tokio::main]
async fn main() -> Result<()> {
    let cli = Cli::parse();
    let db = ServerDb::open(&cli.db)?;
    let auth = single_token_auth(cli.token);
    let config = ServerConfig {
        max_wait_secs: cli.max_wait_secs,
        max_limit: cli.max_limit,
        entries_body_limit: cli.entries_body_limit,
        snapshot_body_limit: cli.snapshot_body_limit,
    };
    let router = build_router(AppState::new(db, auth, config));
    let listener = tokio::net::TcpListener::bind(cli.bind).await?;
    axum::serve(listener, router).await?;
    Ok(())
}
