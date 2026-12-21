use std::collections::HashMap;
use std::fmt::Display;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use axum::body::Body;
use axum::extract::{DefaultBodyLimit, Path, Query, Request, State};
use axum::http::{HeaderMap, HeaderName, HeaderValue, StatusCode, header};
use axum::middleware::{self, Next};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, put};
use axum::{Json, Router};
use base64::Engine;
use base64::engine::general_purpose::STANDARD as BASE64;
use futures_util::StreamExt;
use serde::Deserialize;
use thiserror::Error;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::watch;

use crate::auth::{AuthDecision, AuthFn};
use crate::db::{AppendResult, DbError, PullPage, PutSnapshotResult, ServerDb, StagedSnapshot};
use crate::protocol::{
    GetCheckpointsResponse, GetEntriesResponse, PostEntriesConflict, PostEntriesRequest,
    PostEntriesResponse, PulledWireEntry, PutCheckpointRequest, SNAPSHOT_SEQ_HEADER,
    SnapshotSeqResponse,
};

const SNAPSHOT_READ_CHUNK: usize = 256 * 1024;

#[derive(Debug, Clone, Copy)]
pub struct ServerConfig {
    pub max_wait_secs: u64,
    pub max_limit: usize,
    pub max_page_bytes: usize,
    pub entries_body_limit: usize,
    pub snapshot_body_limit: usize,
    pub body_idle_timeout_secs: u64,
}

impl Default for ServerConfig {
    fn default() -> Self {
        Self {
            max_wait_secs: 30,
            max_limit: 1_000,
            max_page_bytes: 4 * 1024 * 1024,
            entries_body_limit: 8 * 1024 * 1024,
            snapshot_body_limit: 256 * 1024 * 1024,
            body_idle_timeout_secs: 60,
        }
    }
}

#[derive(Debug, Error, PartialEq, Eq)]
pub enum ConfigError {
    #[error("{0} must be at least 1")]
    Zero(&'static str),
}

impl ServerConfig {
    pub fn validate(&self) -> Result<(), ConfigError> {
        let positive = [
            ("max_limit", self.max_limit as u64),
            ("max_page_bytes", self.max_page_bytes as u64),
            ("entries_body_limit", self.entries_body_limit as u64),
            ("snapshot_body_limit", self.snapshot_body_limit as u64),
            ("body_idle_timeout_secs", self.body_idle_timeout_secs),
        ];
        match positive.iter().find(|(_, value)| *value == 0) {
            Some((name, _)) => Err(ConfigError::Zero(name)),
            None => Ok(()),
        }
    }
}

#[derive(Clone, Default)]
struct HeadNotifiers {
    senders: Arc<Mutex<HashMap<String, watch::Sender<i64>>>>,
}

impl HeadNotifiers {
    fn senders(&self) -> std::sync::MutexGuard<'_, HashMap<String, watch::Sender<i64>>> {
        self.senders
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn subscribe(&self, graph: &str) -> HeadSubscription {
        let receiver = self
            .senders()
            .entry(graph.to_string())
            .or_insert_with(|| watch::channel(0).0)
            .subscribe();
        HeadSubscription {
            graph: graph.to_string(),
            receiver: Some(receiver),
            notifiers: self.clone(),
        }
    }

    fn publish(&self, graph: &str, head: i64) {
        if let Some(sender) = self.senders().get(graph) {
            sender.send_replace(head);
        }
    }

    fn watched_graphs(&self) -> usize {
        self.senders().len()
    }
}

struct HeadSubscription {
    graph: String,
    receiver: Option<watch::Receiver<i64>>,
    notifiers: HeadNotifiers,
}

impl HeadSubscription {
    async fn changed(&mut self) -> bool {
        match self.receiver.as_mut() {
            Some(receiver) => receiver.changed().await.is_ok(),
            None => false,
        }
    }
}

impl Drop for HeadSubscription {
    fn drop(&mut self) {
        drop(self.receiver.take());
        let mut senders = self.notifiers.senders();
        if senders
            .get(&self.graph)
            .is_some_and(|sender| sender.receiver_count() == 0)
        {
            senders.remove(&self.graph);
        }
    }
}

#[derive(Clone)]
pub struct AppState {
    db: ServerDb,
    auth: AuthFn,
    config: ServerConfig,
    notifiers: HeadNotifiers,
    shutdown: Arc<watch::Sender<bool>>,
}

impl AppState {
    pub fn new(db: ServerDb, auth: AuthFn, config: ServerConfig) -> Result<Self, ConfigError> {
        config.validate()?;
        Ok(Self {
            db,
            auth,
            config,
            notifiers: HeadNotifiers::default(),
            shutdown: Arc::new(watch::channel(false).0),
        })
    }

    pub fn begin_shutdown(&self) {
        self.shutdown.send_replace(true);
    }

    pub fn shutdown_requested(&self) -> impl std::future::Future<Output = ()> + Send + 'static {
        let mut shutdown = self.shutdown.subscribe();
        async move {
            let _ = shutdown.wait_for(|requested| *requested).await;
        }
    }

    pub fn graphs_with_waiting_pulls(&self) -> usize {
        self.notifiers.watched_graphs()
    }
}

pub fn build_router(state: AppState) -> Router {
    let entries_limit = state.config.entries_body_limit;

    let entries_route = Router::new()
        .route(
            "/v1/graphs/{graph}/entries",
            get(get_entries).post(post_entries),
        )
        .layer(DefaultBodyLimit::max(entries_limit));

    let snapshot_route = Router::new().route(
        "/v1/graphs/{graph}/snapshot",
        get(get_snapshot).put(put_snapshot),
    );

    let checkpoint_routes = Router::new()
        .route("/v1/graphs/{graph}/checkpoints/{seq}", put(put_checkpoint))
        .route("/v1/graphs/{graph}/checkpoints", get(get_checkpoints))
        .layer(DefaultBodyLimit::max(64 * 1024));

    let graph_routes = Router::new()
        .merge(entries_route)
        .merge(snapshot_route)
        .merge(checkpoint_routes)
        .route_layer(middleware::from_fn_with_state(state.clone(), require_auth));

    Router::new()
        .route("/healthz", get(health))
        .merge(graph_routes)
        .layer(middleware::from_fn(log_refusals))
        .with_state(state)
}

async fn require_auth(
    State(state): State<AppState>,
    Path(params): Path<HashMap<String, String>>,
    request: Request,
    next: Next,
) -> Response {
    let Some(graph) = params.get("graph") else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let Some(token) = bearer_token(request.headers()) else {
        return StatusCode::UNAUTHORIZED.into_response();
    };
    match (state.auth)(token, graph) {
        AuthDecision::Allow => next.run(request).await,
        AuthDecision::Unauthorized => StatusCode::UNAUTHORIZED.into_response(),
        AuthDecision::Forbidden => StatusCode::FORBIDDEN.into_response(),
    }
}

fn bearer_token(headers: &HeaderMap) -> Option<&str> {
    headers
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|s| s.strip_prefix("Bearer "))
}

async fn log_refusals(request: Request, next: Next) -> Response {
    let method = request.method().clone();
    let path = request.uri().path().to_string();
    let response = next.run(request).await;
    let status = response.status();
    if status.is_server_error() {
        tracing::error!(%method, %path, status = status.as_u16(), "request failed");
    } else if status.is_client_error() && status != StatusCode::CONFLICT {
        tracing::warn!(%method, %path, status = status.as_u16(), "request refused");
    }
    response
}

pub struct InternalError;

impl InternalError {
    fn logged(context: &str, err: impl Display) -> Self {
        tracing::error!("{context}: {err}");
        Self
    }
}

impl IntoResponse for InternalError {
    fn into_response(self) -> Response {
        StatusCode::INTERNAL_SERVER_ERROR.into_response()
    }
}

async fn run_db<T: Send + 'static>(
    context: &'static str,
    db: &ServerDb,
    work: impl FnOnce(ServerDb) -> Result<T, DbError> + Send + 'static,
) -> Result<T, InternalError> {
    let db = db.clone();
    match tokio::task::spawn_blocking(move || work(db)).await {
        Ok(Ok(value)) => Ok(value),
        Ok(Err(err)) => Err(InternalError::logged(context, err)),
        Err(err) => Err(InternalError::logged(context, err)),
    }
}

async fn health(State(state): State<AppState>) -> Response {
    match run_db("health check", &state.db, |db| db.ping()).await {
        Ok(()) => (StatusCode::OK, "ok").into_response(),
        Err(err) => err.into_response(),
    }
}

async fn post_entries(
    State(state): State<AppState>,
    Path(graph): Path<String>,
    Json(req): Json<PostEntriesRequest>,
) -> Response {
    let mut decoded = Vec::with_capacity(req.entries.len());
    for entry in req.entries {
        let Ok(body) = BASE64.decode(&entry.body) else {
            return StatusCode::BAD_REQUEST.into_response();
        };
        decoded.push((entry.id, body));
    }

    let after = req.after;
    let appended_any = !decoded.is_empty();
    let g = graph.clone();
    let result = run_db("append entries", &state.db, move |db| {
        db.append_entries(&g, after, &decoded)
    })
    .await;

    match result {
        Ok(AppendResult::Appended { head }) => {
            if appended_any {
                state.notifiers.publish(&graph, head);
            }
            (StatusCode::OK, Json(PostEntriesResponse { head })).into_response()
        }
        Ok(AppendResult::HeadMoved { head }) => (
            StatusCode::CONFLICT,
            Json(PostEntriesConflict::HeadMoved { head }),
        )
            .into_response(),
        Ok(AppendResult::DuplicateEntry { id }) => (
            StatusCode::CONFLICT,
            Json(PostEntriesConflict::DuplicateEntry { id }),
        )
            .into_response(),
        Err(err) => err.into_response(),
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

async fn read_page(
    state: &AppState,
    graph: &str,
    after: i64,
    limit: usize,
) -> Result<PullPage, InternalError> {
    let g = graph.to_string();
    let max_page_bytes = state.config.max_page_bytes;
    run_db("read entries", &state.db, move |db| {
        db.get_entries(&g, after, limit, max_page_bytes)
    })
    .await
}

async fn get_entries(
    State(state): State<AppState>,
    Path(graph): Path<String>,
    Query(query): Query<GetEntriesQuery>,
) -> Response {
    let limit = query
        .limit
        .unwrap_or(state.config.max_limit)
        .clamp(1, state.config.max_limit);
    let wait_secs = query.wait.min(state.config.max_wait_secs);

    let mut subscription = (wait_secs > 0).then(|| state.notifiers.subscribe(&graph));
    let mut shutdown = state.shutdown.subscribe();
    let mut page = match read_page(&state, &graph, query.after, limit).await {
        Ok(page) => page,
        Err(err) => return err.into_response(),
    };

    if let Some(subscription) = subscription.as_mut()
        && page.entries.is_empty()
        && !*shutdown.borrow()
    {
        let deadline = tokio::time::Instant::now() + Duration::from_secs(wait_secs);
        loop {
            let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
            if remaining.is_zero() {
                break;
            }
            let woke = tokio::select! {
                changed = tokio::time::timeout(remaining, subscription.changed()) => changed.unwrap_or(false),
                _ = shutdown.changed() => false,
            };
            if !woke {
                break;
            }
            page = match read_page(&state, &graph, query.after, limit).await {
                Ok(page) => page,
                Err(err) => return err.into_response(),
            };
            if !page.entries.is_empty() {
                break;
            }
        }
    }
    drop(subscription);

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

enum StreamToFileError {
    TooLarge,
    Stalled,
    ClientBody(axum::Error),
    Disk(std::io::Error),
}

impl IntoResponse for StreamToFileError {
    fn into_response(self) -> Response {
        match self {
            Self::TooLarge => StatusCode::PAYLOAD_TOO_LARGE.into_response(),
            Self::Stalled => StatusCode::REQUEST_TIMEOUT.into_response(),
            Self::ClientBody(err) => {
                tracing::warn!("snapshot upload broke off: {err}");
                StatusCode::BAD_REQUEST.into_response()
            }
            Self::Disk(err) => InternalError::logged("write snapshot", err).into_response(),
        }
    }
}

fn declared_length(headers: &HeaderMap) -> Option<u64> {
    headers
        .get(header::CONTENT_LENGTH)
        .and_then(|v| v.to_str().ok())
        .and_then(|s| s.parse().ok())
}

async fn stream_body_to_file(
    body: Body,
    staged: &StagedSnapshot,
    limit: usize,
    idle_timeout: Duration,
) -> Result<(), StreamToFileError> {
    let mut file = tokio::fs::File::create(staged.path())
        .await
        .map_err(StreamToFileError::Disk)?;
    let mut written = 0usize;
    let mut stream = body.into_data_stream();
    loop {
        let next = tokio::time::timeout(idle_timeout, stream.next())
            .await
            .map_err(|_| StreamToFileError::Stalled)?;
        let Some(chunk) = next else {
            break;
        };
        let chunk = chunk.map_err(StreamToFileError::ClientBody)?;
        written = written.saturating_add(chunk.len());
        if written > limit {
            return Err(StreamToFileError::TooLarge);
        }
        file.write_all(&chunk)
            .await
            .map_err(StreamToFileError::Disk)?;
    }
    file.flush().await.map_err(StreamToFileError::Disk)?;
    file.sync_all().await.map_err(StreamToFileError::Disk)?;
    Ok(())
}

fn snapshot_response(result: PutSnapshotResult, seq: i64) -> Response {
    match result {
        PutSnapshotResult::Stored { snapshot_seq } => {
            (StatusCode::OK, Json(SnapshotSeqResponse { snapshot_seq })).into_response()
        }
        PutSnapshotResult::AlreadyNewer { snapshot_seq } => (
            StatusCode::CONFLICT,
            Json(SnapshotSeqResponse { snapshot_seq }),
        )
            .into_response(),
        PutSnapshotResult::OutsideLog { head } => {
            tracing::warn!(seq, head, "snapshot seq is outside the log");
            StatusCode::BAD_REQUEST.into_response()
        }
    }
}

async fn put_snapshot(
    State(state): State<AppState>,
    Path(graph): Path<String>,
    Query(query): Query<PutSnapshotQuery>,
    headers: HeaderMap,
    body: Body,
) -> Response {
    let limit = state.config.snapshot_body_limit;
    if declared_length(&headers).is_some_and(|len| len > limit as u64) {
        return StatusCode::PAYLOAD_TOO_LARGE.into_response();
    }

    let seq = query.seq;
    let precheck_graph = graph.clone();
    match run_db("check snapshot", &state.db, move |db| {
        db.snapshot_refusal(&precheck_graph, seq)
    })
    .await
    {
        Ok(None) => {}
        Ok(Some(refusal)) => return snapshot_response(refusal, seq),
        Err(err) => return err.into_response(),
    }

    let staged = state.db.stage_snapshot();
    let idle_timeout = Duration::from_secs(state.config.body_idle_timeout_secs);
    if let Err(err) = stream_body_to_file(body, &staged, limit, idle_timeout).await {
        return err.into_response();
    }

    match run_db("store snapshot", &state.db, move |db| {
        db.commit_snapshot(&graph, seq, staged)
    })
    .await
    {
        Ok(result) => snapshot_response(result, seq),
        Err(err) => err.into_response(),
    }
}

fn file_body(file: tokio::fs::File) -> Body {
    let chunks = futures_util::stream::unfold(Some(file), |file| async move {
        let mut file = file?;
        let mut buf = vec![0u8; SNAPSHOT_READ_CHUNK];
        match file.read(&mut buf).await {
            Ok(0) => None,
            Ok(n) => {
                buf.truncate(n);
                Some((Ok(axum::body::Bytes::from(buf)), Some(file)))
            }
            Err(e) => {
                tracing::error!("read snapshot file: {e}");
                Some((Err(e), None))
            }
        }
    });
    Body::from_stream(chunks)
}

async fn get_snapshot(State(state): State<AppState>, Path(graph): Path<String>) -> Response {
    let opened = match run_db("open snapshot", &state.db, move |db| {
        db.open_snapshot(&graph)
    })
    .await
    {
        Ok(Some(opened)) => opened,
        Ok(None) => return StatusCode::NOT_FOUND.into_response(),
        Err(err) => return err.into_response(),
    };

    let mut resp_headers = HeaderMap::new();
    resp_headers.insert(
        HeaderName::from_static("x-pith-snapshot-seq"),
        HeaderValue::from(opened.seq),
    );
    resp_headers.insert(
        header::CONTENT_TYPE,
        HeaderValue::from_static("application/octet-stream"),
    );
    resp_headers.insert(header::CONTENT_LENGTH, HeaderValue::from(opened.len));
    let body = file_body(tokio::fs::File::from_std(opened.file));
    (StatusCode::OK, resp_headers, body).into_response()
}

async fn put_checkpoint(
    State(state): State<AppState>,
    Path((graph, seq)): Path<(String, i64)>,
    Json(req): Json<PutCheckpointRequest>,
) -> Response {
    match run_db("store checkpoint", &state.db, move |db| {
        db.put_checkpoint(&graph, seq, &req.device, &req.mac)
    })
    .await
    {
        Ok(()) => StatusCode::OK.into_response(),
        Err(err) => err.into_response(),
    }
}

#[derive(Deserialize)]
struct GetCheckpointsQuery {
    seq: i64,
}

async fn get_checkpoints(
    State(state): State<AppState>,
    Path(graph): Path<String>,
    Query(query): Query<GetCheckpointsQuery>,
) -> Response {
    let seq = query.seq;
    match run_db("read checkpoints", &state.db, move |db| {
        db.get_checkpoints(&graph, seq)
    })
    .await
    {
        Ok(checkpoints) => {
            (StatusCode::OK, Json(GetCheckpointsResponse { checkpoints })).into_response()
        }
        Err(err) => err.into_response(),
    }
}

pub fn snapshot_seq_header_name() -> &'static str {
    SNAPSHOT_SEQ_HEADER
}

#[cfg(test)]
mod tests {
    use super::HeadNotifiers;

    #[tokio::test]
    async fn a_graph_is_watched_only_while_someone_waits_on_it() {
        let notifiers = HeadNotifiers::default();
        notifiers.publish("g", 1);
        assert_eq!(notifiers.watched_graphs(), 0);

        let mut first = notifiers.subscribe("g");
        let second = notifiers.subscribe("g");
        let other = notifiers.subscribe("h");
        assert_eq!(notifiers.watched_graphs(), 2);

        notifiers.publish("g", 7);
        assert!(first.changed().await);

        drop(second);
        assert_eq!(notifiers.watched_graphs(), 2);
        drop(first);
        assert_eq!(notifiers.watched_graphs(), 1);
        drop(other);
        assert_eq!(notifiers.watched_graphs(), 0);
    }
}
