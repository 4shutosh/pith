use std::fs;
use std::path::{Path, PathBuf};
use std::time::Duration;

use clap::{Args, Subcommand};
use pith_core::{Id, Store};
use pith_sync::{
    BackoffState, Clock, GraphKey, HttpTransport, SyncConfig, SyncError, SyncOutcome, SystemClock,
    Transport, cycle, encode_hex, init_sync, join_sync,
};
use serde::Serialize;
use uuid::Uuid;

#[derive(Debug, Args)]
pub struct SyncArgs {
    #[command(subcommand)]
    pub action: Option<SyncAction>,

    #[arg(long, env = "PITH_SYNC_SERVER", global = true)]
    pub server: Option<String>,

    #[arg(long, env = "PITH_SYNC_TOKEN", global = true)]
    pub token: Option<String>,

    #[arg(long, env = "PITH_SYNC_KEY", global = true)]
    pub key: Option<String>,

    #[arg(long, env = "PITH_SYNC_KEY_FILE", global = true)]
    pub key_file: Option<PathBuf>,

    #[arg(long)]
    pub watch: bool,

    #[arg(long, default_value_t = 25)]
    pub wait: u64,
}

#[derive(Debug, Subcommand)]
pub enum SyncAction {
    Init,
    Join {
        #[arg(long)]
        graph: String,
    },
    Status,
}

#[derive(Serialize)]
struct InitOutput {
    graph_id: String,
    device_id: String,
    key: String,
    pulled_seq: i64,
    #[serde(skip_serializing_if = "Option::is_none")]
    key_file: Option<String>,
}

#[derive(Serialize)]
struct JoinOutput {
    graph_id: String,
    device_id: String,
    pulled_seq: i64,
}

#[derive(Serialize)]
struct ConflictOutput {
    seq: i64,
    ts: i64,
    txn_id: String,
    kind: String,
    entity_id: String,
    copy_id: Option<String>,
}

#[derive(Serialize)]
struct StatusOutput {
    enabled: bool,
    graph_id: Option<String>,
    device_id: Option<String>,
    pulled_seq: i64,
    snapshot_seq: i64,
    pending_count: usize,
    conflicts: Vec<ConflictOutput>,
}

#[derive(Serialize)]
struct CycleOutput {
    outcome: &'static str,
    pulled_seq: i64,
    pending_count: usize,
    #[serde(skip_serializing_if = "Option::is_none")]
    pulled: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pushed: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    rebase_count: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    snapshot_uploaded: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    detail: Option<String>,
}

pub struct SyncCliError {
    pub code: &'static str,
    pub message: String,
}

impl SyncCliError {
    fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }
}

impl From<pith_core::Error> for SyncCliError {
    fn from(err: pith_core::Error) -> Self {
        Self {
            code: err.code(),
            message: err.to_string(),
        }
    }
}

impl From<SyncError> for SyncCliError {
    fn from(err: SyncError) -> Self {
        let code = match &err {
            SyncError::Core(e) => e.code(),
            SyncError::Json(_) => "json_error",
            SyncError::FormatTooNew(_) => "sync_format_too_new",
            SyncError::LogTampered(_) => "sync_log_tampered",
            SyncError::InvalidKey(_) => "invalid_sync_key",
            SyncError::Compression(_) => "compression_error",
            SyncError::DuplicateEntry(_) => "duplicate_entry",
            SyncError::SnapshotNotFound => "snapshot_not_found",
            SyncError::Transport(_) => "transport_error",
        };
        Self {
            code,
            message: err.to_string(),
        }
    }
}

fn require_server_and_token(args: &SyncArgs) -> Result<(String, String), SyncCliError> {
    let server = args.server.clone().ok_or_else(|| {
        SyncCliError::new(
            "missing_sync_server",
            "missing --server (or PITH_SYNC_SERVER)",
        )
    })?;
    let token = args.token.clone().ok_or_else(|| {
        SyncCliError::new("missing_sync_token", "missing --token (or PITH_SYNC_TOKEN)")
    })?;
    Ok((server, token))
}

fn read_key(args: &SyncArgs) -> Result<GraphKey, SyncCliError> {
    if let Some(raw) = &args.key {
        return Ok(GraphKey::from_grouped_base32(raw)?);
    }
    if let Some(path) = &args.key_file {
        let content = fs::read_to_string(path).map_err(|e| {
            SyncCliError::new(
                "key_file_read_error",
                format!("failed to read key file: {e}"),
            )
        })?;
        return Ok(GraphKey::from_grouped_base32(&content)?);
    }
    Err(SyncCliError::new(
        "missing_sync_key",
        "missing --key (or PITH_SYNC_KEY / --key-file)",
    ))
}

fn write_key_file(path: &Path, key_text: &str) -> Result<(), SyncCliError> {
    if let Some(parent) = path.parent()
        && !parent.as_os_str().is_empty()
    {
        fs::create_dir_all(parent).map_err(|e| {
            SyncCliError::new(
                "key_file_write_error",
                format!("failed to create key dir: {e}"),
            )
        })?;
    }
    fs::write(path, format!("{key_text}\n")).map_err(|e| {
        SyncCliError::new(
            "key_file_write_error",
            format!("failed to write key file: {e}"),
        )
    })?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(path, fs::Permissions::from_mode(0o600)).map_err(|e| {
            SyncCliError::new(
                "key_file_chmod_error",
                format!("failed to chmod 0600 on key file: {e}"),
            )
        })?;
    }
    Ok(())
}

fn print_json<T: Serialize>(value: &T) -> Result<(), SyncCliError> {
    let text = serde_json::to_string_pretty(value)
        .map_err(|e| SyncCliError::new("json_error", e.to_string()))?;
    println!("{text}");
    Ok(())
}

fn format_outcome(
    store: &Store,
    outcome: &SyncOutcome,
) -> Result<(CycleOutput, bool), SyncCliError> {
    let state = store.sync_state()?;
    let pulled_seq = state.as_ref().map(|s| s.pulled_seq).unwrap_or(0);
    let pending_count = if state.is_some() {
        store.pending_entries(usize::MAX)?.len()
    } else {
        0
    };
    let (label, pulled, pushed, rebase_count, snapshot_uploaded, detail, ok) = match outcome {
        SyncOutcome::Synced {
            pulled,
            pushed,
            rebase_count,
            snapshot_uploaded,
        } => (
            "synced",
            Some(*pulled),
            Some(*pushed),
            Some(*rebase_count),
            Some(*snapshot_uploaded),
            None,
            true,
        ),
        SyncOutcome::Diverged {
            seq,
            local_mac,
            remote_device,
            remote_mac,
        } => (
            "diverged",
            None,
            None,
            None,
            None,
            Some(format!(
                "seq={seq} local={} remote({remote_device})={}",
                encode_hex(local_mac),
                encode_hex(remote_mac)
            )),
            false,
        ),
        SyncOutcome::Unauthorized => ("unauthorized", None, None, None, None, None, false),
        SyncOutcome::Forbidden => ("forbidden", None, None, None, None, None, false),
        SyncOutcome::LogPruned => ("log_pruned", None, None, None, None, None, false),
        SyncOutcome::TooLarge => ("too_large", None, None, None, None, None, false),
        SyncOutcome::QuotaExceeded => ("quota_exceeded", None, None, None, None, None, false),
        SyncOutcome::Refused(code) => (
            "refused",
            None,
            None,
            None,
            None,
            Some(format!("status {code}")),
            false,
        ),
        SyncOutcome::FormatTooNew(v) => (
            "format_too_new",
            None,
            None,
            None,
            None,
            Some(format!("format {v}")),
            false,
        ),
        SyncOutcome::LogTampered => ("log_tampered", None, None, None, None, None, false),
        SyncOutcome::BackedOff { retry_at_ms } => (
            "backed_off",
            None,
            None,
            None,
            None,
            Some(format!("retry_at_ms={retry_at_ms}")),
            false,
        ),
        SyncOutcome::Offline(msg) => ("offline", None, None, None, None, Some(msg.clone()), false),
    };
    Ok((
        CycleOutput {
            outcome: label,
            pulled_seq,
            pending_count,
            pulled,
            pushed,
            rebase_count,
            snapshot_uploaded,
            detail,
        },
        ok,
    ))
}

pub fn run_sync(store: &mut Store, args: SyncArgs, json: bool) -> Result<(), SyncCliError> {
    match args.action {
        Some(SyncAction::Status) => {
            let state = store.sync_state()?;
            let conflicts: Vec<ConflictOutput> = store
                .sync_conflicts()?
                .into_iter()
                .map(|c| ConflictOutput {
                    seq: c.seq,
                    ts: c.ts,
                    txn_id: c.txn_id.to_string(),
                    kind: c.kind,
                    entity_id: c.entity_id.to_string(),
                    copy_id: c.copy_id.map(|id| id.to_string()),
                })
                .collect();
            let pending_count = if state.is_some() {
                store.pending_entries(usize::MAX)?.len()
            } else {
                0
            };
            let out = StatusOutput {
                enabled: state.is_some(),
                graph_id: state.as_ref().map(|s| s.graph_id.to_string()),
                device_id: state.as_ref().map(|s| s.device_id.to_string()),
                pulled_seq: state.as_ref().map(|s| s.pulled_seq).unwrap_or(0),
                snapshot_seq: state.as_ref().map(|s| s.snapshot_seq).unwrap_or(0),
                pending_count,
                conflicts,
            };
            if json {
                print_json(&out)?;
            } else if out.enabled {
                println!(
                    "graph: {}\ndevice: {}\npulled_seq: {}\nsnapshot_seq: {}\npending: {}\nconflicts: {}",
                    out.graph_id.as_deref().unwrap_or(""),
                    out.device_id.as_deref().unwrap_or(""),
                    out.pulled_seq,
                    out.snapshot_seq,
                    out.pending_count,
                    out.conflicts.len()
                );
            } else {
                println!("sync: disabled");
            }
            Ok(())
        }

        Some(SyncAction::Init) => {
            let (server, token) = require_server_and_token(&args)?;
            let transport = HttpTransport::new(server, token);
            let graph_id = Id::new();
            let device_id = Id::new();
            let key = GraphKey::generate();
            let state = init_sync(store, &transport, &key, graph_id, device_id)?;
            let key_text = key.to_grouped_base32();
            if let Some(path) = &args.key_file {
                write_key_file(path, &key_text)?;
            }
            let out = InitOutput {
                graph_id: state.graph_id.to_string(),
                device_id: state.device_id.to_string(),
                key: key_text,
                pulled_seq: state.pulled_seq,
                key_file: args.key_file.as_ref().map(|p| p.display().to_string()),
            };
            if json {
                print_json(&out)?;
            } else {
                println!(
                    "initialized sync\ngraph: {}\ndevice: {}\nkey: {}",
                    out.graph_id, out.device_id, out.key
                );
            }
            Ok(())
        }

        Some(SyncAction::Join { ref graph }) => {
            let (server, token) = require_server_and_token(&args)?;
            let key = read_key(&args)?;
            let uuid = Uuid::parse_str(graph.trim()).map_err(|e| {
                SyncCliError::new("invalid_graph_id", format!("invalid graph uuid: {e}"))
            })?;
            let graph_id = Id::from_uuid(uuid);
            let device_id = Id::new();
            let transport = HttpTransport::new(server, token);
            join_sync(store, &transport, &key, graph_id, device_id)?;
            let mut backoff = BackoffState::new();
            let _ = cycle(
                store,
                &transport,
                &key,
                &SyncConfig::default(),
                &SystemClock,
                &mut backoff,
            )?;
            let state = store
                .sync_state()?
                .ok_or_else(|| SyncCliError::new("sync_not_enabled", "sync state missing"))?;
            let out = JoinOutput {
                graph_id: state.graph_id.to_string(),
                device_id: state.device_id.to_string(),
                pulled_seq: state.pulled_seq,
            };
            if json {
                print_json(&out)?;
            } else {
                println!(
                    "joined graph {}\ndevice: {}\npulled_seq: {}",
                    out.graph_id, out.device_id, out.pulled_seq
                );
            }
            Ok(())
        }

        None => {
            let (server, token) = require_server_and_token(&args)?;
            let key = read_key(&args)?;
            let transport = HttpTransport::new(server, token);
            let config = SyncConfig::default();
            let clock = SystemClock;
            let mut backoff = BackoffState::new();

            if !args.watch {
                let outcome = cycle(store, &transport, &key, &config, &clock, &mut backoff)?;
                let (out, ok) = format_outcome(store, &outcome)?;
                if json {
                    print_json(&out)?;
                } else {
                    println!(
                        "sync {}: pulled_seq={} pending={}",
                        out.outcome, out.pulled_seq, out.pending_count
                    );
                }
                if ok {
                    return Ok(());
                }
                return Err(SyncCliError::new(
                    out.outcome,
                    out.detail.unwrap_or_else(|| out.outcome.to_string()),
                ));
            }

            loop {
                let outcome = cycle(store, &transport, &key, &config, &clock, &mut backoff)?;
                let (out, ok) = format_outcome(store, &outcome)?;
                if json {
                    print_json(&out)?;
                } else {
                    println!(
                        "sync {}: pulled_seq={} pending={}",
                        out.outcome, out.pulled_seq, out.pending_count
                    );
                }
                match outcome {
                    SyncOutcome::Synced { .. } => {
                        if let Some(state) = store.sync_state()? {
                            let _ = transport.get_entries(
                                state.graph_id,
                                state.pulled_seq,
                                1,
                                args.wait,
                            );
                        }
                    }
                    SyncOutcome::Offline(_) | SyncOutcome::BackedOff { .. } => {
                        let wait_ms = backoff.next_allowed_ms().saturating_sub(clock.now_ms());
                        clock.sleep(Duration::from_millis(wait_ms.max(1_000)));
                    }
                    _ if !ok => {
                        return Err(SyncCliError::new(
                            out.outcome,
                            out.detail.unwrap_or_else(|| out.outcome.to_string()),
                        ));
                    }
                    _ => {}
                }
            }
        }
    }
}
