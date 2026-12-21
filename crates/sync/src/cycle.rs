use std::time::{Duration, SystemTime, UNIX_EPOCH};

use base64::Engine;
use base64::engine::general_purpose::STANDARD as BASE64;
use pith_core::{ApplyRemoteOutcome, Id, Store, SyncEntry, SyncState};

use crate::crypto::{
    DerivedKeys, GraphKey, checkpoint_mac, decrypt_entry, decrypt_snapshot, derive_keys,
    encrypt_entry, encrypt_snapshot, hash_body,
};
use crate::error::{Result, SyncError, TransportError};
use crate::protocol::{PostEntriesRequest, WireEntry};
use crate::transport::{PushEntry, PushResponse, SnapshotUploadResponse, Transport};

pub const PUSH_MAX_ENTRIES: usize = 500;
pub const PUSH_MAX_BYTES: usize = 4 * 1024 * 1024;
pub const PULL_PAGE_LIMIT: usize = 500;
pub const APPLY_IDLE_CHUNK: usize = 50;
pub const SNAPSHOT_EVERY: i64 = 5_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SyncConfig {
    pub push_max_entries: usize,
    pub push_max_bytes: usize,
    pub pull_page_limit: usize,
    pub snapshot_every: i64,
}

impl Default for SyncConfig {
    fn default() -> Self {
        Self {
            push_max_entries: PUSH_MAX_ENTRIES,
            push_max_bytes: PUSH_MAX_BYTES,
            pull_page_limit: PULL_PAGE_LIMIT,
            snapshot_every: SNAPSHOT_EVERY,
        }
    }
}

pub trait Clock: Send + Sync {
    fn now_ms(&self) -> u64;
    fn sleep(&self, duration: Duration);
}

#[derive(Debug, Default, Clone, Copy)]
pub struct SystemClock;

impl Clock for SystemClock {
    fn now_ms(&self) -> u64 {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_millis() as u64)
            .unwrap_or(0)
    }

    fn sleep(&self, duration: Duration) {
        std::thread::sleep(duration);
    }
}

#[derive(Debug, Clone, Default)]
pub struct BackoffState {
    failures: u32,
    next_allowed_ms: u64,
}

impl BackoffState {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn can_attempt(&self, now_ms: u64) -> bool {
        now_ms >= self.next_allowed_ms
    }

    pub fn next_allowed_ms(&self) -> u64 {
        self.next_allowed_ms
    }

    pub fn record_success(&mut self) {
        self.failures = 0;
        self.next_allowed_ms = 0;
    }

    pub fn record_failure(&mut self, now_ms: u64, jitter_ms: u64) -> u64 {
        let base_ms: u64 = 1_000u64
            .saturating_mul(1u64 << self.failures.min(9))
            .min(300_000);
        let delay = (base_ms.saturating_add(jitter_ms % (base_ms / 4 + 1))).min(300_000);
        self.failures = self.failures.saturating_add(1);
        self.next_allowed_ms = now_ms.saturating_add(delay);
        delay
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SyncOutcome {
    Synced {
        pulled: usize,
        pushed: usize,
        rebase_count: usize,
        snapshot_uploaded: bool,
    },
    Diverged {
        seq: i64,
        local_mac: [u8; 32],
        remote_device: Id,
        remote_mac: [u8; 32],
    },
    Unauthorized,
    Forbidden,
    LogPruned,
    TooLarge,
    QuotaExceeded,
    Refused(u16),
    FormatTooNew(u32),
    LogTampered,
    BackedOff {
        retry_at_ms: u64,
    },
    Offline(String),
}

fn outcome_from_transport_error(
    err: TransportError,
    clock: &dyn Clock,
    backoff: &mut BackoffState,
) -> Option<SyncOutcome> {
    match err {
        TransportError::Unauthorized => Some(SyncOutcome::Unauthorized),
        TransportError::Forbidden => Some(SyncOutcome::Forbidden),
        TransportError::LogPruned => Some(SyncOutcome::LogPruned),
        TransportError::TooLarge => Some(SyncOutcome::TooLarge),
        TransportError::QuotaExceeded => Some(SyncOutcome::QuotaExceeded),
        TransportError::Refused(code) => Some(SyncOutcome::Refused(code)),
        TransportError::RateLimited { retry_after_secs } => {
            clock.sleep(Duration::from_secs(retry_after_secs));
            None
        }
        TransportError::ServerError(code) => {
            let now = clock.now_ms();
            let jitter = now % 250;
            backoff.record_failure(now, jitter);
            Some(SyncOutcome::Offline(format!("server error {code}")))
        }
        TransportError::Network(msg) => {
            let now = clock.now_ms();
            let jitter = now % 250;
            backoff.record_failure(now, jitter);
            Some(SyncOutcome::Offline(msg))
        }
    }
}

struct EncryptedBatch {
    push_entries: Vec<PushEntry>,
    seq_entries: Vec<(i64, SyncEntry)>,
    head_hash: [u8; 32],
}

fn encrypt_batch_under_limit(
    keys: &DerivedKeys,
    graph_id: Id,
    after: i64,
    head_hash: [u8; 32],
    pending: &[SyncEntry],
    max_bytes: usize,
) -> Result<EncryptedBatch> {
    let mut push_entries = Vec::new();
    let mut seq_entries = Vec::new();
    let mut prev_hash = head_hash;
    let mut request_bytes = serde_json::to_vec(&PostEntriesRequest {
        after,
        entries: Vec::new(),
    })?
    .len();

    for (idx, entry) in pending.iter().enumerate() {
        let body = encrypt_entry(keys, graph_id, entry, &prev_hash)?;
        let body_hash = hash_body(&body);
        let wire = WireEntry {
            id: entry.id().to_string(),
            body: BASE64.encode(&body),
        };
        let entry_bytes = serde_json::to_vec(&wire)?.len() + usize::from(idx > 0);
        if idx > 0 && request_bytes + entry_bytes > max_bytes {
            break;
        }
        request_bytes += entry_bytes;
        push_entries.push(PushEntry {
            id: entry.id(),
            body,
        });
        seq_entries.push((after + (idx as i64) + 1, entry.clone()));
        prev_hash = body_hash;
    }

    Ok(EncryptedBatch {
        push_entries,
        seq_entries,
        head_hash: prev_hash,
    })
}

pub fn init_sync(
    store: &mut Store,
    transport: &dyn Transport,
    key: &GraphKey,
    graph_id: Id,
    device_id: Id,
) -> Result<SyncState> {
    let state = store.enable_sync(graph_id, device_id)?;
    match publish_first_snapshot(store, transport, key, graph_id) {
        Ok(()) => Ok(state),
        Err(err) => {
            store.abandon_sync_setup()?;
            Err(err)
        }
    }
}

fn publish_first_snapshot(
    store: &mut Store,
    transport: &dyn Transport,
    key: &GraphKey,
    graph_id: Id,
) -> Result<()> {
    let keys = derive_keys(key, graph_id)?;
    let mut raw = Vec::new();
    store.write_snapshot(&mut raw)?;
    let encrypted = encrypt_snapshot(&keys, graph_id, 0, &raw)?;
    match transport.put_snapshot(graph_id, 0, &encrypted)? {
        SnapshotUploadResponse::Stored { snapshot_seq }
        | SnapshotUploadResponse::AlreadyNewer { snapshot_seq } => {
            store.set_snapshot_seq(snapshot_seq)?;
        }
    }
    Ok(())
}

pub fn join_sync(
    store: &mut Store,
    transport: &dyn Transport,
    key: &GraphKey,
    graph_id: Id,
    device_id: Id,
) -> Result<SyncState> {
    let Some(snap) = transport.get_snapshot(graph_id)? else {
        return Err(SyncError::SnapshotNotFound);
    };
    let keys = derive_keys(key, graph_id)?;
    let raw = decrypt_snapshot(&keys, graph_id, snap.seq, &snap.body)?;
    let state = store.load_snapshot(raw.as_slice(), device_id)?;
    Ok(state)
}

pub fn cycle(
    store: &mut Store,
    transport: &dyn Transport,
    key: &GraphKey,
    config: &SyncConfig,
    clock: &dyn Clock,
    backoff: &mut BackoffState,
) -> Result<SyncOutcome> {
    let now = clock.now_ms();
    if !backoff.can_attempt(now) {
        return Ok(SyncOutcome::BackedOff {
            retry_at_ms: backoff.next_allowed_ms(),
        });
    }

    let initial_state = store
        .sync_state()?
        .ok_or(SyncError::Core(pith_core::Error::SyncNotEnabled))?;
    let graph_id = initial_state.graph_id;
    let keys = derive_keys(key, graph_id)?;
    let start_pulled_seq = initial_state.pulled_seq;

    let mut total_pulled = 0usize;
    let mut total_pushed = 0usize;
    let mut rebase_count = 0usize;

    loop {
        let state = store
            .sync_state()?
            .ok_or(SyncError::Core(pith_core::Error::SyncNotEnabled))?;
        let has_pending = store.has_pending_entries()?;

        if has_pending {
            let mut cursor = state.pulled_seq;
            let mut expected_prev = state.head_hash;
            let mut all_decoded: Vec<(i64, SyncEntry)> = Vec::new();
            let mut max_snapshot_seq = state.snapshot_seq;
            loop {
                let pull = match transport.get_entries(graph_id, cursor, config.pull_page_limit, 0)
                {
                    Ok(p) => p,
                    Err(err) => {
                        if let Some(outcome) = outcome_from_transport_error(err, clock, backoff) {
                            return Ok(outcome);
                        }
                        continue;
                    }
                };
                max_snapshot_seq = max_snapshot_seq.max(pull.snapshot_seq);
                if pull.entries.is_empty() {
                    break;
                }
                for item in pull.entries {
                    let (entry, body_hash) =
                        match decrypt_entry(&keys, graph_id, item.id, &item.body, &expected_prev) {
                            Ok(v) => v,
                            Err(SyncError::FormatTooNew(v)) => {
                                return Ok(SyncOutcome::FormatTooNew(v));
                            }
                            Err(SyncError::LogTampered(_)) => return Ok(SyncOutcome::LogTampered),
                            Err(other) => return Err(other),
                        };
                    cursor = item.seq;
                    expected_prev = body_hash;
                    all_decoded.push((item.seq, entry));
                }
                if cursor >= pull.head {
                    break;
                }
            }
            if max_snapshot_seq > state.snapshot_seq {
                store.set_snapshot_seq(max_snapshot_seq)?;
            }
            if !all_decoded.is_empty() {
                match store.apply_remote(state.pulled_seq, &all_decoded, expected_prev)? {
                    ApplyRemoteOutcome::Applied { rebased, .. } => {
                        total_pulled += all_decoded.len();
                        if rebased {
                            rebase_count += 1;
                        }
                    }
                    ApplyRemoteOutcome::AlreadyApplied => {}
                    ApplyRemoteOutcome::Stale { .. } => continue,
                }
            }
        } else {
            let mut restarted = false;
            loop {
                let cur_state = store
                    .sync_state()?
                    .ok_or(SyncError::Core(pith_core::Error::SyncNotEnabled))?;
                let pull = match transport.get_entries(
                    graph_id,
                    cur_state.pulled_seq,
                    config.pull_page_limit,
                    0,
                ) {
                    Ok(p) => p,
                    Err(err) => {
                        if let Some(outcome) = outcome_from_transport_error(err, clock, backoff) {
                            return Ok(outcome);
                        }
                        continue;
                    }
                };
                if pull.snapshot_seq > cur_state.snapshot_seq {
                    store.set_snapshot_seq(pull.snapshot_seq)?;
                }
                if pull.entries.is_empty() {
                    break;
                }
                let mut expected_prev = cur_state.head_hash;
                let mut decoded_page: Vec<(i64, SyncEntry, [u8; 32])> =
                    Vec::with_capacity(pull.entries.len());
                let mut last_seq = cur_state.pulled_seq;
                for item in pull.entries {
                    let (entry, body_hash) =
                        match decrypt_entry(&keys, graph_id, item.id, &item.body, &expected_prev) {
                            Ok(v) => v,
                            Err(SyncError::FormatTooNew(v)) => {
                                return Ok(SyncOutcome::FormatTooNew(v));
                            }
                            Err(SyncError::LogTampered(_)) => return Ok(SyncOutcome::LogTampered),
                            Err(other) => return Err(other),
                        };
                    last_seq = item.seq;
                    expected_prev = body_hash;
                    decoded_page.push((item.seq, entry, body_hash));
                }
                let mut chunk_after = cur_state.pulled_seq;
                for chunk in decoded_page.chunks(APPLY_IDLE_CHUNK) {
                    let chunk_entries: Vec<(i64, SyncEntry)> =
                        chunk.iter().map(|(s, e, _)| (*s, e.clone())).collect();
                    let chunk_hash = chunk.last().map(|(_, _, h)| *h).unwrap_or(expected_prev);
                    match store.apply_remote(chunk_after, &chunk_entries, chunk_hash)? {
                        ApplyRemoteOutcome::Applied {
                            pulled_seq: new_seq,
                            rebased,
                        } => {
                            total_pulled += chunk_entries.len();
                            chunk_after = new_seq;
                            if rebased {
                                rebase_count += 1;
                                restarted = true;
                                break;
                            }
                        }
                        ApplyRemoteOutcome::AlreadyApplied => {
                            if let Some((s, _, _)) = chunk.last() {
                                chunk_after = *s;
                            }
                        }
                        ApplyRemoteOutcome::Stale { .. } => {
                            restarted = true;
                            break;
                        }
                    }
                }
                if restarted {
                    break;
                }
                if last_seq >= pull.head {
                    break;
                }
            }
            if restarted {
                continue;
            }
        }

        let state_before_push = store
            .sync_state()?
            .ok_or(SyncError::Core(pith_core::Error::SyncNotEnabled))?;
        let batch = store.pending_entries(config.push_max_entries)?;
        if batch.is_empty() {
            break;
        }
        let encrypted = encrypt_batch_under_limit(
            &keys,
            graph_id,
            state_before_push.pulled_seq,
            state_before_push.head_hash,
            &batch,
            config.push_max_bytes,
        )?;
        let push_entries = encrypted.push_entries;
        let seq_entries = encrypted.seq_entries;
        let new_head_hash = encrypted.head_hash;

        let push_result = loop {
            match transport.post_entries(graph_id, state_before_push.pulled_seq, &push_entries) {
                Ok(r) => break r,
                Err(err) => {
                    if let Some(outcome) = outcome_from_transport_error(err, clock, backoff) {
                        return Ok(outcome);
                    }
                }
            }
        };

        match push_result {
            PushResponse::Appended { .. } => {
                match store.apply_remote(
                    state_before_push.pulled_seq,
                    &seq_entries,
                    new_head_hash,
                )? {
                    ApplyRemoteOutcome::Applied { .. } => {
                        total_pushed += seq_entries.len();
                    }
                    ApplyRemoteOutcome::AlreadyApplied | ApplyRemoteOutcome::Stale { .. } => {}
                }
            }
            PushResponse::HeadMoved { .. } => continue,
            PushResponse::DuplicateEntry { id } => {
                return Err(SyncError::DuplicateEntry(id));
            }
        }
    }

    backoff.record_success();

    let final_state = store
        .sync_state()?
        .ok_or(SyncError::Core(pith_core::Error::SyncNotEnabled))?;

    if !store.has_pending_entries()? && final_state.pulled_seq > start_pulled_seq {
        let canonical = store.canonical_state_bytes()?;
        let local_mac =
            checkpoint_mac(&keys.mac_key, graph_id, final_state.pulled_seq, &canonical)?;
        match transport.put_checkpoint(
            graph_id,
            final_state.pulled_seq,
            final_state.device_id,
            local_mac,
        ) {
            Ok(()) => {}
            Err(err) => {
                if let Some(outcome) = outcome_from_transport_error(err, clock, backoff) {
                    return Ok(outcome);
                }
            }
        }
        let remote_cps = match transport.get_checkpoints(graph_id, final_state.pulled_seq) {
            Ok(cps) => cps,
            Err(err) => {
                if let Some(outcome) = outcome_from_transport_error(err, clock, backoff) {
                    return Ok(outcome);
                }
                Vec::new()
            }
        };
        for cp in remote_cps {
            if cp.device != final_state.device_id && cp.mac != local_mac {
                return Ok(SyncOutcome::Diverged {
                    seq: final_state.pulled_seq,
                    local_mac,
                    remote_device: cp.device,
                    remote_mac: cp.mac,
                });
            }
        }
    }

    let mut snapshot_uploaded = false;
    if !store.has_pending_entries()?
        && final_state.pulled_seq - final_state.snapshot_seq >= config.snapshot_every
    {
        let mut raw = Vec::new();
        store.write_snapshot(&mut raw)?;
        let encrypted = encrypt_snapshot(&keys, graph_id, final_state.pulled_seq, &raw)?;
        match transport.put_snapshot(graph_id, final_state.pulled_seq, &encrypted) {
            Ok(SnapshotUploadResponse::Stored { snapshot_seq }) => {
                store.set_snapshot_seq(snapshot_seq)?;
                snapshot_uploaded = true;
            }
            Ok(SnapshotUploadResponse::AlreadyNewer { snapshot_seq }) => {
                store.set_snapshot_seq(snapshot_seq)?;
            }
            Err(err) => {
                if let Some(outcome) = outcome_from_transport_error(err, clock, backoff) {
                    return Ok(outcome);
                }
            }
        }
    }

    Ok(SyncOutcome::Synced {
        pulled: total_pulled,
        pushed: total_pushed,
        rebase_count,
        snapshot_uploaded,
    })
}
