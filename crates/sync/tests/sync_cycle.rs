use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use anyhow::Result;
use pith_core::{Id, Op, Origin, Store, TxMeta};
use pith_sync::crypto::{
    ENVELOPE_VERSION, GraphKey, checkpoint_mac, decrypt_raw, derive_keys, encode_hex,
    encrypt_raw_with_nonce,
};
use pith_sync::{
    BackoffState, Clock, MemoryServer, SnapshotUploadResponse, SyncConfig, SyncError, SyncOutcome,
    SystemClock, Transport, TransportError, cycle, init_sync, join_sync,
};
use rusqlite::{Connection, params};

fn meta(summary: &str) -> TxMeta {
    TxMeta::new(Origin::User, "me", summary)
}

#[derive(Clone)]
struct FakeClock {
    now_ms: Arc<AtomicU64>,
    sleeps: Arc<Mutex<Vec<u64>>>,
}

impl FakeClock {
    fn new(start_ms: u64) -> Self {
        Self {
            now_ms: Arc::new(AtomicU64::new(start_ms)),
            sleeps: Arc::new(Mutex::new(Vec::new())),
        }
    }

    fn advance(&self, delta_ms: u64) {
        self.now_ms.fetch_add(delta_ms, Ordering::SeqCst);
    }

    fn sleeps_ms(&self) -> Vec<u64> {
        self.sleeps.lock().expect("lock").clone()
    }
}

impl Clock for FakeClock {
    fn now_ms(&self) -> u64 {
        self.now_ms.load(Ordering::SeqCst)
    }

    fn sleep(&self, duration: Duration) {
        let ms = duration.as_millis() as u64;
        self.sleeps.lock().expect("lock").push(ms);
        self.advance(ms);
    }
}

#[test]
fn crypto_matches_independent_hkdf_hmac_and_xchacha20_vectors() -> Result<()> {
    let mut raw_key = [0u8; 32];
    for (i, slot) in raw_key.iter_mut().enumerate() {
        *slot = (i + 1) as u8;
    }
    let key = GraphKey::from_bytes(raw_key);
    let encoded_key = key.to_grouped_base32();
    assert_eq!(GraphKey::from_grouped_base32(&encoded_key)?, key);

    let graph_id = Id::from_bytes([
        0x01, 0x94, 0xb4, 0xd2, 0x00, 0x00, 0x70, 0x00, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x01,
    ]);
    let derived = derive_keys(&key, graph_id)?;
    assert_eq!(
        encode_hex(&derived.enc_key),
        "0401e5c3b65878e46b636537358a8882dd9acf8b39cae0d994f81b60e21e1af2"
    );
    assert_eq!(
        encode_hex(&derived.mac_key),
        "dcdeb5c52a66b18c500ab5ed9708e7c1b22668f3c8824beaed02b865517f37f7"
    );

    let cp_mac = checkpoint_mac(&derived.mac_key, graph_id, 42, b"canonical-bytes")?;
    assert_eq!(
        encode_hex(&cp_mac),
        "8e6672f4d5b78dc83e04fa604d0c41ce8209fbe4b9171df41d79b4c1edf4f1c1"
    );
    let cp_mac_other_seq = checkpoint_mac(&derived.mac_key, graph_id, 43, b"canonical-bytes")?;
    assert_ne!(cp_mac, cp_mac_other_seq);

    let rfc_key: [u8; 32] = [
        0x80, 0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8a, 0x8b, 0x8c, 0x8d, 0x8e,
        0x8f, 0x90, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0x9b, 0x9c, 0x9d,
        0x9e, 0x9f,
    ];
    let rfc_nonce: [u8; 24] = [
        0x40, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x4b, 0x4c, 0x4d, 0x4e,
        0x4f, 0x50, 0x51, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57,
    ];
    let rfc_aad: [u8; 12] = [
        0x50, 0x51, 0x52, 0x53, 0xc0, 0xc1, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7,
    ];
    let rfc_plaintext =
        b"Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.";
    let body = encrypt_raw_with_nonce(&rfc_key, &rfc_nonce, &rfc_aad, rfc_plaintext)?;
    assert_eq!(body[0], ENVELOPE_VERSION);
    assert_eq!(&body[1..25], &rfc_nonce);
    let expected_ct_and_tag = concat!(
        "bd6d179d3e83d43b9576579493c0e939572a1700252bfaccbed2902c21396cbb",
        "731c7f1b0b4aa6440bf3a82f4eda7e39ae64c6708c54c216cb96b72e1213b452",
        "2f8c9ba40db5d945b11b69b982c1bb9e3f3fac2bc369488f76b2383565d3fff9",
        "21f9664c97637da9768812f615c68b13b52ec0875924c1c7987947deafd8780acf49"
    );
    assert_eq!(encode_hex(&body[25..]), expected_ct_and_tag);
    assert_eq!(
        decrypt_raw(&rfc_key, &rfc_aad, &body)?,
        rfc_plaintext.to_vec()
    );

    let mut bad_ver = body.clone();
    bad_ver[0] = 0x02;
    assert!(matches!(
        decrypt_raw(&rfc_key, &rfc_aad, &bad_ver),
        Err(SyncError::FormatTooNew(2))
    ));
    Ok(())
}

#[test]
fn tamper_reorder_drop_and_lost_push_response_behave_as_specified() -> Result<()> {
    let server = MemoryServer::new();
    let key = GraphKey::generate();
    let graph_id = Id::new();
    let config = SyncConfig::default();
    let clock = SystemClock;

    let mut a = Store::open_in_memory()?;
    let mut b = Store::open_in_memory()?;
    init_sync(&mut a, &server, &key, graph_id, Id::new())?;
    join_sync(&mut b, &server, &key, graph_id, Id::new())?;

    let p = Id::new();
    a.apply_ops(
        &[Op::CreatePage {
            id: p,
            title: "One".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &meta("p1"),
    )?;
    a.apply_ops(
        &[Op::InsertBlock {
            id: Id::new(),
            page_id: p,
            parent_id: None,
            order_key: "a0".to_string(),
            content: "hello".to_string(),
        }],
        &meta("b1"),
    )?;

    server.lose_next_push_response();
    let mut backoff_a = BackoffState::new();
    let lost = cycle(&mut a, &server, &key, &config, &clock, &mut backoff_a)?;
    assert!(matches!(lost, SyncOutcome::Offline(_)));

    let mut fresh_backoff = BackoffState::new();
    let recovered = cycle(&mut a, &server, &key, &config, &clock, &mut fresh_backoff)?;
    assert!(matches!(recovered, SyncOutcome::Synced { .. }));
    assert!(!a.has_pending_entries()?);
    assert_eq!(server.head(graph_id), 2);

    let server_flip = MemoryServer::new();
    let mut a2 = Store::open_in_memory()?;
    init_sync(&mut a2, &server_flip, &key, graph_id, Id::new())?;
    let mut c_flip = Store::open_in_memory()?;
    join_sync(&mut c_flip, &server_flip, &key, graph_id, Id::new())?;

    for i in 1..=3 {
        a2.apply_ops(
            &[Op::CreatePage {
                id: Id::new(),
                title: format!("P{i}"),
                journal_day: None,
                document_mode: false,
            }],
            &meta("p"),
        )?;
    }
    cycle(
        &mut a2,
        &server_flip,
        &key,
        &config,
        &clock,
        &mut BackoffState::new(),
    )?;

    server_flip.corrupt_entry_byte(graph_id, 2, 30);
    assert_eq!(
        cycle(
            &mut c_flip,
            &server_flip,
            &key,
            &config,
            &clock,
            &mut BackoffState::new()
        )?,
        SyncOutcome::LogTampered
    );

    let server_swap = MemoryServer::new();
    let mut a3 = Store::open_in_memory()?;
    init_sync(&mut a3, &server_swap, &key, graph_id, Id::new())?;
    let mut b3 = Store::open_in_memory()?;
    join_sync(&mut b3, &server_swap, &key, graph_id, Id::new())?;
    for i in 1..=2 {
        a3.apply_ops(
            &[Op::CreatePage {
                id: Id::new(),
                title: format!("S{i}"),
                journal_day: None,
                document_mode: false,
            }],
            &meta("s"),
        )?;
    }
    cycle(
        &mut a3,
        &server_swap,
        &key,
        &config,
        &clock,
        &mut BackoffState::new(),
    )?;
    server_swap.swap_entries(graph_id, 1, 2);
    assert_eq!(
        cycle(
            &mut b3,
            &server_swap,
            &key,
            &config,
            &clock,
            &mut BackoffState::new()
        )?,
        SyncOutcome::LogTampered
    );

    let server_drop = MemoryServer::new();
    let mut a4 = Store::open_in_memory()?;
    init_sync(&mut a4, &server_drop, &key, graph_id, Id::new())?;
    let mut b4 = Store::open_in_memory()?;
    join_sync(&mut b4, &server_drop, &key, graph_id, Id::new())?;
    for i in 1..=2 {
        a4.apply_ops(
            &[Op::CreatePage {
                id: Id::new(),
                title: format!("D{i}"),
                journal_day: None,
                document_mode: false,
            }],
            &meta("d"),
        )?;
    }
    cycle(
        &mut a4,
        &server_drop,
        &key,
        &config,
        &clock,
        &mut BackoffState::new(),
    )?;
    server_drop.drop_entry(graph_id, 1);
    assert_eq!(
        cycle(
            &mut b4,
            &server_drop,
            &key,
            &config,
            &clock,
            &mut BackoffState::new()
        )?,
        SyncOutcome::LogTampered
    );

    Ok(())
}

#[test]
fn batched_pushes_byte_limits_concurrent_push_between_batches_and_single_rebase() -> Result<()> {
    let server = MemoryServer::new();
    let key = GraphKey::generate();
    let graph_id = Id::new();
    let clock = SystemClock;
    let config = SyncConfig::default();

    let mut a = Store::open_in_memory()?;
    let mut b = Store::open_in_memory()?;
    init_sync(&mut a, &server, &key, graph_id, Id::new())?;
    join_sync(&mut b, &server, &key, graph_id, Id::new())?;

    let p = Id::new();
    a.apply_ops(
        &[Op::CreatePage {
            id: p,
            title: "Bulk".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &meta("p"),
    )?;
    for i in 0..1199 {
        a.apply_ops(
            &[Op::InsertBlock {
                id: Id::new(),
                page_id: p,
                parent_id: None,
                order_key: format!("a{i:04}"),
                content: format!("item {i}"),
            }],
            &meta("ins"),
        )?;
    }
    assert_eq!(a.pending_entries(2000)?.len(), 1200);
    let out = cycle(
        &mut a,
        &server,
        &key,
        &config,
        &clock,
        &mut BackoffState::new(),
    )?;
    assert!(matches!(out, SyncOutcome::Synced { pushed: 1200, .. }));
    assert_eq!(server.push_count(), 3);

    let b_cfg = SyncConfig {
        pull_page_limit: 400,
        ..SyncConfig::default()
    };
    b.apply_ops(
        &[Op::CreatePage {
            id: Id::new(),
            title: "LocalB".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &meta("local b"),
    )?;
    let b_out = cycle(
        &mut b,
        &server,
        &key,
        &b_cfg,
        &clock,
        &mut BackoffState::new(),
    )?;
    assert!(matches!(
        b_out,
        SyncOutcome::Synced {
            pulled: 1200,
            pushed: 1,
            rebase_count: 1,
            ..
        }
    ));

    let server_bytes = MemoryServer::new();
    server_bytes.set_max_post_body_bytes(4 * 1024 * 1024);
    let mut big = Store::open_in_memory()?;
    init_sync(&mut big, &server_bytes, &key, graph_id, Id::new())?;
    let p_big = Id::new();
    big.apply_ops(
        &[Op::CreatePage {
            id: p_big,
            title: "Big".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &meta("big"),
    )?;
    let payload = "x".repeat(500_000);
    for i in 0..18 {
        big.apply_ops(
            &[Op::InsertBlock {
                id: Id::new(),
                page_id: p_big,
                parent_id: None,
                order_key: format!("b{i:02}"),
                content: payload.clone(),
            }],
            &meta("big block"),
        )?;
    }
    let big_out = cycle(
        &mut big,
        &server_bytes,
        &key,
        &config,
        &clock,
        &mut BackoffState::new(),
    )?;
    assert!(matches!(big_out, SyncOutcome::Synced { pushed: 19, .. }));
    assert!(server_bytes.push_count() >= 3);

    let server_mid = MemoryServer::new();
    let mut x = Store::open_in_memory()?;
    let mut y = Store::open_in_memory()?;
    init_sync(&mut x, &server_mid, &key, graph_id, Id::new())?;
    join_sync(&mut y, &server_mid, &key, graph_id, Id::new())?;
    let px = Id::new();
    x.apply_ops(
        &[Op::CreatePage {
            id: px,
            title: "Mid".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &meta("px"),
    )?;
    for i in 0..5 {
        x.apply_ops(
            &[Op::InsertBlock {
                id: Id::new(),
                page_id: px,
                parent_id: None,
                order_key: format!("k{i}"),
                content: format!("x{i}"),
            }],
            &meta("x"),
        )?;
    }

    let y_store = Arc::new(Mutex::new(y));
    let y_hook_store = Arc::clone(&y_store);
    let hook_server = server_mid.clone();
    let hook_key = key.clone();
    server_mid.set_after_push_hook(Box::new(move |_| {
        let mut y_guard = y_hook_store.lock().expect("y lock");
        y_guard
            .apply_ops(
                &[Op::CreatePage {
                    id: Id::new(),
                    title: "Interloper".to_string(),
                    journal_day: None,
                    document_mode: false,
                }],
                &meta("y"),
            )
            .expect("y write");
        let _ = cycle(
            &mut y_guard,
            &hook_server,
            &hook_key,
            &SyncConfig::default(),
            &SystemClock,
            &mut BackoffState::new(),
        );
    }));

    let small_batch_cfg = SyncConfig {
        push_max_entries: 2,
        ..SyncConfig::default()
    };
    let x_out = cycle(
        &mut x,
        &server_mid,
        &key,
        &small_batch_cfg,
        &clock,
        &mut BackoffState::new(),
    )?;
    assert!(matches!(x_out, SyncOutcome::Synced { .. }));
    let mut y_final = y_store.lock().expect("y lock");
    cycle(
        &mut y_final,
        &server_mid,
        &key,
        &config,
        &clock,
        &mut BackoffState::new(),
    )?;
    assert_eq!(x.canonical_state_bytes()?, y_final.canonical_state_bytes()?);
    Ok(())
}

#[test]
fn refusals_backoff_rate_limit_snapshot_refresh_and_concurrent_cycles() -> Result<()> {
    let server = MemoryServer::new();
    let key = GraphKey::generate();
    let graph_id = Id::new();
    let clock = FakeClock::new(10_000);
    let config = SyncConfig {
        snapshot_every: 3,
        ..SyncConfig::default()
    };

    let mut a = Store::open_in_memory()?;
    let mut b = Store::open_in_memory()?;
    init_sync(&mut a, &server, &key, graph_id, Id::new())?;
    join_sync(&mut b, &server, &key, graph_id, Id::new())?;

    for i in 0..3 {
        a.apply_ops(
            &[Op::CreatePage {
                id: Id::new(),
                title: format!("Snap{i}"),
                journal_day: None,
                document_mode: false,
            }],
            &meta("snap"),
        )?;
    }

    let mut backoff = BackoffState::new();
    server.fail_next_get(TransportError::ServerError(503));
    assert!(matches!(
        cycle(&mut a, &server, &key, &config, &clock, &mut backoff)?,
        SyncOutcome::Offline(_)
    ));
    let retry_at = backoff.next_allowed_ms();
    assert!(retry_at >= 11_000);
    assert_eq!(
        cycle(&mut a, &server, &key, &config, &clock, &mut backoff)?,
        SyncOutcome::BackedOff {
            retry_at_ms: retry_at
        }
    );

    clock.advance(retry_at - clock.now_ms());
    server.fail_next_get(TransportError::RateLimited {
        retry_after_secs: 5,
    });
    let ok = cycle(&mut a, &server, &key, &config, &clock, &mut backoff)?;
    assert_eq!(clock.sleeps_ms(), vec![5_000]);
    assert!(matches!(
        ok,
        SyncOutcome::Synced {
            pushed: 3,
            snapshot_uploaded: true,
            ..
        }
    ));
    assert_eq!(backoff.next_allowed_ms(), 0);

    let mut c = Store::open_in_memory()?;
    let c_state = join_sync(&mut c, &server, &key, graph_id, Id::new())?;
    assert_eq!(c_state.pulled_seq, 3);
    assert_eq!(a.canonical_state_bytes()?, c.canonical_state_bytes()?);

    assert_eq!(
        server.put_snapshot(graph_id, 3, b"ignored")?,
        SnapshotUploadResponse::AlreadyNewer { snapshot_seq: 3 }
    );

    b.apply_ops(
        &[Op::CreatePage {
            id: Id::new(),
            title: "PendingB".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &meta("pending b"),
    )?;
    server.fail_next_post(TransportError::QuotaExceeded);
    assert_eq!(
        cycle(
            &mut b,
            &server,
            &key,
            &config,
            &clock,
            &mut BackoffState::new()
        )?,
        SyncOutcome::QuotaExceeded
    );
    assert_eq!(b.sync_state()?.expect("state").pulled_seq, 3);
    assert!(b.has_pending_entries()?);

    for (err, expected) in [
        (TransportError::Unauthorized, SyncOutcome::Unauthorized),
        (TransportError::Forbidden, SyncOutcome::Forbidden),
        (TransportError::LogPruned, SyncOutcome::LogPruned),
        (TransportError::TooLarge, SyncOutcome::TooLarge),
        (TransportError::Refused(418), SyncOutcome::Refused(418)),
    ] {
        server.fail_next_get(err);
        assert_eq!(
            cycle(
                &mut b,
                &server,
                &key,
                &config,
                &clock,
                &mut BackoffState::new()
            )?,
            expected
        );
        assert!(b.has_pending_entries()?);
    }

    let path = std::env::temp_dir().join(format!("pith-sync-concurrent-{}.db", Id::new()));
    let conc = (|| -> Result<()> {
        let mut s1 = Store::open(&path)?;
        init_sync(&mut s1, &server, &key, Id::new(), Id::new())?;
        let g2 = s1.sync_state()?.expect("state").graph_id;
        for i in 0..10 {
            s1.apply_ops(
                &[Op::CreatePage {
                    id: Id::new(),
                    title: format!("Conc{i}"),
                    journal_day: None,
                    document_mode: false,
                }],
                &meta("conc"),
            )?;
        }
        let path_clone = path.clone();
        let server_clone = server.clone();
        let key_clone = key.clone();
        let handle = std::thread::spawn(move || -> Result<i64> {
            let mut s2 = Store::open(&path_clone)?;
            let _ = cycle(
                &mut s2,
                &server_clone,
                &key_clone,
                &SyncConfig::default(),
                &SystemClock,
                &mut BackoffState::new(),
            )?;
            Ok(s2.sync_state()?.expect("state").pulled_seq)
        });
        let _ = cycle(
            &mut s1,
            &server,
            &key,
            &SyncConfig::default(),
            &SystemClock,
            &mut BackoffState::new(),
        )?;
        let seq_t2 = handle.join().expect("join")?;
        let seq_t1 = s1.sync_state()?.expect("state").pulled_seq;
        assert_eq!(seq_t1.max(seq_t2), 10);
        assert_eq!(server.head(g2), 10);
        assert!(!s1.has_pending_entries()?);
        Ok(())
    })();
    for suffix in ["", "-wal", "-shm"] {
        let _ = std::fs::remove_file(format!("{}{suffix}", path.display()));
    }
    conc
}

#[test]
fn checkpoints_detect_out_of_band_corruption_and_stay_clean_across_simulation() -> Result<()> {
    let path = std::env::temp_dir().join(format!("pith-sync-diverge-{}.db", Id::new()));
    let res = (|| -> Result<()> {
        let server = MemoryServer::new();
        let key = GraphKey::generate();
        let graph_id = Id::new();
        let config = SyncConfig::default();
        let clock = SystemClock;

        let mut a = Store::open_in_memory()?;
        let mut b = Store::open(&path)?;
        init_sync(&mut a, &server, &key, graph_id, Id::new())?;
        join_sync(&mut b, &server, &key, graph_id, Id::new())?;

        let p = Id::new();
        let blk = Id::new();
        a.apply_ops(
            &[
                Op::CreatePage {
                    id: p,
                    title: "Check".to_string(),
                    journal_day: None,
                    document_mode: false,
                },
                Op::InsertBlock {
                    id: blk,
                    page_id: p,
                    parent_id: None,
                    order_key: "a0".to_string(),
                    content: "clean".to_string(),
                },
            ],
            &meta("init"),
        )?;
        cycle(
            &mut a,
            &server,
            &key,
            &config,
            &clock,
            &mut BackoffState::new(),
        )?;
        let b_ok = cycle(
            &mut b,
            &server,
            &key,
            &config,
            &clock,
            &mut BackoffState::new(),
        )?;
        assert!(matches!(b_ok, SyncOutcome::Synced { .. }));

        let raw = Connection::open(&path)?;
        raw.execute(
            "UPDATE blocks SET content = 'corrupted' WHERE id = ?1",
            params![blk.as_bytes().as_slice()],
        )?;
        drop(raw);

        a.apply_ops(
            &[Op::InsertBlock {
                id: Id::new(),
                page_id: p,
                parent_id: None,
                order_key: "a1".to_string(),
                content: "second".to_string(),
            }],
            &meta("second"),
        )?;
        cycle(
            &mut a,
            &server,
            &key,
            &config,
            &clock,
            &mut BackoffState::new(),
        )?;

        let diverged = cycle(
            &mut b,
            &server,
            &key,
            &config,
            &clock,
            &mut BackoffState::new(),
        )?;
        assert!(matches!(diverged, SyncOutcome::Diverged { seq: 2, .. }));
        Ok(())
    })();
    for suffix in ["", "-wal", "-shm"] {
        let _ = std::fs::remove_file(format!("{}{suffix}", path.display()));
    }
    res
}

struct SimRng(u64);

impl SimRng {
    fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }

    fn gen_range(&mut self, bound: usize) -> usize {
        (self.next_u64() as usize) % bound
    }
}

#[test]
fn checkpoints_never_diverge_across_multi_replica_simulation() -> Result<()> {
    let config = SyncConfig::default();
    let clock = SystemClock;

    for seed in 1u64..=30 {
        let mut rng = SimRng(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1);
        let server = MemoryServer::new();
        let key = GraphKey::generate();
        let graph_id = Id::new();

        let mut replicas = [
            Store::open_in_memory()?,
            Store::open_in_memory()?,
            Store::open_in_memory()?,
        ];
        init_sync(&mut replicas[0], &server, &key, graph_id, Id::new())?;
        join_sync(&mut replicas[1], &server, &key, graph_id, Id::new())?;
        join_sync(&mut replicas[2], &server, &key, graph_id, Id::new())?;

        let mut known_pages: Vec<Id> = Vec::new();
        let mut known_blocks: Vec<(Id, Id)> = Vec::new();

        for step in 0..60usize {
            let r = rng.gen_range(3);
            let choice = rng.gen_range(10);
            let op = match choice {
                0 | 1 if known_pages.len() < 4 => {
                    let pid = Id::new();
                    known_pages.push(pid);
                    Some(Op::CreatePage {
                        id: pid,
                        title: format!("Page-{seed}-{step}"),
                        journal_day: None,
                        document_mode: false,
                    })
                }
                2 if !known_pages.is_empty() => {
                    let pid = known_pages[rng.gen_range(known_pages.len())];
                    Some(Op::RenamePage {
                        id: pid,
                        title: format!("Renamed-{seed}-{step}"),
                        expected_version: None,
                    })
                }
                3 | 4 if !known_pages.is_empty() => {
                    let pid = known_pages[rng.gen_range(known_pages.len())];
                    let bid = Id::new();
                    known_blocks.push((bid, pid));
                    Some(Op::InsertBlock {
                        id: bid,
                        page_id: pid,
                        parent_id: None,
                        order_key: format!("k{step:04}"),
                        content: format!("text-{seed}-{step}"),
                    })
                }
                5 | 6 if !known_blocks.is_empty() => {
                    let (bid, _) = known_blocks[rng.gen_range(known_blocks.len())];
                    Some(Op::UpdateBlock {
                        id: bid,
                        content: format!("edited-{seed}-{step}"),
                        expected_version: None,
                    })
                }
                7 if !known_blocks.is_empty() => {
                    let (bid, _) = known_blocks[rng.gen_range(known_blocks.len())];
                    Some(Op::SetCollapsed {
                        id: bid,
                        collapsed: (step % 2) == 0,
                    })
                }
                8 if !known_pages.is_empty() => {
                    let pid = known_pages[rng.gen_range(known_pages.len())];
                    Some(Op::SetPageFavorite {
                        id: pid,
                        favorite: (step % 2) == 0,
                    })
                }
                9 if !known_blocks.is_empty() => {
                    let (bid, _) = known_blocks[rng.gen_range(known_blocks.len())];
                    if (step % 2) == 0 {
                        Some(Op::DeleteBlock {
                            id: bid,
                            expected_version: None,
                        })
                    } else {
                        Some(Op::RestoreBlock { id: bid })
                    }
                }
                _ => None,
            };

            if let Some(op) = op {
                let _ = replicas[r].apply_ops(&[op], &meta("sim"));
            }

            if rng.gen_range(3) == 0 {
                let sr = rng.gen_range(3);
                let out = cycle(
                    &mut replicas[sr],
                    &server,
                    &key,
                    &config,
                    &clock,
                    &mut BackoffState::new(),
                )?;
                assert!(
                    matches!(out, SyncOutcome::Synced { .. }),
                    "seed {seed} step {step} replica {sr}: unexpected outcome {out:?}"
                );
            }
        }

        for _ in 0..2 {
            for (idx, replica) in replicas.iter_mut().enumerate() {
                let out = cycle(
                    replica,
                    &server,
                    &key,
                    &config,
                    &clock,
                    &mut BackoffState::new(),
                )?;
                assert!(
                    matches!(out, SyncOutcome::Synced { .. }),
                    "seed {seed} final replica {idx}: unexpected outcome {out:?}"
                );
            }
        }

        let c0 = replicas[0].canonical_state_bytes()?;
        let c1 = replicas[1].canonical_state_bytes()?;
        let c2 = replicas[2].canonical_state_bytes()?;
        assert_eq!(c0, c1, "seed {seed}: replica 0 and 1 diverged");
        assert_eq!(c0, c2, "seed {seed}: replica 0 and 2 diverged");
        for replica in &replicas {
            replica.check_invariants()?;
        }
    }
    Ok(())
}

#[test]
fn a_failed_first_upload_leaves_sync_off_so_setup_can_be_retried() -> Result<()> {
    let server = MemoryServer::new();
    let key = GraphKey::generate();
    let first_graph = Id::new();
    let second_graph = Id::new();
    let mut a = Store::open_in_memory()?;

    server.fail_next_put_snapshot(TransportError::Unauthorized);
    let failed = init_sync(&mut a, &server, &key, first_graph, Id::new());
    assert!(matches!(
        failed,
        Err(SyncError::Transport(TransportError::Unauthorized))
    ));
    assert_eq!(a.sync_state()?, None);
    assert_eq!(server.get_snapshot(first_graph)?, None);

    let state = init_sync(&mut a, &server, &key, second_graph, Id::new())?;
    assert_eq!(state.graph_id, second_graph);
    assert_eq!(a.sync_state()?.map(|s| s.graph_id), Some(second_graph));
    assert!(server.get_snapshot(second_graph)?.is_some());
    Ok(())
}

#[test]
fn a_sync_that_has_pushed_cannot_be_abandoned() -> Result<()> {
    let server = MemoryServer::new();
    let key = GraphKey::generate();
    let graph_id = Id::new();
    let mut a = Store::open_in_memory()?;
    init_sync(&mut a, &server, &key, graph_id, Id::new())?;
    a.apply_ops(
        &[Op::CreatePage {
            id: Id::new(),
            title: "Kept".to_string(),
            journal_day: None,
            document_mode: false,
        }],
        &meta("page"),
    )?;
    let mut backoff = BackoffState::new();
    cycle(
        &mut a,
        &server,
        &key,
        &SyncConfig::default(),
        &SystemClock,
        &mut backoff,
    )?;

    assert!(!a.abandon_sync_setup()?);
    assert_eq!(a.sync_state()?.map(|s| s.graph_id), Some(graph_id));
    Ok(())
}
