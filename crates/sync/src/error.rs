use pith_core::Id;
use thiserror::Error;

#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum TransportError {
    #[error("unauthorized")]
    Unauthorized,
    #[error("forbidden")]
    Forbidden,
    #[error("log pruned")]
    LogPruned,
    #[error("request body too large")]
    TooLarge,
    #[error("rate limited; retry after {retry_after_secs}s")]
    RateLimited { retry_after_secs: u64 },
    #[error("storage quota exceeded")]
    QuotaExceeded,
    #[error("server refused request with status {0}")]
    Refused(u16),
    #[error("server error {0}")]
    ServerError(u16),
    #[error("network error: {0}")]
    Network(String),
}

#[derive(Debug, Error)]
pub enum SyncError {
    #[error("core error: {0}")]
    Core(#[from] pith_core::Error),
    #[error("json error: {0}")]
    Json(#[from] serde_json::Error),
    #[error("sync format {0} is newer than this client supports")]
    FormatTooNew(u32),
    #[error("sync log tampered: {0}")]
    LogTampered(String),
    #[error("invalid graph key: {0}")]
    InvalidKey(String),
    #[error("compression error: {0}")]
    Compression(String),
    #[error("duplicate entry rejected by server: {0}")]
    DuplicateEntry(Id),
    #[error("snapshot not found on server")]
    SnapshotNotFound,
    #[error("transport error: {0}")]
    Transport(#[from] TransportError),
}

pub type Result<T> = std::result::Result<T, SyncError>;
