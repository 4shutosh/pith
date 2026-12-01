use anyhow::Result;
use pith_core::{ApplyRemoteOutcome, Id, Op, Origin, Store, SyncEntry, TxMeta};

struct Rng(u64);

impl Rng {
    fn new(seed: u64) -> Self {
        Self(seed.wrapping_add(0x9E37_79B9_7F4A_7C15) | 1)
    }

    fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }

    fn range(&mut self, bound: usize) -> usize {
        (self.next_u64() as usize) % bound
    }
}

type PullBatch = (Vec<(i64, SyncEntry)>, [u8; 32]);

struct SimLog {
    entries: Vec<(i64, SyncEntry, [u8; 32])>,
}

impl SimLog {
    fn new() -> Self {
        Self {
            entries: Vec::new(),
        }
    }

    fn head(&self) -> i64 {
        self.entries.len() as i64
    }

    fn pull(&self, after: i64) -> PullBatch {
        let slice = &self.entries[after as usize..];
        let entries = slice.iter().map(|(s, e, _)| (*s, e.clone())).collect();
        let hash = slice.last().map(|(_, _, h)| *h).unwrap_or([0u8; 32]);
        (entries, hash)
    }

    fn push(&mut self, after: i64, batch: Vec<SyncEntry>) -> Option<PullBatch> {
        if self.head() != after {
            return None;
        }
        let mut out = Vec::with_capacity(batch.len());
        let mut last_hash = self.entries.last().map(|(_, _, h)| *h).unwrap_or([0u8; 32]);
        for entry in batch {
            let seq = (self.entries.len() as i64) + 1;
            let mut hash = [0u8; 32];
            hash[0..8].copy_from_slice(&seq.to_le_bytes());
            hash[8..24].copy_from_slice(entry.id().as_bytes());
            hash[24..32].copy_from_slice(&last_hash[0..8]);
            last_hash = hash;
            self.entries.push((seq, entry.clone(), hash));
            out.push((seq, entry));
        }
        Some((out, last_hash))
    }
}

fn sync_replica(store: &mut Store, log: &mut SimLog, seed: u64) -> Result<()> {
    for _ in 0..32 {
        let pulled = store.sync_state()?.expect("sync enabled").pulled_seq;
        if pulled < log.head() {
            let (entries, hash) = log.pull(pulled);
            let outcome = store
                .apply_remote(pulled, &entries, hash)
                .unwrap_or_else(|e| {
                    panic!("seed={seed} apply_remote pull failed: {e}");
                });
            assert!(
                matches!(outcome, ApplyRemoteOutcome::Applied { .. }),
                "seed={seed} unexpected pull outcome: {outcome:?}"
            );
        }
        let pending = store.pending_entries(500)?;
        if pending.is_empty() {
            return Ok(());
        }
        let pulled_now = store.sync_state()?.expect("sync enabled").pulled_seq;
        if let Some((pushed, hash)) = log.push(pulled_now, pending) {
            let outcome = store
                .apply_remote(pulled_now, &pushed, hash)
                .unwrap_or_else(|e| {
                    panic!("seed={seed} apply_remote push-ack failed: {e}");
                });
            assert!(
                matches!(outcome, ApplyRemoteOutcome::Applied { rebased: false, .. }),
                "seed={seed} unexpected push-ack outcome: {outcome:?}"
            );
        }
    }
    panic!("seed={seed} sync_replica did not converge in 32 rounds");
}

fn pull_only(store: &mut Store, log: &SimLog, seed: u64) -> Result<()> {
    let pulled = store.sync_state()?.expect("sync enabled").pulled_seq;
    if pulled < log.head() {
        let (entries, hash) = log.pull(pulled);
        store
            .apply_remote(pulled, &entries, hash)
            .unwrap_or_else(|e| {
                panic!("seed={seed} pull_only failed: {e}");
            });
    }
    Ok(())
}

fn apply_random_op(
    store: &mut Store,
    rng: &mut Rng,
    known_pages: &mut Vec<Id>,
    known_blocks: &mut Vec<Id>,
    actor: &str,
) {
    let meta = TxMeta::new(Origin::User, actor, "sim");
    let choice = rng.range(16);
    let titles = ["Alpha", "Beta", "Gamma", "Delta", "Shared"];
    let order_keys = ["a0", "a5", "b0", "m0", "z0"];

    match choice {
        0 => {
            let id = Id::new();
            let is_journal = rng.range(4) == 0;
            let (title, journal_day, doc_mode) = if is_journal {
                let d = 20261201 + (rng.range(3) as i32);
                (format!("2026-12-{:02}", d % 100), Some(d), false)
            } else {
                let t = titles[rng.range(titles.len())].to_string();
                (t, None, rng.range(3) == 0)
            };
            if store
                .apply_ops(
                    &[Op::CreatePage {
                        id,
                        title,
                        journal_day,
                        document_mode: doc_mode,
                    }],
                    &meta,
                )
                .is_ok()
            {
                known_pages.push(id);
            }
        }
        1 if !known_pages.is_empty() => {
            let p = known_pages[rng.range(known_pages.len())];
            let title = titles[rng.range(titles.len())].to_string();
            let _ = store.apply_ops(
                &[Op::RenamePage {
                    id: p,
                    title,
                    expected_version: None,
                }],
                &meta,
            );
        }
        2 if !known_pages.is_empty() => {
            let p = known_pages[rng.range(known_pages.len())];
            let _ = store.apply_ops(
                &[Op::DeletePage {
                    id: p,
                    expected_version: None,
                }],
                &meta,
            );
        }
        3 if !known_pages.is_empty() => {
            let p = known_pages[rng.range(known_pages.len())];
            let _ = store.apply_ops(&[Op::RestorePage { id: p }], &meta);
        }
        4 | 5 if !known_pages.is_empty() => {
            let p = known_pages[rng.range(known_pages.len())];
            let parent_id = if !known_blocks.is_empty() && rng.range(2) == 0 {
                let candidate = known_blocks[rng.range(known_blocks.len())];
                store
                    .get_block(candidate)
                    .ok()
                    .flatten()
                    .filter(|b| b.deleted_at.is_none() && b.page_id == p)
                    .map(|b| b.id)
            } else {
                None
            };
            let id = Id::new();
            let content = if rng.range(3) == 0 {
                let target_p = known_pages[rng.range(known_pages.len())];
                format!("link [[{target_p}]] #[[{target_p}]]")
            } else {
                format!("text-{}", rng.next_u64() % 1000)
            };
            if store
                .apply_ops(
                    &[Op::InsertBlock {
                        id,
                        page_id: p,
                        parent_id,
                        order_key: order_keys[rng.range(order_keys.len())].to_string(),
                        content,
                    }],
                    &meta,
                )
                .is_ok()
            {
                known_blocks.push(id);
            }
        }
        6 | 7 if !known_blocks.is_empty() => {
            let b = known_blocks[rng.range(known_blocks.len())];
            let burst = 1 + rng.range(3);
            for step in 0..burst {
                let _ = store.apply_ops(
                    &[Op::UpdateBlock {
                        id: b,
                        content: format!("edit-{actor}-{step}-{}", rng.next_u64() % 100),
                        expected_version: None,
                    }],
                    &meta,
                );
            }
        }
        8 if !known_blocks.is_empty() && !known_pages.is_empty() => {
            let b = known_blocks[rng.range(known_blocks.len())];
            let p = known_pages[rng.range(known_pages.len())];
            let parent_id = if rng.range(2) == 0 {
                let candidate = known_blocks[rng.range(known_blocks.len())];
                store
                    .get_block(candidate)
                    .ok()
                    .flatten()
                    .filter(|cand| cand.deleted_at.is_none() && cand.page_id == p)
                    .map(|cand| cand.id)
            } else {
                None
            };
            let _ = store.apply_ops(
                &[Op::MoveBlock {
                    id: b,
                    page_id: p,
                    parent_id,
                    order_key: order_keys[rng.range(order_keys.len())].to_string(),
                    expected_version: None,
                }],
                &meta,
            );
        }
        9 if !known_blocks.is_empty() => {
            let b = known_blocks[rng.range(known_blocks.len())];
            let _ = store.apply_ops(
                &[Op::DeleteBlock {
                    id: b,
                    expected_version: None,
                }],
                &meta,
            );
        }
        10 if !known_blocks.is_empty() => {
            let b = known_blocks[rng.range(known_blocks.len())];
            let _ = store.apply_ops(&[Op::RestoreBlock { id: b }], &meta);
        }
        11 if !known_blocks.is_empty() => {
            let b = known_blocks[rng.range(known_blocks.len())];
            let _ = store.apply_ops(
                &[Op::SetCollapsed {
                    id: b,
                    collapsed: rng.range(2) == 0,
                }],
                &meta,
            );
        }
        12 if !known_pages.is_empty() => {
            let p = known_pages[rng.range(known_pages.len())];
            let _ = store.apply_ops(
                &[Op::SetPageFavorite {
                    id: p,
                    favorite: rng.range(2) == 0,
                }],
                &meta,
            );
        }
        13 if !known_pages.is_empty() => {
            let p = known_pages[rng.range(known_pages.len())];
            let _ = store.apply_ops(
                &[Op::SetPageTracked {
                    id: p,
                    tracked: rng.range(2) == 0,
                }],
                &meta,
            );
        }
        14 if !known_pages.is_empty() => {
            let p = known_pages[rng.range(known_pages.len())];
            let _ = store.apply_ops(
                &[Op::SetPageDefaultTag {
                    id: p,
                    is_default: rng.range(2) == 0,
                }],
                &meta,
            );
        }
        15 if !known_pages.is_empty() => {
            let p = known_pages[rng.range(known_pages.len())];
            let _ = store.apply_ops(
                &[Op::SetPageDocumentMode {
                    id: p,
                    document_mode: rng.range(2) == 0,
                }],
                &meta,
            );
        }
        _ => {}
    }
}

fn run_seed(seed: u64) -> Result<()> {
    let mut rng = Rng::new(seed);
    let graph_id = Id::new();
    let mut replicas = [
        Store::open_in_memory()?,
        Store::open_in_memory()?,
        Store::open_in_memory()?,
    ];
    for r in &mut replicas {
        r.enable_sync(graph_id, Id::new())?;
    }
    let mut log = SimLog::new();
    let mut known_pages = Vec::new();
    let mut known_blocks = Vec::new();

    let seed_page = Id::new();
    let seed_block = Id::new();
    replicas[0].apply_ops(
        &[
            Op::CreatePage {
                id: seed_page,
                title: "Home".to_string(),
                journal_day: None,
                document_mode: false,
            },
            Op::InsertBlock {
                id: seed_block,
                page_id: seed_page,
                parent_id: None,
                order_key: "a0".to_string(),
                content: "root".to_string(),
            },
        ],
        &TxMeta::new(Origin::User, "a", "seed"),
    )?;
    known_pages.push(seed_page);
    known_blocks.push(seed_block);
    sync_replica(&mut replicas[0], &mut log, seed)?;
    sync_replica(&mut replicas[1], &mut log, seed)?;
    sync_replica(&mut replicas[2], &mut log, seed)?;

    let actors = ["a", "b", "c"];
    for _ in 0..24 {
        let idx = rng.range(3);
        let action = rng.range(10);
        if action < 7 {
            apply_random_op(
                &mut replicas[idx],
                &mut rng,
                &mut known_pages,
                &mut known_blocks,
                actors[idx],
            );
        } else if action == 7 {
            pull_only(&mut replicas[idx], &log, seed)?;
        } else {
            sync_replica(&mut replicas[idx], &mut log, seed)?;
        }
    }

    for _ in 0..2 {
        for r in &mut replicas {
            sync_replica(r, &mut log, seed)?;
        }
    }

    let c0 = replicas[0].canonical_state_bytes()?;
    let c1 = replicas[1].canonical_state_bytes()?;
    let c2 = replicas[2].canonical_state_bytes()?;
    assert_eq!(c0, c1, "seed={seed} replica 0 and 1 diverged");
    assert_eq!(c0, c2, "seed={seed} replica 0 and 2 diverged");
    for (idx, r) in replicas.iter().enumerate() {
        r.check_invariants()
            .unwrap_or_else(|e| panic!("seed={seed} replica {idx} invariant failed: {e}"));
    }
    Ok(())
}

#[test]
fn three_replica_simulation_converges_across_1000_seeds() -> Result<()> {
    for seed in 0..1000 {
        run_seed(seed)?;
    }
    Ok(())
}
