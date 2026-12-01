use std::env;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use anyhow::{Result, bail};
use pith_core::{Api, Id, Op, Origin, Store, SyncEntry, SyncTxnEntry, TxMeta, order};

const PAGE_COUNT: usize = 1_000;
const BLOCKS_PER_PAGE: usize = 100;
const TOTAL_BLOCKS: usize = PAGE_COUNT * BLOCKS_PER_PAGE;
const ITERATIONS: usize = 50;

const CAPTURE_BUDGET_MS: f64 = 16.0;
const SEARCH_BUDGET_MS: f64 = 30.0;
const BACKLINKS_BUDGET_MS: f64 = 10.0;
const SUMMARIES_BUDGET_MS: f64 = 50.0;
const EXPORT_BUDGET_SECS: f64 = 15.0;
const SYNC_APPLY_1000_BUDGET_MS: f64 = 120.0;
const SYNC_REBASE_500_BUDGET_MS: f64 = 150.0;
const SYNC_REBASE_5000_BUDGET_MS: f64 = 500.0;
const SYNC_SNAP_WRITE_BUDGET_MS: f64 = 400.0;
const SYNC_SNAP_LOAD_BUDGET_MS: f64 = 4_000.0;

const TOPICS: &[&str] = &[
    "architecture",
    "performance",
    "outliner",
    "sqlite",
    "sync",
    "android",
    "macos",
    "agents",
    "roadmap",
    "journal",
    "search",
    "backlinks",
    "parser",
    "benchmarks",
    "workflow",
    "design",
];

struct Stats {
    median_ms: f64,
    p95_ms: f64,
}

fn main() -> Result<()> {
    let check_budgets = env::args().any(|arg| arg == "--check");

    let db_path = env::temp_dir().join(format!("pith-bench-{}.db", Id::new()));
    let run_result = run_benchmarks(&db_path, check_budgets);
    for suffix in ["", "-wal", "-shm"] {
        let _ = std::fs::remove_file(format!("{}{suffix}", db_path.display()));
    }
    run_result
}

fn run_benchmarks(db_path: &std::path::Path, check_budgets: bool) -> Result<()> {
    let mut store = Store::open(db_path)?;

    let seed_start = Instant::now();
    let (hot_page_id, capture_page_id) = seed_graph(&mut store)?;
    let seed_elapsed = seed_start.elapsed();
    println!(
        "Seeded {} pages, {} blocks in {:.2}s",
        PAGE_COUNT,
        TOTAL_BLOCKS,
        seed_elapsed.as_secs_f64()
    );

    let capture = measure_stats(ITERATIONS, || -> Result<()> {
        let key = order::between(Some("V"), None)?;
        store.apply_ops(
            &[Op::InsertBlock {
                id: Id::new(),
                page_id: capture_page_id,
                parent_id: None,
                order_key: key,
                content: "TODO Capture note about [[Page 0]] #topic-0\npriority:: high".to_string(),
            }],
            &TxMeta::new(Origin::User, "me", "capture"),
        )?;
        Ok(())
    })?;

    let backlinks = measure_stats(ITERATIONS, || -> Result<()> {
        let hits = store.backlinks(hot_page_id)?;
        assert!(!hits.is_empty());
        Ok(())
    })?;

    let queries = [
        "architecture",
        "sqlite performance",
        "outliner search",
        "Page 0",
        "detail 500-42",
    ];
    let mut idx = 0usize;
    let search = measure_stats(ITERATIONS, || -> Result<()> {
        let q = queries[idx % queries.len()];
        idx += 1;
        let hits = store.search(q, 20)?;
        assert!(!hits.is_empty());
        Ok(())
    })?;

    let short_search = measure_stats(ITERATIONS, || -> Result<()> {
        let hits = store.search("pa", 20)?;
        assert!(!hits.is_empty());
        Ok(())
    })?;

    let api_search = {
        let api = Api::new(&mut store);
        let mut api_idx = 0usize;
        measure_stats(ITERATIONS, || -> Result<()> {
            let q = queries[api_idx % queries.len()];
            api_idx += 1;
            let hits = api.search(q, 20)?;
            assert!(!hits.is_empty());
            Ok(())
        })?
    };

    let summaries = measure_stats(ITERATIONS, || -> Result<()> {
        let all = store.list_page_summaries()?;
        assert!(all.len() >= PAGE_COUNT);
        Ok(())
    })?;

    let api_show = {
        let api = Api::new(&mut store);
        measure_stats(ITERATIONS, || -> Result<()> {
            let _ = api.show("Page 0", None)?;
            Ok(())
        })?
    };

    let export_dir = env::temp_dir().join(format!("pith-bench-export-{}", Id::new()));
    let export_start = Instant::now();
    let export_report = pith_md::export_markdown(&store, &export_dir)?;
    let export_elapsed = export_start.elapsed().as_secs_f64();
    let _ = std::fs::remove_dir_all(&export_dir);

    println!();
    println!("Results ({ITERATIONS} runs on {TOTAL_BLOCKS} blocks, trigram FTS5):");
    println!(
        "  capture (InsertBlock) : p50={:>6.2} ms  p95={:>6.2} ms  (budget < {CAPTURE_BUDGET_MS:.0} ms)",
        capture.median_ms, capture.p95_ms
    );
    println!(
        "  backlinks (hot page)  : p50={:>6.2} ms  p95={:>6.2} ms  (budget < {BACKLINKS_BUDGET_MS:.0} ms)",
        backlinks.median_ms, backlinks.p95_ms
    );
    println!(
        "  search                : p50={:>6.2} ms  p95={:>6.2} ms  (budget < {SEARCH_BUDGET_MS:.0} ms)",
        search.median_ms, search.p95_ms
    );
    println!(
        "  search (< 3 chars)    : p50={:>6.2} ms  p95={:>6.2} ms  (budget < {SEARCH_BUDGET_MS:.0} ms)",
        short_search.median_ms, short_search.p95_ms
    );
    println!(
        "  api.search (short id) : p50={:>6.2} ms  p95={:>6.2} ms  (budget < {SEARCH_BUDGET_MS:.0} ms)",
        api_search.median_ms, api_search.p95_ms
    );
    println!(
        "  api.show (100 blocks) : p50={:>6.2} ms  p95={:>6.2} ms",
        api_show.median_ms, api_show.p95_ms
    );
    println!(
        "  page summaries (all)  : p50={:>6.2} ms  p95={:>6.2} ms  (budget < {SUMMARIES_BUDGET_MS:.0} ms)",
        summaries.median_ms, summaries.p95_ms
    );
    println!(
        "  markdown export       : {:>6.2} s ({} files, {} blocks)  (budget < {EXPORT_BUDGET_SECS:.0} s)",
        export_elapsed, export_report.files_written, export_report.blocks_exported
    );

    let sync_metrics = run_sync_benchmarks(db_path, capture_page_id)?;

    println!();
    println!("Sync benchmarks (100k-block base graph):");
    println!(
        "  apply 1,000 remote txns (idle)       : {:>7.2} ms ({:.3} ms/txn)  (budget < {SYNC_APPLY_1000_BUDGET_MS:.0} ms)",
        sync_metrics.apply_1000_ms,
        sync_metrics.apply_1000_ms / 1000.0
    );
    println!(
        "  rebase 50 pending over 500 remote    : {:>7.2} ms (write lock)  (budget < {SYNC_REBASE_500_BUDGET_MS:.0} ms)",
        sync_metrics.rebase_50_over_500_ms
    );
    println!(
        "  rebase 50 pending over 5,000 remote  : {:>7.2} ms (write lock)  (budget < {SYNC_REBASE_5000_BUDGET_MS:.0} ms)",
        sync_metrics.rebase_50_over_5000_ms
    );
    println!(
        "  snapshot 150k blocks write           : {:>7.2} ms (raw {:.2} MiB, zstd {:.2} MiB)  (budget < {SYNC_SNAP_WRITE_BUDGET_MS:.0} ms)",
        sync_metrics.snap_150k_write_ms,
        sync_metrics.snap_150k_raw_mib,
        sync_metrics.snap_150k_zstd_mib
    );
    println!(
        "  snapshot 150k blocks load            : {:>7.2} ms  (budget < {SYNC_SNAP_LOAD_BUDGET_MS:.0} ms)",
        sync_metrics.snap_150k_load_ms
    );
    println!(
        "  keystroke save during 5k paged pull  : {:>7.2} ms  (budget < {CAPTURE_BUDGET_MS:.0} ms)",
        sync_metrics.keystroke_during_pull_ms
    );

    if check_budgets {
        if sync_metrics.apply_1000_ms >= SYNC_APPLY_1000_BUDGET_MS {
            bail!(
                "apply 1,000 remote txns exceeded budget: {:.2} ms >= {SYNC_APPLY_1000_BUDGET_MS:.0} ms",
                sync_metrics.apply_1000_ms
            );
        }
        if sync_metrics.rebase_50_over_500_ms >= SYNC_REBASE_500_BUDGET_MS {
            bail!(
                "rebase 50 over 500 remote exceeded budget: {:.2} ms >= {SYNC_REBASE_500_BUDGET_MS:.0} ms",
                sync_metrics.rebase_50_over_500_ms
            );
        }
        if sync_metrics.rebase_50_over_5000_ms >= SYNC_REBASE_5000_BUDGET_MS {
            bail!(
                "rebase 50 over 5,000 remote exceeded budget: {:.2} ms >= {SYNC_REBASE_5000_BUDGET_MS:.0} ms",
                sync_metrics.rebase_50_over_5000_ms
            );
        }
        if sync_metrics.snap_150k_write_ms >= SYNC_SNAP_WRITE_BUDGET_MS {
            bail!(
                "snapshot 150k write exceeded budget: {:.2} ms >= {SYNC_SNAP_WRITE_BUDGET_MS:.0} ms",
                sync_metrics.snap_150k_write_ms
            );
        }
        if sync_metrics.snap_150k_load_ms >= SYNC_SNAP_LOAD_BUDGET_MS {
            bail!(
                "snapshot 150k load exceeded budget: {:.2} ms >= {SYNC_SNAP_LOAD_BUDGET_MS:.0} ms",
                sync_metrics.snap_150k_load_ms
            );
        }
        if sync_metrics.keystroke_during_pull_ms >= CAPTURE_BUDGET_MS {
            bail!(
                "keystroke save during pull exceeded budget: {:.2} ms >= {CAPTURE_BUDGET_MS:.0} ms",
                sync_metrics.keystroke_during_pull_ms
            );
        }
        if capture.p95_ms >= CAPTURE_BUDGET_MS {
            bail!(
                "capture p95 exceeded budget: {:.2} ms >= {CAPTURE_BUDGET_MS:.0} ms",
                capture.p95_ms
            );
        }
        if backlinks.p95_ms >= BACKLINKS_BUDGET_MS {
            bail!(
                "backlinks p95 exceeded budget: {:.2} ms >= {BACKLINKS_BUDGET_MS:.0} ms",
                backlinks.p95_ms
            );
        }
        if search.p95_ms >= SEARCH_BUDGET_MS {
            bail!(
                "search p95 exceeded budget: {:.2} ms >= {SEARCH_BUDGET_MS:.0} ms",
                search.p95_ms
            );
        }
        if short_search.p95_ms >= SEARCH_BUDGET_MS {
            bail!(
                "short search p95 exceeded budget: {:.2} ms >= {SEARCH_BUDGET_MS:.0} ms",
                short_search.p95_ms
            );
        }
        if summaries.p95_ms >= SUMMARIES_BUDGET_MS {
            bail!(
                "page summaries p95 exceeded budget: {:.2} ms >= {SUMMARIES_BUDGET_MS:.0} ms",
                summaries.p95_ms
            );
        }
        if api_search.p95_ms >= SEARCH_BUDGET_MS {
            bail!(
                "api.search p95 exceeded budget: {:.2} ms >= {SEARCH_BUDGET_MS:.0} ms",
                api_search.p95_ms
            );
        }
        if export_elapsed >= EXPORT_BUDGET_SECS {
            bail!(
                "markdown export exceeded budget: {:.2} s >= {EXPORT_BUDGET_SECS:.0} s",
                export_elapsed
            );
        }
    }

    Ok(())
}

fn seed_graph(store: &mut Store) -> Result<(Id, Id)> {
    let import_meta = TxMeta::new(Origin::Import, "bench", "seed 100k");
    let mut page_ids = Vec::with_capacity(PAGE_COUNT);

    let mut page_ops = Vec::with_capacity(PAGE_COUNT);
    for p in 0..PAGE_COUNT {
        let id = Id::new();
        page_ids.push(id);
        page_ops.push(Op::CreatePage {
            id,
            title: format!("Page {p}"),
            journal_day: None,
            document_mode: false,
        });
    }
    store.apply_ops(&page_ops, &import_meta)?;

    let mut order_keys = Vec::with_capacity(BLOCKS_PER_PAGE);
    let mut prev: Option<String> = None;
    for _ in 0..BLOCKS_PER_PAGE {
        let next = order::between(prev.as_deref(), None)?;
        order_keys.push(next.clone());
        prev = Some(next);
    }

    let hot_page_id = page_ids[0];
    let batch_pages = 25;

    for chunk_start in (0..PAGE_COUNT).step_by(batch_pages) {
        let chunk_end = (chunk_start + batch_pages).min(PAGE_COUNT);
        let mut ops = Vec::with_capacity((chunk_end - chunk_start) * BLOCKS_PER_PAGE);

        for (offset, &page_id) in page_ids[chunk_start..chunk_end].iter().enumerate() {
            let p = chunk_start + offset;
            let mut root_id = None;
            for (b, order_key) in order_keys.iter().enumerate() {
                let block_id = Id::new();
                let parent_id = if b % 5 == 0 {
                    root_id = Some(block_id);
                    None
                } else {
                    root_id
                };
                let topic_a = TOPICS[(p + b) % TOPICS.len()];
                let topic_b = TOPICS[(p * 3 + b * 7) % TOPICS.len()];
                let linked_page = page_ids[(p + b) % PAGE_COUNT];
                let content = if b == 0 && p % 5 == 0 {
                    format!(
                        "TODO Review [[{hot_page_id}]] {topic_a} and {topic_b} item {p}-{b}\nstatus:: open"
                    )
                } else {
                    format!(
                        "Notes on {topic_a} with [[{linked_page}]] and {topic_b} detail {p}-{b}"
                    )
                };
                ops.push(Op::InsertBlock {
                    id: block_id,
                    page_id,
                    parent_id,
                    order_key: order_key.clone(),
                    content,
                });
            }
        }
        store.apply_ops(&ops, &import_meta)?;
    }

    Ok((hot_page_id, page_ids[PAGE_COUNT - 1]))
}

fn measure_stats<F>(iterations: usize, mut f: F) -> Result<Stats>
where
    F: FnMut() -> Result<()>,
{
    for _ in 0..3 {
        f()?;
    }
    let mut samples: Vec<Duration> = Vec::with_capacity(iterations);
    for _ in 0..iterations {
        let start = Instant::now();
        f()?;
        samples.push(start.elapsed());
    }
    samples.sort();
    let median = samples[samples.len() / 2];
    let p95_idx = ((samples.len() * 95) / 100).min(samples.len() - 1);
    let p95 = samples[p95_idx];
    Ok(Stats {
        median_ms: median.as_secs_f64() * 1000.0,
        p95_ms: p95.as_secs_f64() * 1000.0,
    })
}

struct SyncBenchMetrics {
    apply_1000_ms: f64,
    rebase_50_over_500_ms: f64,
    rebase_50_over_5000_ms: f64,
    snap_150k_write_ms: f64,
    snap_150k_load_ms: f64,
    snap_150k_raw_mib: f64,
    snap_150k_zstd_mib: f64,
    keystroke_during_pull_ms: f64,
}

fn make_remote_entries(
    start_seq: i64,
    count: usize,
    page_id: Id,
    remote_device: Id,
    prefix: &str,
) -> Vec<(i64, SyncEntry)> {
    let mut out = Vec::with_capacity(count);
    for i in 0..count {
        let seq = start_seq + (i as i64) + 1;
        out.push((
            seq,
            SyncEntry::Txn(SyncTxnEntry {
                id: Id::new(),
                device_id: remote_device,
                ts: 1_764_547_200_000 + seq,
                origin: Origin::User,
                actor: "remote".to_string(),
                session: None,
                summary: "bench remote".to_string(),
                undoes: None,
                undo_group: None,
                ops: vec![Op::InsertBlock {
                    id: Id::new(),
                    page_id,
                    parent_id: None,
                    order_key: format!("z{seq:08}"),
                    content: format!("{prefix} block {seq} about sqlite sync performance"),
                }],
            }),
        ));
    }
    out
}

fn run_sync_benchmarks(base_db: &std::path::Path, target_page: Id) -> Result<SyncBenchMetrics> {
    let graph_id = Id::new();
    let local_dev = Id::new();
    let remote_dev = Id::new();

    let mut store = Store::open(base_db)?;
    store.enable_sync(graph_id, local_dev)?;
    let mut seq = 0i64;

    let batch_1000 = make_remote_entries(seq, 1_000, target_page, remote_dev, "idle");
    let t0 = Instant::now();
    store.apply_remote(seq, &batch_1000, [1u8; 32])?;
    let apply_1000_ms = t0.elapsed().as_secs_f64() * 1000.0;
    seq += 1_000;

    for i in 0..50 {
        store.apply_ops(
            &[Op::InsertBlock {
                id: Id::new(),
                page_id: target_page,
                parent_id: None,
                order_key: format!("p1{i:04}"),
                content: format!("pending local edit {i}"),
            }],
            &TxMeta::new(Origin::User, "me", "pending"),
        )?;
    }
    let remote_500 = make_remote_entries(seq, 500, target_page, remote_dev, "reb500");
    let t1 = Instant::now();
    store.apply_remote(seq, &remote_500, [2u8; 32])?;
    let rebase_50_over_500_ms = t1.elapsed().as_secs_f64() * 1000.0;
    seq += 500;

    let own_50 = store.pending_entries(100)?;
    let own_50_seq: Vec<(i64, SyncEntry)> = own_50
        .into_iter()
        .enumerate()
        .map(|(i, e)| (seq + (i as i64) + 1, e))
        .collect();
    store.apply_remote(seq, &own_50_seq, [3u8; 32])?;
    seq += own_50_seq.len() as i64;

    for i in 0..50 {
        store.apply_ops(
            &[Op::InsertBlock {
                id: Id::new(),
                page_id: target_page,
                parent_id: None,
                order_key: format!("p2{i:04}"),
                content: format!("pending local edit 5k {i}"),
            }],
            &TxMeta::new(Origin::User, "me", "pending 5k"),
        )?;
    }
    let remote_5000 = make_remote_entries(seq, 5_000, target_page, remote_dev, "reb5k");
    let t2 = Instant::now();
    store.apply_remote(seq, &remote_5000, [4u8; 32])?;
    let rebase_50_over_5000_ms = t2.elapsed().as_secs_f64() * 1000.0;
    seq += 5_000;

    let own_50_b = store.pending_entries(100)?;
    let own_50_b_seq: Vec<(i64, SyncEntry)> = own_50_b
        .into_iter()
        .enumerate()
        .map(|(i, e)| (seq + (i as i64) + 1, e))
        .collect();
    store.apply_remote(seq, &own_50_b_seq, [5u8; 32])?;
    seq += own_50_b_seq.len() as i64;

    let paged_5000 = make_remote_entries(seq, 5_000, target_page, remote_dev, "paged");
    let pull_started = Arc::new(AtomicBool::new(false));
    let pull_started_clone = Arc::clone(&pull_started);
    let db_clone = base_db.to_path_buf();
    let writer_handle = std::thread::spawn(move || -> Result<f64> {
        let mut conn_b = Store::open(&db_clone)?;
        while !pull_started_clone.load(Ordering::Acquire) {
            std::thread::yield_now();
        }
        let start = Instant::now();
        conn_b.apply_ops(
            &[Op::InsertBlock {
                id: Id::new(),
                page_id: target_page,
                parent_id: None,
                order_key: "k000001".to_string(),
                content: "keystroke save mid pull".to_string(),
            }],
            &TxMeta::new(Origin::User, "me", "keystroke"),
        )?;
        Ok(start.elapsed().as_secs_f64() * 1000.0)
    });

    for (chunk_idx, chunk) in paged_5000.chunks(50).enumerate() {
        if chunk_idx == 2 {
            pull_started.store(true, Ordering::Release);
        }
        let after = chunk[0].0 - 1;
        store.apply_remote(after, chunk, [6u8; 32])?;
        seq = chunk[chunk.len() - 1].0;
        std::thread::yield_now();
    }
    pull_started.store(true, Ordering::Release);
    let keystroke_during_pull_ms = writer_handle
        .join()
        .map_err(|_| anyhow::anyhow!("keystroke thread panicked"))??;

    let own_keys = store.pending_entries(10_000)?;
    if !own_keys.is_empty() {
        let own_keys_seq: Vec<(i64, SyncEntry)> = own_keys
            .into_iter()
            .enumerate()
            .map(|(i, e)| (seq + (i as i64) + 1, e))
            .collect();
        store.apply_remote(seq, &own_keys_seq, [7u8; 32])?;
        seq += own_keys_seq.len() as i64;
    }

    let snap_db = env::temp_dir().join(format!("pith-bench-snap150k-{}.db", Id::new()));
    let snap_loaded_db = env::temp_dir().join(format!("pith-bench-snapload-{}.db", Id::new()));
    let snap_result = (|| -> Result<(f64, f64, f64, f64)> {
        let mut s150 = Store::open(&snap_db)?;
        let import_meta = TxMeta::new(Origin::Import, "bench", "seed 150k");
        let p_id = Id::new();
        s150.apply_ops(
            &[Op::CreatePage {
                id: p_id,
                title: "Snap150k".to_string(),
                journal_day: None,
                document_mode: false,
            }],
            &import_meta,
        )?;
        for chunk in 0..60 {
            let mut ops = Vec::with_capacity(2_500);
            for i in 0..2_500 {
                let n = chunk * 2_500 + i;
                ops.push(Op::InsertBlock {
                    id: Id::new(),
                    page_id: p_id,
                    parent_id: None,
                    order_key: format!("s{n:07}"),
                    content: format!("Snapshot block {n} about architecture sqlite sync"),
                });
            }
            s150.apply_ops(&ops, &import_meta)?;
        }
        s150.enable_sync(Id::new(), Id::new())?;

        let mut raw = Vec::new();
        let tw = Instant::now();
        s150.write_snapshot(&mut raw)?;
        let snap_write_ms = tw.elapsed().as_secs_f64() * 1000.0;
        let compressed = zstd::encode_all(raw.as_slice(), 3)?;

        let mut dst = Store::open(&snap_loaded_db)?;
        let tl = Instant::now();
        dst.load_snapshot(raw.as_slice(), Id::new())?;
        let snap_load_ms = tl.elapsed().as_secs_f64() * 1000.0;

        Ok((
            snap_write_ms,
            snap_load_ms,
            (raw.len() as f64) / (1024.0 * 1024.0),
            (compressed.len() as f64) / (1024.0 * 1024.0),
        ))
    })();
    for path in [&snap_db, &snap_loaded_db] {
        for suffix in ["", "-wal", "-shm"] {
            let _ = std::fs::remove_file(format!("{}{suffix}", path.display()));
        }
    }
    let (snap_150k_write_ms, snap_150k_load_ms, snap_150k_raw_mib, snap_150k_zstd_mib) =
        snap_result?;
    let _ = seq;

    Ok(SyncBenchMetrics {
        apply_1000_ms,
        rebase_50_over_500_ms,
        rebase_50_over_5000_ms,
        snap_150k_write_ms,
        snap_150k_load_ms,
        snap_150k_raw_mib,
        snap_150k_zstd_mib,
        keystroke_during_pull_ms,
    })
}
