use std::collections::{HashMap, HashSet, VecDeque};
use std::sync::{Arc, Mutex};

use pith_core::Id;

use crate::error::TransportError;
use crate::transport::{
    DownloadedSnapshot, PullResponse, PulledEntry, PushEntry, PushResponse, RemoteCheckpoint,
    SnapshotUploadResponse, Transport,
};

type PostHook = Box<dyn FnMut(usize) + Send>;

#[derive(Default)]
struct GraphData {
    entries: Vec<PulledEntry>,
    entry_ids: HashSet<Id>,
    snapshot: Option<DownloadedSnapshot>,
    checkpoints: HashMap<(i64, Id), [u8; 32]>,
}

#[derive(Default)]
struct Inner {
    graphs: HashMap<Id, GraphData>,
    next_get_errors: VecDeque<TransportError>,
    next_post_errors: VecDeque<TransportError>,
    next_put_snapshot_errors: VecDeque<TransportError>,
    lose_next_push_responses: usize,
    push_count: usize,
    max_post_body_bytes: Option<usize>,
    after_push_hook: Option<PostHook>,
}

#[derive(Clone, Default)]
pub struct MemoryServer {
    inner: Arc<Mutex<Inner>>,
}

impl MemoryServer {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn fail_next_get(&self, err: TransportError) {
        if let Ok(mut guard) = self.inner.lock() {
            guard.next_get_errors.push_back(err);
        }
    }

    pub fn fail_next_post(&self, err: TransportError) {
        if let Ok(mut guard) = self.inner.lock() {
            guard.next_post_errors.push_back(err);
        }
    }

    pub fn fail_next_put_snapshot(&self, err: TransportError) {
        if let Ok(mut guard) = self.inner.lock() {
            guard.next_put_snapshot_errors.push_back(err);
        }
    }

    pub fn lose_next_push_response(&self) {
        if let Ok(mut guard) = self.inner.lock() {
            guard.lose_next_push_responses += 1;
        }
    }

    pub fn set_max_post_body_bytes(&self, max_bytes: usize) {
        if let Ok(mut guard) = self.inner.lock() {
            guard.max_post_body_bytes = Some(max_bytes);
        }
    }

    pub fn set_after_push_hook(&self, hook: PostHook) {
        if let Ok(mut guard) = self.inner.lock() {
            guard.after_push_hook = Some(hook);
        }
    }

    pub fn push_count(&self) -> usize {
        self.inner.lock().map(|g| g.push_count).unwrap_or(0)
    }

    pub fn head(&self, graph_id: Id) -> i64 {
        self.inner
            .lock()
            .ok()
            .and_then(|g| g.graphs.get(&graph_id).map(|d| d.entries.len() as i64))
            .unwrap_or(0)
    }

    pub fn corrupt_entry_byte(&self, graph_id: Id, seq: i64, byte_idx: usize) {
        if let Ok(mut guard) = self.inner.lock()
            && let Some(data) = guard.graphs.get_mut(&graph_id)
            && let Some(entry) = data.entries.get_mut((seq - 1) as usize)
            && let Some(slot) = entry.body.get_mut(byte_idx)
        {
            *slot ^= 0xFF;
        }
    }

    pub fn swap_entries(&self, graph_id: Id, seq_a: i64, seq_b: i64) {
        if let Ok(mut guard) = self.inner.lock()
            && let Some(data) = guard.graphs.get_mut(&graph_id)
        {
            let a = (seq_a - 1) as usize;
            let b = (seq_b - 1) as usize;
            if a < data.entries.len() && b < data.entries.len() {
                data.entries.swap(a, b);
                data.entries[a].seq = seq_a;
                data.entries[b].seq = seq_b;
            }
        }
    }

    pub fn drop_entry(&self, graph_id: Id, seq: i64) {
        if let Ok(mut guard) = self.inner.lock()
            && let Some(data) = guard.graphs.get_mut(&graph_id)
        {
            let idx = (seq - 1) as usize;
            if idx < data.entries.len() {
                data.entries.remove(idx);
                for (i, entry) in data.entries.iter_mut().enumerate() {
                    entry.seq = (i as i64) + 1;
                }
            }
        }
    }
}

impl Transport for MemoryServer {
    fn get_entries(
        &self,
        graph_id: Id,
        after: i64,
        limit: usize,
        _wait_secs: u64,
    ) -> std::result::Result<PullResponse, TransportError> {
        let mut guard = self
            .inner
            .lock()
            .map_err(|_| TransportError::Network("memory server lock poisoned".to_string()))?;
        if let Some(err) = guard.next_get_errors.pop_front() {
            return Err(err);
        }
        let Some(data) = guard.graphs.get(&graph_id) else {
            return Ok(PullResponse {
                entries: Vec::new(),
                head: 0,
                snapshot_seq: 0,
            });
        };
        let head = data.entries.len() as i64;
        let snapshot_seq = data.snapshot.as_ref().map(|s| s.seq).unwrap_or(0);
        let start = (after.max(0) as usize).min(data.entries.len());
        let end = (start + limit).min(data.entries.len());
        Ok(PullResponse {
            entries: data.entries[start..end].to_vec(),
            head,
            snapshot_seq,
        })
    }

    fn post_entries(
        &self,
        graph_id: Id,
        after: i64,
        entries: &[PushEntry],
    ) -> std::result::Result<PushResponse, TransportError> {
        let mut hook_to_run: Option<(PostHook, usize)> = None;
        let result = {
            let mut guard = self
                .inner
                .lock()
                .map_err(|_| TransportError::Network("memory server lock poisoned".to_string()))?;
            if let Some(err) = guard.next_post_errors.pop_front() {
                return Err(err);
            }
            if let Some(max_bytes) = guard.max_post_body_bytes {
                let total_bytes: usize = entries.iter().map(|e| e.body.len()).sum();
                if total_bytes > max_bytes {
                    return Err(TransportError::TooLarge);
                }
            }

            let data = guard.graphs.entry(graph_id).or_default();
            let head = data.entries.len() as i64;
            if head != after {
                return Ok(PushResponse::HeadMoved { head });
            }
            let mut batch_seen = HashSet::new();
            for entry in entries {
                if data.entry_ids.contains(&entry.id) || !batch_seen.insert(entry.id) {
                    return Ok(PushResponse::DuplicateEntry { id: entry.id });
                }
            }
            for entry in entries {
                let seq = (data.entries.len() as i64) + 1;
                data.entry_ids.insert(entry.id);
                data.entries.push(PulledEntry {
                    seq,
                    id: entry.id,
                    body: entry.body.clone(),
                });
            }
            let new_head = data.entries.len() as i64;
            guard.push_count += 1;
            let count = guard.push_count;
            if let Some(hook) = guard.after_push_hook.take() {
                hook_to_run = Some((hook, count));
            }
            if guard.lose_next_push_responses > 0 {
                guard.lose_next_push_responses -= 1;
                Err(TransportError::Network(
                    "simulated lost push response".to_string(),
                ))
            } else {
                Ok(PushResponse::Appended { head: new_head })
            }
        };

        if let Some((mut hook, count)) = hook_to_run {
            hook(count);
        }
        result
    }

    fn put_snapshot(
        &self,
        graph_id: Id,
        seq: i64,
        body: &[u8],
    ) -> std::result::Result<SnapshotUploadResponse, TransportError> {
        let mut guard = self
            .inner
            .lock()
            .map_err(|_| TransportError::Network("memory server lock poisoned".to_string()))?;
        if let Some(err) = guard.next_put_snapshot_errors.pop_front() {
            return Err(err);
        }
        let data = guard.graphs.entry(graph_id).or_default();
        if let Some(existing) = &data.snapshot
            && existing.seq >= seq
        {
            return Ok(SnapshotUploadResponse::AlreadyNewer {
                snapshot_seq: existing.seq,
            });
        }
        data.snapshot = Some(DownloadedSnapshot {
            seq,
            body: body.to_vec(),
        });
        Ok(SnapshotUploadResponse::Stored { snapshot_seq: seq })
    }

    fn get_snapshot(
        &self,
        graph_id: Id,
    ) -> std::result::Result<Option<DownloadedSnapshot>, TransportError> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| TransportError::Network("memory server lock poisoned".to_string()))?;
        Ok(guard.graphs.get(&graph_id).and_then(|d| d.snapshot.clone()))
    }

    fn put_checkpoint(
        &self,
        graph_id: Id,
        seq: i64,
        device: Id,
        mac: [u8; 32],
    ) -> std::result::Result<(), TransportError> {
        let mut guard = self
            .inner
            .lock()
            .map_err(|_| TransportError::Network("memory server lock poisoned".to_string()))?;
        let data = guard.graphs.entry(graph_id).or_default();
        data.checkpoints.insert((seq, device), mac);
        Ok(())
    }

    fn get_checkpoints(
        &self,
        graph_id: Id,
        seq: i64,
    ) -> std::result::Result<Vec<RemoteCheckpoint>, TransportError> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| TransportError::Network("memory server lock poisoned".to_string()))?;
        let Some(data) = guard.graphs.get(&graph_id) else {
            return Ok(Vec::new());
        };
        let mut out = Vec::new();
        for (&(cp_seq, device), &mac) in &data.checkpoints {
            if cp_seq == seq {
                out.push(RemoteCheckpoint { seq, device, mac });
            }
        }
        Ok(out)
    }
}
