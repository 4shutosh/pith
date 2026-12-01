use pith_core::Id;

use crate::error::TransportError;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PushEntry {
    pub id: Id,
    pub body: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PulledEntry {
    pub seq: i64,
    pub id: Id,
    pub body: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PullResponse {
    pub entries: Vec<PulledEntry>,
    pub head: i64,
    pub snapshot_seq: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PushResponse {
    Appended { head: i64 },
    HeadMoved { head: i64 },
    DuplicateEntry { id: Id },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SnapshotUploadResponse {
    Stored { snapshot_seq: i64 },
    AlreadyNewer { snapshot_seq: i64 },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DownloadedSnapshot {
    pub seq: i64,
    pub body: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RemoteCheckpoint {
    pub seq: i64,
    pub device: Id,
    pub mac: [u8; 32],
}

pub trait Transport: Send + Sync {
    fn get_entries(
        &self,
        graph_id: Id,
        after: i64,
        limit: usize,
        wait_secs: u64,
    ) -> std::result::Result<PullResponse, TransportError>;

    fn post_entries(
        &self,
        graph_id: Id,
        after: i64,
        entries: &[PushEntry],
    ) -> std::result::Result<PushResponse, TransportError>;

    fn put_snapshot(
        &self,
        graph_id: Id,
        seq: i64,
        body: &[u8],
    ) -> std::result::Result<SnapshotUploadResponse, TransportError>;

    fn get_snapshot(
        &self,
        graph_id: Id,
    ) -> std::result::Result<Option<DownloadedSnapshot>, TransportError>;

    fn put_checkpoint(
        &self,
        graph_id: Id,
        seq: i64,
        device: Id,
        mac: [u8; 32],
    ) -> std::result::Result<(), TransportError>;

    fn get_checkpoints(
        &self,
        graph_id: Id,
        seq: i64,
    ) -> std::result::Result<Vec<RemoteCheckpoint>, TransportError>;
}
