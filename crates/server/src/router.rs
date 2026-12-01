use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use axum::body::Bytes;
use axum::extract::{DefaultBodyLimit, Path, Query, State};
use axum::http::{HeaderMap, HeaderName, HeaderValue, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, put};
use axum::{Json, Router};
use base64::Engine;
use base64::engine::general_purpose::STANDARD as BASE64;
use serde::Deserialize;
use tokio::sync::watch;

use crate::auth::{AuthDecision, AuthFn};
use crate::db::{AppendResult, PutSnapshotResult, ServerDb};
use crate::protocol::{
    GetCheckpointsResponse, GetEntriesResponse, PostEntriesConflict, PostEntriesRequest,
    PostEntriesResponse, PulledWireEntry, PutCheckpointRequest, SNAPSHOT_SEQ_HEADER,
    SnapshotSeqResponse,
};

#[derive(Debug, Clone, Copy)]
pub struct ServerConfig {
    pub max_wait_secs: u64,
    pub max_limit: usize,
    pub entries_body_limit: usize,
    pub snapshot_body_limit: usize,
}

impl Default for ServerConfig {
    fn default() -> Self {
        Self {
            max_wait_secs: 30,
            max_limit: 1_000,
            entries_body_limit: 8 * 1024 * 1024,
            snapshot_body_limit: 256 * 1024 * 1024,
        }
    }
}

#[derive(Clone)]
pub struct AppState {
    db: ServerDb,
    auth: AuthFn,
    config: ServerConfig,
    notifiers: Arc<Mutex<HashMap<String, watch::Sender<i64>>>>,
}

impl AppState {
    pub fn new(db: ServerDb, auth: AuthFn, config: ServerConfig) -> Self {
        Self {
            db,
            auth,
            config,
            notifiers: Arc::new(Mutex::new(HashMap::new())),
        }
    }

    fn notifier_for(&self, graph: &str) -> watch::Receiver<i64> {
        let mut map = self
            .notifiers
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        let tx = map
            .entry(graph.to_string())
            .or_insert_with(|| watch::channel(0).0);
        tx.subscribe()
    }

    fn notify_head(&self, graph: &str, head: i64) {
        let mut map = self
            .notifiers
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        let tx = map
            .entry(graph.to_string())
            .or_insert_with(|| watch::channel(head).0);
        let _ = tx.send(head);
    }
}

pub fn build_router(state: AppState) -> Router {
    let entries_limit = state.config.entries_body_limit;
    let snapshot_limit = state.config.snapshot_body_limit;

    let entries_route = Router::new()
        .route(
            "/v1/graphs/{graph}/entries",
            get(get_entries).post(post_entries),
        )
        .layer(DefaultBodyLimit::max(entries_limit));

    let snapshot_route = Router::new()
        .route(
            "/v1/graphs/{graph}/snapshot",
            get(get_snapshot).put(put_snapshot),
        )
        .layer(DefaultBodyLimit::max(snapshot_limit));

    let checkpoint_routes = Router::new()
        .route("/v1/graphs/{graph}/checkpoints/{seq}", put(put_checkpoint))
        .route("/v1/graphs/{graph}/checkpoints", get(get_checkpoints))
        .layer(DefaultBodyLimit::max(64 * 1024));

    Router::new()
        .merge(entries_route)
        .merge(snapshot_route)
        .merge(checkpoint_routes)
        .with_state(state)
}

fn authorize(state: &AppState, headers: &HeaderMap, graph: &str) -> Result<(), StatusCode> {
    let token = headers
        .get(axum::http::header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|s| s.strip_prefix("Bearer "))
        .ok_or(StatusCode::UNAUTHORIZED)?;

    match (state.auth)(token, graph) {
        AuthDecision::Allow => Ok(()),
        AuthDecision::Unauthorized => Err(StatusCode::UNAUTHORIZED),
        AuthDecision::Forbidden => Err(StatusCode::FORBIDDEN),
    }
}

async fn post_entries(
    State(state): State<AppState>,
    Path(graph): Path<String>,
    headers: HeaderMap,
    Json(req): Json<PostEntriesRequest>,
) -> Response {
    if let Err(code) = authorize(&state, &headers, &graph) {
        return code.into_response();
    }

    let mut decoded = Vec::with_capacity(req.entries.len());
    for entry in req.entries {
        let Ok(body) = BASE64.decode(&entry.body) else {
            return StatusCode::BAD_REQUEST.into_response();
        };
        decoded.push((entry.id, body));
    }

    let db = state.db.clone();
    let graph_clone = graph.clone();
    let after = req.after;
    let res =
        tokio::task::spawn_blocking(move || db.append_entries(&graph_clone, after, &decoded)).await;

    match res {
        Ok(Ok(AppendResult::Appended { head })) => {
            state.notify_head(&graph, head);
            (StatusCode::OK, Json(PostEntriesResponse { head })).into_response()
        }
        Ok(Ok(AppendResult::HeadMoved { head })) => (
            StatusCode::CONFLICT,
            Json(PostEntriesConflict::HeadMoved { head }),
        )
            .into_response(),
        Ok(Ok(AppendResult::DuplicateEntry { id })) => (
            StatusCode::CONFLICT,
            Json(PostEntriesConflict::DuplicateEntry { id }),
        )
            .into_response(),
        _ => StatusCode::INTERNAL_SERVER_ERROR.into_response(),
    }
}

#[derive(Deserialize)]
struct GetEntriesQuery {
    #[serde(default)]
    after: i64,
    limit: Option<usize>,
    #[serde(default)]
    wait: u64,
}

async fn get_entries(
    State(state): State<AppState>,
    Path(graph): Path<String>,
    headers: HeaderMap,
    Query(query): Query<GetEntriesQuery>,
) -> Response {
    if let Err(code) = authorize(&state, &headers, &graph) {
        return code.into_response();
    }

    let limit = query
        .limit
        .unwrap_or(state.config.max_limit)
        .clamp(1, state.config.max_limit);
    let wait_secs = query.wait.min(state.config.max_wait_secs);

    let mut rx = state.notifier_for(&graph);
    let first = {
        let db = state.db.clone();
        let g = graph.clone();
        let after = query.after;
        tokio::task::spawn_blocking(move || db.get_entries(&g, after, limit)).await
    };

    let mut page = match first {
        Ok(Ok(p)) => p,
        _ => return StatusCode::INTERNAL_SERVER_ERROR.into_response(),
    };

    if page.entries.is_empty() && wait_secs > 0 {
        let deadline = tokio::time::Instant::now() + Duration::from_secs(wait_secs);
        loop {
            let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
            if remaining.is_zero() {
                break;
            }
            let changed = tokio::time::timeout(remaining, rx.changed()).await;
            if changed.is_err() {
                break;
            }
            let db = state.db.clone();
            let g = graph.clone();
            let after = query.after;
            match tokio::task::spawn_blocking(move || db.get_entries(&g, after, limit)).await {
                Ok(Ok(next_page)) => {
                    page = next_page;
                    if !page.entries.is_empty() {
                        break;
                    }
                }
                _ => return StatusCode::INTERNAL_SERVER_ERROR.into_response(),
            }
        }
    }

    let wire_entries = page
        .entries
        .into_iter()
        .map(|e| PulledWireEntry {
            seq: e.seq,
            id: e.id,
            body: BASE64.encode(&e.body),
        })
        .collect();

    (
        StatusCode::OK,
        Json(GetEntriesResponse {
            entries: wire_entries,
            head: page.head,
            snapshot_seq: page.snapshot_seq,
        }),
    )
        .into_response()
}

#[derive(Deserialize)]
struct PutSnapshotQuery {
    seq: i64,
}

async fn put_snapshot(
    State(state): State<AppState>,
    Path(graph): Path<String>,
    headers: HeaderMap,
    Query(query): Query<PutSnapshotQuery>,
    body: Bytes,
) -> Response {
    if let Err(code) = authorize(&state, &headers, &graph) {
        return code.into_response();
    }

    let db = state.db.clone();
    let seq = query.seq;
    let res = tokio::task::spawn_blocking(move || db.put_snapshot(&graph, seq, &body)).await;

    match res {
        Ok(Ok(PutSnapshotResult::Stored { snapshot_seq })) => {
            (StatusCode::OK, Json(SnapshotSeqResponse { snapshot_seq })).into_response()
        }
        Ok(Ok(PutSnapshotResult::AlreadyNewer { snapshot_seq })) => (
            StatusCode::CONFLICT,
            Json(SnapshotSeqResponse { snapshot_seq }),
        )
            .into_response(),
        _ => StatusCode::INTERNAL_SERVER_ERROR.into_response(),
    }
}

async fn get_snapshot(
    State(state): State<AppState>,
    Path(graph): Path<String>,
    headers: HeaderMap,
) -> Response {
    if let Err(code) = authorize(&state, &headers, &graph) {
        return code.into_response();
    }

    let db = state.db.clone();
    let res = tokio::task::spawn_blocking(move || db.get_snapshot(&graph)).await;

    match res {
        Ok(Ok(Some(snap))) => {
            let mut resp_headers = HeaderMap::new();
            if let Ok(val) = HeaderValue::from_str(&snap.seq.to_string()) {
                resp_headers.insert(HeaderName::from_static("x-pith-snapshot-seq"), val);
            }
            resp_headers.insert(
                axum::http::header::CONTENT_TYPE,
                HeaderValue::from_static("application/octet-stream"),
            );
            (StatusCode::OK, resp_headers, snap.body).into_response()
        }
        Ok(Ok(None)) => StatusCode::NOT_FOUND.into_response(),
        _ => StatusCode::INTERNAL_SERVER_ERROR.into_response(),
    }
}

async fn put_checkpoint(
    State(state): State<AppState>,
    Path((graph, seq)): Path<(String, i64)>,
    headers: HeaderMap,
    Json(req): Json<PutCheckpointRequest>,
) -> Response {
    if let Err(code) = authorize(&state, &headers, &graph) {
        return code.into_response();
    }

    let db = state.db.clone();
    let res =
        tokio::task::spawn_blocking(move || db.put_checkpoint(&graph, seq, &req.device, &req.mac))
            .await;

    match res {
        Ok(Ok(())) => StatusCode::OK.into_response(),
        _ => StatusCode::INTERNAL_SERVER_ERROR.into_response(),
    }
}

#[derive(Deserialize)]
struct GetCheckpointsQuery {
    seq: i64,
}

async fn get_checkpoints(
    State(state): State<AppState>,
    Path(graph): Path<String>,
    headers: HeaderMap,
    Query(query): Query<GetCheckpointsQuery>,
) -> Response {
    if let Err(code) = authorize(&state, &headers, &graph) {
        return code.into_response();
    }

    let db = state.db.clone();
    let seq = query.seq;
    let res = tokio::task::spawn_blocking(move || db.get_checkpoints(&graph, seq)).await;

    match res {
        Ok(Ok(checkpoints)) => {
            (StatusCode::OK, Json(GetCheckpointsResponse { checkpoints })).into_response()
        }
        _ => StatusCode::INTERNAL_SERVER_ERROR.into_response(),
    }
}

pub fn snapshot_seq_header_name() -> &'static str {
    SNAPSHOT_SEQ_HEADER
}
