//! `ENGINE-LOCK-*`: poisoned state lock recovery.

use super::super::*;
use super::{TempDir, local_connection, test_engine};

/// `ENGINE-LOCK-01`: after a panic poisons the shared state mutex, catalog
/// writes and reads still recover the guard and persist successfully.
#[test]
fn poisoned_state_lock_recovers_and_keeps_persisting() {
    let dir = TempDir::new("poison");
    let engine = test_engine(dir.path());

    let catalog = Arc::clone(&engine.catalog);
    let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let _guard = catalog.lock().unwrap();
        panic!("intentional test panic to poison engine catalog lock");
    }));
    let runtime = Arc::clone(&engine.runtime);
    let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let _guard = runtime.lock().unwrap();
        panic!("intentional test panic to poison engine runtime lock");
    }));
    assert!(engine.catalog.is_poisoned());
    assert!(engine.runtime.is_poisoned());

    let saved = engine.save_connection(local_connection("poison-conn", "Recovered"));
    assert!(saved.ok, "{:?}", saved.message);
    assert!(
        engine
            .bootstrap()
            .connections
            .iter()
            .any(|c| c.id == "poison-conn")
    );
    assert!(engine.sessions().is_empty());
    let opened = engine.open_file_manager(None, Some(dir.path().to_string_lossy().into_owned()));
    assert!(opened.ok, "{:?}", opened.message);

    drop(engine);
    let reopened = Persist::open_in_dir(dir.path());
    assert!(
        reopened
            .list_connections()
            .iter()
            .any(|c| c.id == "poison-conn")
    );
}

/// `ENGINE-LOCK-02`: catalog persistence mutations use a separate lock from
/// runtime tick/frame state, so a long runtime section cannot block catalog
/// saves and vice versa.
#[test]
fn catalog_mutation_does_not_wait_for_runtime_lock() {
    let dir = TempDir::new("lock-split");
    let engine = std::sync::Arc::new(test_engine(dir.path()));
    let guard = engine.runtime.lock_recover();
    let (tx, rx) = std::sync::mpsc::channel();
    let worker = std::sync::Arc::clone(&engine);
    std::thread::spawn(move || {
        let saved = worker.save_connection(local_connection("split-lock", "Split Lock"));
        let _ = tx.send(saved);
    });
    let saved = rx
        .recv_timeout(std::time::Duration::from_secs(1))
        .expect("catalog write waited on the runtime lock");
    drop(guard);
    assert!(saved.ok, "{:?}", saved.message);
    assert!(
        engine
            .bootstrap()
            .connections
            .iter()
            .any(|c| c.id == "split-lock")
    );
}

/// `ENGINE-LOCK-03`: job/monitor/prompt stores have independent locks from
/// Runtime metadata and can be read while the runtime lock is held.
#[test]
fn metadata_stores_do_not_depend_on_runtime_lock() {
    let dir = TempDir::new("lock-meta-stores");
    let engine = std::sync::Arc::new(test_engine(dir.path()));
    let guard = engine.runtime.lock_recover();
    let (tx, rx) = std::sync::mpsc::channel();
    let worker = std::sync::Arc::clone(&engine);
    std::thread::spawn(move || {
        let jobs = worker.open_jobs();
        let prompts = worker.host_key_prompts();
        let _ = tx.send((jobs.len(), prompts.len()));
    });
    let (jobs, prompts) = rx
        .recv_timeout(std::time::Duration::from_secs(1))
        .expect("metadata store read waited on runtime lock");
    drop(guard);
    assert_eq!((jobs, prompts), (0, 0));
}
