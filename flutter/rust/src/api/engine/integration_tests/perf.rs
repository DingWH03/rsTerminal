//! `ENGINE-PERF-*`: deterministic multi-session throughput smoke tests.

use super::super::sessions::TICK_DRAIN_MAX_BYTES;
use super::super::*;
use super::TempDir;
use super::terminal::{inject_input, install_terminal};
use super::test_engine;
use rsterm_connection::ConnIn;

/// `ENGINE-PERF-01`: 4 dirty terminals process in parallel within a bounded
/// number of ticks; prints timing for local trend comparison (no strict timing
/// assertion to avoid flaky CI).
#[test]
fn parallel_tick_smoke_measures_four_terminals() {
    let dir = TempDir::new("perf-four-terminals");
    let engine = test_engine(dir.path());
    let mut inputs = Vec::new();
    for index in 0..4 {
        let id = format!("perf-terminal-{index}");
        let input = install_terminal(&engine, &id);
        // Two events per terminal to stay within one tick budget per session.
        let chunk = (TICK_DRAIN_MAX_BYTES / 4).max(64);
        inject_input(&engine, &id, &input, ConnIn::Data(vec![b'a'; chunk]));
        inputs.push(input);
    }
    let started = Instant::now();
    let delta = engine.tick();
    let elapsed = started.elapsed();
    assert_eq!(delta.changed_ids.len(), 4);
    assert_eq!(
        delta.changed_ids,
        vec![
            "perf-terminal-0".to_string(),
            "perf-terminal-1".to_string(),
            "perf-terminal-2".to_string(),
            "perf-terminal-3".to_string(),
        ]
    );
    eprintln!("perf: 4 dirty terminals tick took {elapsed:?}");
    drop(inputs);
}
