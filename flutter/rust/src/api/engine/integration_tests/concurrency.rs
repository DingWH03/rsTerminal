//! `ENGINE-CONCURRENCY-*`: serialized read-modify-persist catalog updates.

use super::super::*;
use super::{TempDir, local_connection, test_engine};

/// `ENGINE-CONCURRENCY-01`: concurrent toggles on one connection do not lose
/// updates, and concurrent saves of distinct connections all reach memory/disk.
#[test]
fn concurrent_catalog_writes_are_serialized_without_lost_updates() {
    let dir = TempDir::new("concurrent");
    let engine = Arc::new(test_engine(dir.path()));
    let initial = engine.save_connection(local_connection("toggle-target", "Toggle"));
    assert!(initial.ok, "{:?}", initial.message);

    // Concurrent toggles must serialize their read-modify-persist-update cycle:
    // an even number of toggles must leave favorite=false in memory and on disk.
    for round in 0..4 {
        let barrier = Arc::new(std::sync::Barrier::new(8));
        let mut threads = Vec::new();
        for _ in 0..8 {
            let engine = Arc::clone(&engine);
            let barrier = Arc::clone(&barrier);
            threads.push(std::thread::spawn(move || {
                barrier.wait();
                engine.toggle_connection_favorite("toggle-target".into())
            }));
        }
        for thread in threads {
            let result = thread.join().expect("toggle thread");
            assert!(result.ok, "{:?}", result.message);
        }
        let bootstrap = engine.bootstrap();
        let conn = bootstrap
            .connections
            .iter()
            .find(|c| c.id == "toggle-target")
            .expect("toggle target exists");
        assert!(
            !conn.favorite,
            "lost favorite update in round {round}: favorite={}",
            conn.favorite
        );
    }

    let barrier = Arc::new(std::sync::Barrier::new(8));
    let mut threads = Vec::new();
    for index in 0..8 {
        let engine = Arc::clone(&engine);
        let barrier = Arc::clone(&barrier);
        threads.push(std::thread::spawn(move || {
            barrier.wait();
            engine.save_connection(local_connection(
                &format!("concurrent-{index}"),
                &format!("Connection {index}"),
            ))
        }));
    }
    for thread in threads {
        let result = thread.join().expect("save thread");
        assert!(result.ok, "{:?}", result.message);
    }

    let bootstrap = engine.bootstrap();
    for index in 0..8 {
        let id = format!("concurrent-{index}");
        assert!(bootstrap.connections.iter().any(|c| c.id == id));
    }
    drop(engine);

    let reopened = Persist::open_in_dir(dir.path());
    assert!(
        reopened
            .list_connections()
            .iter()
            .any(|c| c.id == "toggle-target" && !c.favorite)
    );
    for index in 0..8 {
        let id = format!("concurrent-{index}");
        assert!(
            reopened.list_connections().iter().any(|c| c.id == id),
            "missing persisted concurrent connection {id}"
        );
    }
}
