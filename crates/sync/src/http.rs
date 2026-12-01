use std::io::Read;
use std::time::Duration;

use base64::Engine;
use base64::engine::general_purpose::STANDARD as BASE64;
use pith_core::Id;
use uuid::Uuid;

use crate::crypto::{decode_hex_32, encode_hex};
use crate::error::TransportError;
use crate::protocol::{
    GetCheckpointsResponse, GetEntriesResponse, PostEntriesConflict, PostEntriesRequest,
    PostEntriesResponse, PutCheckpointRequest, SNAPSHOT_SEQ_HEADER, SnapshotSeqResponse, WireEntry,
};
use crate::transport::{
    DownloadedSnapshot, PullResponse, PulledEntry, PushEntry, PushResponse, RemoteCheckpoint,
    SnapshotUploadResponse, Transport,
};

#[derive(Clone)]
pub struct HttpTransport {
    base_url: String,
    token: String,
    agent: ureq::Agent,
}

impl HttpTransport {
    pub fn new(base_url: impl Into<String>, token: impl Into<String>) -> Self {
        let base_url = base_url.into().trim_end_matches('/').to_string();
        let agent = ureq::AgentBuilder::new()
            .timeout_connect(Duration::from_secs(10))
            .timeout_read(Duration::from_secs(60))
            .build();
        Self {
            base_url,
            token: token.into(),
            agent,
        }
    }

    fn auth_header(&self) -> String {
        format!("Bearer {}", self.token)
    }

    fn graph_url(&self, graph_id: Id, suffix: &str) -> String {
        format!("{}/v1/graphs/{}{suffix}", self.base_url, graph_id)
    }
}

fn map_status_error(status: u16, resp: ureq::Response) -> TransportError {
    match status {
        401 => TransportError::Unauthorized,
        403 => TransportError::Forbidden,
        410 => TransportError::LogPruned,
        413 => TransportError::TooLarge,
        429 => {
            let retry_after_secs = resp
                .header("Retry-After")
                .and_then(|v| v.trim().parse::<u64>().ok())
                .unwrap_or(5);
            TransportError::RateLimited { retry_after_secs }
        }
        507 => TransportError::QuotaExceeded,
        400..=499 => TransportError::Refused(status),
        _ => TransportError::ServerError(status),
    }
}

fn parse_uuid(raw: &str) -> std::result::Result<Id, TransportError> {
    let uuid = Uuid::parse_str(raw)
        .map_err(|e| TransportError::Network(format!("invalid uuid from server: {e}")))?;
    Ok(Id::from_uuid(uuid))
}

impl Transport for HttpTransport {
    fn get_entries(
        &self,
        graph_id: Id,
        after: i64,
        limit: usize,
        wait_secs: u64,
    ) -> std::result::Result<PullResponse, TransportError> {
        let url = self.graph_url(
            graph_id,
            &format!("/entries?after={after}&limit={limit}&wait={wait_secs}"),
        );
        let resp = match self
            .agent
            .get(&url)
            .set("Authorization", &self.auth_header())
            .call()
        {
            Ok(r) => r,
            Err(ureq::Error::Status(code, r)) => return Err(map_status_error(code, r)),
            Err(ureq::Error::Transport(e)) => return Err(TransportError::Network(e.to_string())),
        };
        let parsed: GetEntriesResponse = resp
            .into_json()
            .map_err(|e| TransportError::Network(format!("invalid entries json: {e}")))?;
        let mut entries = Vec::with_capacity(parsed.entries.len());
        for item in parsed.entries {
            let id = parse_uuid(&item.id)?;
            let body = BASE64
                .decode(&item.body)
                .map_err(|e| TransportError::Network(format!("invalid base64 body: {e}")))?;
            entries.push(PulledEntry {
                seq: item.seq,
                id,
                body,
            });
        }
        Ok(PullResponse {
            entries,
            head: parsed.head,
            snapshot_seq: parsed.snapshot_seq,
        })
    }

    fn post_entries(
        &self,
        graph_id: Id,
        after: i64,
        entries: &[PushEntry],
    ) -> std::result::Result<PushResponse, TransportError> {
        let url = self.graph_url(graph_id, "/entries");
        let wire = PostEntriesRequest {
            after,
            entries: entries
                .iter()
                .map(|e| WireEntry {
                    id: e.id.to_string(),
                    body: BASE64.encode(&e.body),
                })
                .collect(),
        };
        let body_json = serde_json::to_value(&wire)
            .map_err(|e| TransportError::Network(format!("serialize push request: {e}")))?;
        match self
            .agent
            .post(&url)
            .set("Authorization", &self.auth_header())
            .send_json(body_json)
        {
            Ok(r) => {
                let parsed: PostEntriesResponse = r
                    .into_json()
                    .map_err(|e| TransportError::Network(format!("invalid push json: {e}")))?;
                Ok(PushResponse::Appended { head: parsed.head })
            }
            Err(ureq::Error::Status(409, r)) => {
                let conflict: PostEntriesConflict = r
                    .into_json()
                    .map_err(|e| TransportError::Network(format!("invalid 409 json: {e}")))?;
                match conflict {
                    PostEntriesConflict::HeadMoved { head } => Ok(PushResponse::HeadMoved { head }),
                    PostEntriesConflict::DuplicateEntry { id } => {
                        Ok(PushResponse::DuplicateEntry {
                            id: parse_uuid(&id)?,
                        })
                    }
                }
            }
            Err(ureq::Error::Status(code, r)) => Err(map_status_error(code, r)),
            Err(ureq::Error::Transport(e)) => Err(TransportError::Network(e.to_string())),
        }
    }

    fn put_snapshot(
        &self,
        graph_id: Id,
        seq: i64,
        body: &[u8],
    ) -> std::result::Result<SnapshotUploadResponse, TransportError> {
        let url = self.graph_url(graph_id, &format!("/snapshot?seq={seq}"));
        match self
            .agent
            .put(&url)
            .set("Authorization", &self.auth_header())
            .set("Content-Type", "application/octet-stream")
            .send_bytes(body)
        {
            Ok(r) => {
                let parsed: SnapshotSeqResponse = r
                    .into_json()
                    .map_err(|e| TransportError::Network(format!("invalid snapshot json: {e}")))?;
                Ok(SnapshotUploadResponse::Stored {
                    snapshot_seq: parsed.snapshot_seq,
                })
            }
            Err(ureq::Error::Status(409, r)) => {
                let parsed: SnapshotSeqResponse = r.into_json().map_err(|e| {
                    TransportError::Network(format!("invalid 409 snapshot json: {e}"))
                })?;
                Ok(SnapshotUploadResponse::AlreadyNewer {
                    snapshot_seq: parsed.snapshot_seq,
                })
            }
            Err(ureq::Error::Status(code, r)) => Err(map_status_error(code, r)),
            Err(ureq::Error::Transport(e)) => Err(TransportError::Network(e.to_string())),
        }
    }

    fn get_snapshot(
        &self,
        graph_id: Id,
    ) -> std::result::Result<Option<DownloadedSnapshot>, TransportError> {
        let url = self.graph_url(graph_id, "/snapshot");
        let resp = match self
            .agent
            .get(&url)
            .set("Authorization", &self.auth_header())
            .call()
        {
            Ok(r) => r,
            Err(ureq::Error::Status(404, _)) => return Ok(None),
            Err(ureq::Error::Status(code, r)) => return Err(map_status_error(code, r)),
            Err(ureq::Error::Transport(e)) => return Err(TransportError::Network(e.to_string())),
        };
        let seq = resp
            .header(SNAPSHOT_SEQ_HEADER)
            .and_then(|v| v.trim().parse::<i64>().ok())
            .ok_or_else(|| {
                TransportError::Network("missing X-Pith-Snapshot-Seq header".to_string())
            })?;
        let mut body = Vec::new();
        resp.into_reader()
            .read_to_end(&mut body)
            .map_err(|e| TransportError::Network(format!("read snapshot body: {e}")))?;
        Ok(Some(DownloadedSnapshot { seq, body }))
    }

    fn put_checkpoint(
        &self,
        graph_id: Id,
        seq: i64,
        device: Id,
        mac: [u8; 32],
    ) -> std::result::Result<(), TransportError> {
        let url = self.graph_url(graph_id, &format!("/checkpoints/{seq}"));
        let req = PutCheckpointRequest {
            device: device.to_string(),
            mac: encode_hex(&mac),
        };
        let json = serde_json::to_value(&req)
            .map_err(|e| TransportError::Network(format!("serialize checkpoint: {e}")))?;
        match self
            .agent
            .put(&url)
            .set("Authorization", &self.auth_header())
            .send_json(json)
        {
            Ok(_) => Ok(()),
            Err(ureq::Error::Status(code, r)) => Err(map_status_error(code, r)),
            Err(ureq::Error::Transport(e)) => Err(TransportError::Network(e.to_string())),
        }
    }

    fn get_checkpoints(
        &self,
        graph_id: Id,
        seq: i64,
    ) -> std::result::Result<Vec<RemoteCheckpoint>, TransportError> {
        let url = self.graph_url(graph_id, &format!("/checkpoints?seq={seq}"));
        let resp = match self
            .agent
            .get(&url)
            .set("Authorization", &self.auth_header())
            .call()
        {
            Ok(r) => r,
            Err(ureq::Error::Status(code, r)) => return Err(map_status_error(code, r)),
            Err(ureq::Error::Transport(e)) => return Err(TransportError::Network(e.to_string())),
        };
        let parsed: GetCheckpointsResponse = resp
            .into_json()
            .map_err(|e| TransportError::Network(format!("invalid checkpoints json: {e}")))?;
        let mut out = Vec::with_capacity(parsed.checkpoints.len());
        for cp in parsed.checkpoints {
            let device = parse_uuid(&cp.device)?;
            let mac = decode_hex_32(&cp.mac)
                .map_err(|e| TransportError::Network(format!("invalid checkpoint mac: {e}")))?;
            out.push(RemoteCheckpoint {
                seq: cp.seq,
                device,
                mac,
            });
        }
        Ok(out)
    }
}
