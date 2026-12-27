//! `ENGINE-LOCK-*`: poisoned state lock recovery.

use super::super::*;
use super::{TempDir, local_connection, test_engine};

/// `ENGINE-LOCK-01`: after a panic poisons the shared state mutex, catalog
/// writes and reads still recover the guard and persist successfully.
#[test]
fn poisoned_state_lock_recovers_and_keeps_persisting() {
    let dir = TempDir::new("poison");
    let engine = test_engine(dir.path());

    let state = Arc::clone(&engine.state);
    let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let _guard = state.lock().unwrap();
        panic!("intentional test panic to poison engine state");
    }));
    assert!(engine.state.is_poisoned());

    let saved = engine.save_connection(local_connection("poison-conn", "Recovered"));
    assert!(saved.ok, "{:?}", saved.message);
    assert!(
        engine
            .bootstrap()
            .connections
            .iter()
            .any(|c| c.id == "poison-conn")
    );

    drop(engine);
    let reopened = Persist::open_in_dir(dir.path());
    assert!(
        reopened
            .list_connections()
            .iter()
            .any(|c| c.id == "poison-conn")
    );
}
