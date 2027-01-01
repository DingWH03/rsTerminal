//! `ENGINE-PERF-*`: deterministic multi-session throughput smoke tests.

use super::super::sessions::TICK_DRAIN_MAX_BYTES;
use super::super::*;
use super::TempDir;
use super::terminal::{inject_input, install_terminal};
use super::test_engine;
use rsterm_connection::ConnIn;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};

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

/// `ENGINE-PERF-02`: large log output is drained and tokenized in bounded
/// batches; prints timing for local trend comparison without timing assertions.
#[test]
fn auto_color_budget_smoke_measures_large_log_output() {
    let dir = TempDir::new("perf-auto-color-budget");
    let engine = test_engine(dir.path());
    let id = "perf-auto-color";
    let input = install_terminal(&engine, id);
    let payload = b"ERROR 42 failed\r\n".repeat(200);
    inject_input(&engine, id, &input, ConnIn::Data(payload));
    let woken = Arc::new(AtomicUsize::new(0));
    let count = Arc::clone(&woken);
    engine.subscribe_runtime_wake_callback(move || {
        count.fetch_add(1, Ordering::SeqCst);
    });
    let started = Instant::now();
    let delta = engine.tick();
    let elapsed = started.elapsed();
    assert!(!delta.changed_ids.is_empty());
    // Budgeted rows keep a backlog wake scheduled for the next tick.
    assert!(
        woken.load(Ordering::SeqCst) > 0,
        "auto-color backlog must schedule an immediate wake"
    );
    eprintln!("perf: bounded auto-color output tick took {elapsed:?}");
}

/// `ENGINE-PERF-03`: long wrapped history is materialized on demand for
/// scrolling and search; prints timings and memory diagnostics for trends.
#[test]
fn long_wrapped_history_scroll_and_search_smoke() {
    let dir = TempDir::new("perf-wrapped-history");
    let engine = test_engine(dir.path());
    engine.catalog().prefs.general.terminal_auto_highlight = false;
    let id = "perf-wrapped";
    let input = install_terminal(&engine, id);
    let mut payload = String::new();
    for index in 0..300 {
        payload.push_str(&format!(
            "wrapped-log-line-{index:04}-abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz\r\n"
        ));
    }
    inject_input(&engine, id, &input, ConnIn::Data(payload.into_bytes()));
    engine.tick();
    let initial = engine.terminal_frame(id.into()).expect("initial frame");
    assert!(initial.max_scroll_offset > 0, "long lines must scroll");

    let started = Instant::now();
    let offset = engine.scroll(id.into(), initial.max_scroll_offset / 2);
    let scrolled = engine.terminal_frame(id.into()).expect("scrolled frame");
    let scroll_elapsed = started.elapsed();
    assert_eq!(u64::from(offset), u64::from(scrolled.scroll_offset));
    assert!(scrolled.viewport_start > 0);

    let started = Instant::now();
    let matches = engine.terminal_search(id.into(), "wrapped-log-line-0150".into(), false, false);
    let search_elapsed = started.elapsed();
    assert!(!matches.is_empty(), "search must find wrapped history line");

    let diagnostics = engine.memory_diagnostics();
    assert!(diagnostics.scrollback_lines > 0);
    assert!(diagnostics.scrollback_bytes > 0);
    eprintln!(
        "perf: wrapped history scroll={scroll_elapsed:?} search={search_elapsed:?} lines={} bytes={} rss_available={}",
        diagnostics.scrollback_lines, diagnostics.scrollback_bytes, diagnostics.rss_available
    );
}

/// Heavy manual benchmark: 8 terminals × 5000 dense 80-column history lines.
/// Run via `scripts/bench-memory.sh` (`--release --ignored`).
#[test]
#[ignore = "run via scripts/bench-memory.sh in release mode"]
fn bench_eight_session_histories() {
    let dir = TempDir::new("bench-eight-histories");
    let engine = test_engine(dir.path());
    engine.catalog().prefs.general.terminal_auto_highlight = false;
    let mut inputs = Vec::new();
    let line_suffix = "x".repeat(64);
    for session in 0..8 {
        let id = format!("bench-terminal-{session}");
        let input = install_terminal(&engine, &id);
        let mut payload = String::with_capacity(5000 * 80);
        for line in 0..5200 {
            payload.push_str(&format!("s{session}-line-{line:04}-{line_suffix}\r\n"));
        }
        inject_input(&engine, &id, &input, ConnIn::Data(payload.into_bytes()));
        inputs.push(input);
    }
    let started = Instant::now();
    engine.tick();
    let tick_elapsed = started.elapsed();
    let diagnostics = engine.memory_diagnostics();
    assert_eq!(diagnostics.terminal_sessions, 8);
    assert!(
        diagnostics.scrollback_lines >= 8 * 5000,
        "configured scrollback lines must be retained"
    );
    eprintln!(
        "bench: 8x5000 tick={tick_elapsed:?} scrollback_lines={} scrollback_bytes={} accounted_bytes={} rss={} rss_available={} session_bytes={:?}",
        diagnostics.scrollback_lines,
        diagnostics.scrollback_bytes,
        diagnostics.accounted_bytes,
        diagnostics.process_rss_bytes,
        diagnostics.rss_available,
        diagnostics
            .session_details
            .iter()
            .map(|session| session.estimated_bytes)
            .collect::<Vec<_>>()
    );
    drop(inputs);
}

/// `ENGINE-PERF-04`: a `yes`-like dense single-byte line stream should not
/// trigger quadratic scrollback trimming or long after-burst cleanup tails.
#[test]
fn yes_like_burst_drains_without_quadratic_trimming() {
    let dir = TempDir::new("perf-yes-burst");
    let engine = test_engine(dir.path());
    let id = "perf-yes";
    let input = install_terminal(&engine, id);
    let payload = b"y\n".repeat(32 * 1024);
    inject_input(&engine, id, &input, ConnIn::Data(payload));
    let started = Instant::now();
    engine.tick();
    let first_tick = started.elapsed();
    let diagnostics = engine.memory_diagnostics();
    // The 5000-line default history must be trimmed down to its configured cap.
    assert_eq!(diagnostics.scrollback_lines, 5000);
    // Additional ticks should be cheap (no huge dirty backlog/tail).
    let started = Instant::now();
    for _ in 0..5 {
        engine.tick();
    }
    let followup = started.elapsed();
    eprintln!(
        "perf: yes-like 64KiB burst first_tick={first_tick:?} followup_5_ticks={followup:?} scrollback_lines={} rss_available={}",
        diagnostics.scrollback_lines, diagnostics.rss_available
    );
}
