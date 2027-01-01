//! `ENGINE-TERMINAL-*`: frame projection cache, palettes and auto-color toggles.

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, mpsc};

use rsterm_connection::{
    ConnIn, ConnSender, ConnectionHandle, ConnectionState, RepaintNotifier, conn_event_channel,
};
use rsterm_remote::status::SessionMetrics;
use rsterm_terminal::screen::AutoColor;

use super::super::session_helpers::{
    OpenedTerminal, build_active_session, build_active_session_with_image_budget,
};
use super::super::sessions::TICK_DRAIN_MAX_BYTES;
use super::super::*;
use super::{TempDir, test_engine};

fn dummy_handle() -> (ConnectionHandle, ConnSender) {
    let (out_tx, _out_rx) = mpsc::channel();
    let (in_tx, in_rx) = conn_event_channel();
    let handle = ConnectionHandle::new(
        out_tx,
        in_rx,
        std::thread::spawn(|| {}),
        std::thread::spawn(|| {}),
        RepaintNotifier::default(),
    );
    (handle, in_tx)
}

pub(super) fn inject_input(engine: &Engine, id: &str, tx: &ConnSender, event: ConnIn) {
    tx.send(event).expect("inject terminal input");
    engine
        .runtime
        .lock_recover()
        .runtime_wake
        .notify_session(id);
}

pub(super) fn install_terminal(engine: &Engine, id: &str) -> ConnSender {
    install_terminal_with_profile(engine, id, &TerminalProfile::default())
}

fn install_terminal_with_profile(
    engine: &Engine,
    id: &str,
    profile: &TerminalProfile,
) -> ConnSender {
    let (handle, in_tx) = dummy_handle();
    let config = SavedConnection::new_local("Test Terminal", Some("/bin/sh"));
    let opened = OpenedTerminal {
        handle,
        metrics: SessionMetrics::new(),
        sftp: None,
        ssh_auth: None,
        install_key_public_key: None,
    };
    let mut active = build_active_session_with_image_budget(
        opened,
        &config,
        profile,
        None,
        Some(std::sync::Arc::clone(&engine.image_budget)),
    );
    active.core.id = id.to_string();
    engine
        .sessions
        .push(SessionEntry::Terminal(Box::new(TerminalEntry::new(active))))
        .expect("push session");
    in_tx
}

/// `ENGINE-TERMINAL-INPUT-01`: terminal input uses the dedicated route table
/// and must not wait for `tick()` holding the global state lock.
#[test]
fn input_routing_bypasses_state_lock() {
    let dir = TempDir::new("terminal-input-route");
    let engine = test_engine(dir.path());
    let (out_tx, out_rx) = mpsc::channel();
    let (_in_tx, in_rx) = mpsc::channel();
    let handle = ConnectionHandle::new(
        out_tx,
        in_rx,
        std::thread::spawn(|| {}),
        std::thread::spawn(|| {}),
        RepaintNotifier::default(),
    );
    let config = SavedConnection::new_local("Test Terminal", Some("/bin/sh"));
    let opened = OpenedTerminal {
        handle,
        metrics: SessionMetrics::new(),
        sftp: None,
        ssh_auth: None,
        install_key_public_key: None,
    };
    let mut active = build_active_session(opened, &config, &TerminalProfile::default(), None);
    active.core.id = "fast-input".into();
    engine.register_input_route(&active);
    engine
        .sessions
        .push(SessionEntry::Terminal(Box::new(TerminalEntry::new(active))))
        .expect("push session");

    let state = Arc::clone(&engine.runtime);
    let guard = state.lock_recover();
    let (done_tx, done_rx) = mpsc::channel();
    let sender = std::thread::spawn(move || {
        engine.send_bytes("fast-input".into(), b"hi".to_vec());
        let _ = done_tx.send(());
    });
    let finished = done_rx.recv_timeout(std::time::Duration::from_secs(1));
    drop(guard);
    assert!(
        finished.is_ok(),
        "send_bytes blocked on the global state lock held by tick"
    );
    assert!(
        matches!(
            out_rx.recv_timeout(std::time::Duration::from_secs(1)),
            Ok(rsterm_connection::ConnOut::Data(data)) if data == b"hi"
        ),
        "input was not routed to the connection sender"
    );
    sender.join().expect("input thread");
}

/// `ENGINE-TERMINAL-16`: scroll requests arriving while a session lock is held
/// are queued and applied by the next lock holder instead of blocking input.
#[test]
fn scroll_queues_when_session_lock_is_busy() {
    let dir = TempDir::new("terminal-scroll-queue");
    let engine = test_engine(dir.path());
    engine.catalog().prefs.general.terminal_auto_highlight = false;
    let in_tx = install_terminal(&engine, "scroll-lock");
    let mut lines = String::new();
    for index in 0..200 {
        lines.push_str(&format!("line {index}\r\n"));
    }
    inject_input(
        &engine,
        "scroll-lock",
        &in_tx,
        ConnIn::Data(lines.into_bytes()),
    );
    engine.tick();
    let slot = engine.sessions.get("scroll-lock").expect("session slot");
    let guard = slot.lock();
    let (done_tx, done_rx) = mpsc::channel();
    let worker = engine.clone();
    std::thread::spawn(move || {
        let result = worker.scroll("scroll-lock".into(), 5);
        let _ = done_tx.send(result);
    });
    let returned = done_rx
        .recv_timeout(std::time::Duration::from_secs(1))
        .expect("scroll must not wait for the session lock");
    assert_eq!(returned, 5);
    drop(guard);
    engine.tick();
    let frame = engine
        .terminal_frame("scroll-lock".into())
        .expect("terminal frame");
    assert_eq!(frame.scroll_offset, 5);
}

/// `ENGINE-TERMINAL-17`: mouse/wheel bytes are encoded from cached protocol
/// flags and routed directly to the connection without taking the session lock.
#[test]
fn mouse_and_wheel_input_use_lock_free_route() {
    let dir = TempDir::new("terminal-mouse-route");
    let engine = test_engine(dir.path());
    engine.catalog().prefs.general.terminal_auto_highlight = false;
    let (out_tx, out_rx) = mpsc::channel();
    let (in_tx, in_rx) = conn_event_channel();
    let handle = ConnectionHandle::new(
        out_tx,
        in_rx,
        std::thread::spawn(|| {}),
        std::thread::spawn(|| {}),
        RepaintNotifier::default(),
    );
    let config = SavedConnection::new_local("Test Terminal", Some("/bin/sh"));
    let opened = OpenedTerminal {
        handle,
        metrics: SessionMetrics::new(),
        sftp: None,
        ssh_auth: None,
        install_key_public_key: None,
    };
    let mut active = build_active_session(opened, &config, &TerminalProfile::default(), None);
    active.core.id = "mouse-route".into();
    engine.register_input_route(&active);
    engine
        .sessions
        .push(SessionEntry::Terminal(Box::new(TerminalEntry::new(active))))
        .expect("push session");
    inject_input(
        &engine,
        "mouse-route",
        &in_tx,
        ConnIn::Data(b"\x1b[?1000h\x1b[?1006h".to_vec()),
    );
    engine.tick();

    let slot = engine.sessions.get("mouse-route").expect("session slot");
    let guard = slot.lock();
    let (done_tx, done_rx) = mpsc::channel();
    let worker = engine.clone();
    std::thread::spawn(move || {
        worker.send_mouse("mouse-route".into(), 0, 1, 2, false, false, 0, 0);
        worker.send_wheel("mouse-route".into(), 1);
        let _ = done_tx.send(());
    });
    done_rx
        .recv_timeout(std::time::Duration::from_secs(1))
        .expect("mouse/wheel input must not wait for the session lock");
    drop(guard);

    let first = out_rx
        .recv_timeout(std::time::Duration::from_secs(1))
        .expect("mouse bytes");
    assert!(
        matches!(first, rsterm_connection::ConnOut::Data(ref data) if data == b"\x1b[<0;2;3M"),
        "unexpected mouse payload: {first:?}"
    );
    let second = out_rx
        .recv_timeout(std::time::Duration::from_secs(1))
        .expect("wheel bytes");
    assert!(
        matches!(second, rsterm_connection::ConnOut::Data(ref data) if data == b"\x1b[<64;1;1M"),
        "unexpected wheel payload: {second:?}"
    );
}

/// `ENGINE-TERMINAL-07`: a large output burst is drained with a per-tick byte
/// budget; the backwards-compatible wake notification triggers an immediate
/// follow-up tick while preserving event order.
#[test]
fn bounded_drain_schedules_immediate_wake_for_backlog() {
    let dir = TempDir::new("terminal-drain-budget");
    let engine = test_engine(dir.path());
    engine.catalog().prefs.general.terminal_auto_highlight = false;
    let (handle, in_tx) = dummy_handle();
    let config = SavedConnection::new_local("Test Terminal", Some("/bin/sh"));
    let opened = OpenedTerminal {
        handle,
        metrics: SessionMetrics::new(),
        sftp: None,
        ssh_auth: None,
        install_key_public_key: None,
    };
    let mut active = build_active_session(opened, &config, &TerminalProfile::default(), None);
    active.core.id = "drain-backlog".into();
    active.set_auto_highlight_enabled(false);
    engine
        .runtime
        .lock_recover()
        .attach_wake("drain-backlog", &active.core.handle.repaint);
    engine
        .sessions
        .push(SessionEntry::Terminal(Box::new(TerminalEntry::new(active))))
        .expect("push session");

    let wakes = Arc::new(AtomicUsize::new(0));
    let wake_count = Arc::clone(&wakes);
    engine.subscribe_runtime_wake_callback(move || {
        wake_count.fetch_add(1, Ordering::SeqCst);
    });

    let chunk = TICK_DRAIN_MAX_BYTES / 2 + 1;
    in_tx
        .send(ConnIn::Data(vec![b'a'; chunk]))
        .expect("enqueue first burst");
    in_tx
        .send(ConnIn::Data(vec![b'b'; chunk]))
        .expect("enqueue second burst");
    engine
        .runtime
        .lock_recover()
        .runtime_wake
        .notify_session("drain-backlog");

    let first = engine.tick();
    assert_eq!(first.changed_ids, vec!["drain-backlog".to_string()]);
    assert_eq!(
        wakes.load(Ordering::SeqCst),
        2,
        "one initial wake plus one immediate follow-up wake for remaining bytes"
    );

    let second = engine.tick();
    assert_eq!(second.changed_ids, vec!["drain-backlog".to_string()]);
    assert_eq!(
        wakes.load(Ordering::SeqCst),
        2,
        "fully drained session must not keep waking"
    );
}

/// `ENGINE-TERMINAL-14`: session numbers are stable, close frees a slot, and
/// the next created session reuses the smallest free number.
#[test]
fn session_numbers_are_stable_and_reuse_smallest_free_number() {
    let dir = TempDir::new("terminal-numbers");
    let engine = test_engine(dir.path());
    let _a = install_terminal(&engine, "num-a");
    let _b = install_terminal(&engine, "num-b");
    let _c = install_terminal(&engine, "num-c");
    let numbers = |engine: &Engine| -> Vec<(String, u32)> {
        engine
            .sessions()
            .into_iter()
            .map(|info| (info.id, info.number))
            .collect()
    };
    assert_eq!(
        numbers(&engine),
        vec![
            ("num-a".to_string(), 1),
            ("num-b".to_string(), 2),
            ("num-c".to_string(), 3),
        ]
    );
    assert!(engine.close_session("num-b".into()).ok);
    assert_eq!(
        numbers(&engine),
        vec![("num-a".to_string(), 1), ("num-c".to_string(), 3)]
    );
    let _d = install_terminal(&engine, "num-d");
    assert_eq!(
        numbers(&engine),
        vec![
            ("num-a".to_string(), 1),
            ("num-c".to_string(), 3),
            ("num-d".to_string(), 2),
        ]
    );
}

/// `ENGINE-TERMINAL-18`: reordering sessions updates the projection order
/// used by the sidebar and task switcher while preserving stable numbers.
#[test]
fn session_reorder_updates_order_and_preserves_numbers() {
    let dir = TempDir::new("terminal-reorder");
    let engine = test_engine(dir.path());
    let _a = install_terminal(&engine, "order-a");
    let _b = install_terminal(&engine, "order-b");
    let _c = install_terminal(&engine, "order-c");
    let order = |engine: &Engine| -> Vec<String> {
        engine.sessions().into_iter().map(|info| info.id).collect()
    };
    let numbers = |engine: &Engine| -> Vec<(String, u32)> {
        engine
            .sessions()
            .into_iter()
            .map(|info| (info.id, info.number))
            .collect()
    };
    assert_eq!(
        order(&engine),
        vec!["order-a", "order-b", "order-c"]
            .into_iter()
            .map(String::from)
            .collect::<Vec<_>>()
    );
    assert!(engine.reorder_session("order-c".into(), 0).ok);
    assert_eq!(
        order(&engine),
        vec!["order-c", "order-a", "order-b"]
            .into_iter()
            .map(String::from)
            .collect::<Vec<_>>()
    );
    assert_eq!(
        numbers(&engine),
        vec![
            ("order-c".to_string(), 3),
            ("order-a".to_string(), 1),
            ("order-b".to_string(), 2),
        ]
    );
    // Out-of-range indices clamp to the last slot; unknown ids fail cleanly.
    assert!(engine.reorder_session("order-c".into(), 99).ok);
    assert_eq!(
        order(&engine),
        vec!["order-a", "order-b", "order-c"]
            .into_iter()
            .map(String::from)
            .collect::<Vec<_>>()
    );
    assert!(!engine.reorder_session("missing".into(), 0).ok);
    assert_eq!(
        order(&engine),
        vec!["order-a", "order-b", "order-c"]
            .into_iter()
            .map(String::from)
            .collect::<Vec<_>>()
    );
    let delta = engine.tick();
    assert!(delta.sessions_changed);
    let projected: Vec<String> = delta.sessions.into_iter().map(|info| info.id).collect();
    assert_eq!(projected, vec!["order-a", "order-b", "order-c"]);
}

/// `ENGINE-TERMINAL-15`: closing the focused session focuses the nearest
/// session above it; closing the first falls back to the next one.
#[test]
fn closing_focused_session_focuses_nearest_above() {
    let dir = TempDir::new("terminal-close-focus");
    let engine = test_engine(dir.path());
    let _a = install_terminal(&engine, "focus-a");
    let _b = install_terminal(&engine, "focus-b");
    let _c = install_terminal(&engine, "focus-c");
    engine.focus_session("focus-b".into());
    assert_eq!(engine.focused_session_id().as_deref(), Some("focus-b"));
    assert!(engine.close_session("focus-b".into()).ok);
    assert_eq!(engine.focused_session_id().as_deref(), Some("focus-a"));
    assert!(engine.close_session("focus-a".into()).ok);
    assert_eq!(engine.focused_session_id().as_deref(), Some("focus-c"));
}

/// `ENGINE-TERMINAL-13`: a clean connection close removes the session in the
/// same tick and reports the closed id to the UI.
#[test]
fn closed_connection_removes_session_and_reports_closed_id() {
    let dir = TempDir::new("terminal-close");
    let engine = test_engine(dir.path());
    let id = "closing-terminal";
    let input = install_terminal(&engine, id);
    inject_input(
        &engine,
        id,
        &input,
        ConnIn::StateChanged(ConnectionState::Closed),
    );
    let delta = engine.tick();
    assert!(delta.sessions_changed);
    assert_eq!(delta.closed_ids, vec![id.to_string()]);
    assert!(delta.sessions.is_empty());
    assert!(engine.sessions.get(id).is_none());
}

#[test]
fn terminal_frame_caches_projection_and_applies_shared_palette() {
    let dir = TempDir::new("terminal-frame");
    let engine = test_engine(dir.path());
    let id = "terminal-frame-test";
    let input = install_terminal(&engine, id);

    inject_input(&engine, id, &input, ConnIn::Data(b"ERROR 42".to_vec()));
    engine.tick();

    let error_color =
        rsterm_highlight::SyntaxPalette::DARK.color(rsterm_highlight::TokenKind::LogError);
    let number_color =
        rsterm_highlight::SyntaxPalette::DARK.color(rsterm_highlight::TokenKind::Number);
    let frame = engine.terminal_frame(id.to_string()).expect("frame");
    assert_eq!(frame.cells[0].fg, error_color);
    assert_eq!(frame.cells[6].fg, number_color);
    assert!(
        engine
            .sessions
            .get(id)
            .expect("terminal")
            .lock()
            .as_terminal_mut()
            .expect("terminal")
            .frame_cache
            .is_some()
    );

    // Repeated reads at the same revision reuse the cached projection.
    let cached = engine.terminal_frame(id.to_string()).expect("cached frame");
    assert_eq!(cached.revision, frame.revision);
    assert_eq!(cached.cells[0].fg, error_color);

    // Toggling the preference invalidates the cache and hides stored colors.
    let mut prefs = engine.bootstrap().prefs;
    prefs.terminal_auto_highlight = false;
    assert!(engine.save_prefs(prefs).ok);
    let hidden = engine.terminal_frame(id.to_string()).expect("hidden frame");
    assert_ne!(hidden.cells[0].fg, error_color);
    {
        let slot = engine.sessions.get(id).expect("terminal");
        let entry = slot.lock();
        let term = entry.as_terminal().expect("terminal");
        assert_eq!(
            term.core.terminal.screen.cells[0][0].auto_color(),
            AutoColor::LogError
        );
    }

    // Alternate-screen TUIs never receive auto-colors even when enabled.
    let mut prefs = engine.bootstrap().prefs;
    prefs.terminal_auto_highlight = true;
    assert!(engine.save_prefs(prefs).ok);
    inject_input(
        &engine,
        id,
        &input,
        ConnIn::Data(b"\x1b[?1049hERROR".to_vec()),
    );
    engine.tick();
    let alt = engine.terminal_frame(id.to_string()).expect("alt frame");
    assert!(alt.alternate_screen);
    assert_ne!(alt.cells[0].fg, error_color);
}

#[test]
fn terminal_frame_references_images_and_fetches_blob_by_content_id() {
    let dir = TempDir::new("terminal-images");
    let engine = test_engine(dir.path());
    let id = "terminal-image-test";
    let input = install_terminal(&engine, id);
    // 2x2 red Sixel image decoded to PNG in the terminal.
    inject_input(
        &engine,
        id,
        &input,
        ConnIn::Data(b"\x1bPq\"1;1;2;2#1;2;100;0;0#1~~\x1b\\".to_vec()),
    );
    engine.tick();
    let frame = engine.terminal_frame(id.to_string()).expect("frame");
    assert_eq!(frame.images.len(), 1);
    let placement = &frame.images[0];
    assert!(placement.image_id > 0);
    let bytes = engine
        .terminal_image(id.to_string(), placement.image_id)
        .expect("image bytes");
    assert!(bytes.starts_with(b"\x89PNG\r\n\x1a\n"));
    assert!(engine.terminal_image(id.to_string(), 99_999).is_none());
    assert!(
        engine
            .terminal_image("missing".into(), placement.image_id)
            .is_none()
    );
}

#[test]
fn terminal_sessions_and_ports_share_engine_image_budget() {
    let dir = TempDir::new("terminal-image-budget");
    let engine = test_engine(dir.path());
    install_terminal(&engine, "budget-a");
    install_terminal(&engine, "budget-b");
    for id in ["budget-a", "budget-b"] {
        let slot = engine.sessions.get(id).expect("session");
        let entry = slot.lock();
        let term = entry.as_terminal().expect("terminal");
        let budget = term.core.terminal.image_budget().expect("budget");
        assert!(Arc::ptr_eq(&budget, &engine.image_budget));
    }
    // Inactive port terminals created when switching ports inherit the same
    // shared budget and release their bytes when replaced/dropped.
    let slot = engine.sessions.get("budget-a").expect("session");
    let entry = slot.lock();
    let term = entry.as_terminal().expect("terminal");
    let terminal = &term.core.terminal;
    assert!(Arc::ptr_eq(
        &terminal.image_budget().expect("budget"),
        &engine.image_budget
    ));
    // Exercise ActiveSession port switching through a fresh session handle.
    let (handle, _in_tx) = dummy_handle();
    let config = SavedConnection::new_local("Budget Ports", Some("/bin/sh"));
    let opened = OpenedTerminal {
        handle,
        metrics: SessionMetrics::new(),
        sftp: None,
        ssh_auth: None,
        install_key_public_key: None,
    };
    let mut active = build_active_session_with_image_budget(
        opened,
        &config,
        &TerminalProfile::default(),
        None,
        Some(Arc::clone(&engine.image_budget)),
    );
    active.switch_to_port(1);
    assert!(Arc::ptr_eq(
        &active.core.terminal.image_budget().expect("port budget"),
        &engine.image_budget
    ));
    active.switch_to_port(0);
    assert!(Arc::ptr_eq(
        &active.core.terminal.image_budget().expect("active budget"),
        &engine.image_budget
    ));
}

#[test]
fn terminal_frame_revisions_are_per_session_and_config_bumps_all() {
    let dir = TempDir::new("terminal-revisions");
    let engine = test_engine(dir.path());
    let first = install_terminal(&engine, "terminal-a");
    let _second = install_terminal(&engine, "terminal-b");
    // Settle any initial connection/metrics events before recording baselines.
    engine.tick();

    let a0 = engine.terminal_frame("terminal-a".into()).unwrap().revision;
    let b0 = engine.terminal_frame("terminal-b".into()).unwrap().revision;

    inject_input(&engine, "terminal-a", &first, ConnIn::Data(b"one".to_vec()));
    engine.tick();
    let a1 = engine.terminal_frame("terminal-a".into()).unwrap().revision;
    let b1 = engine.terminal_frame("terminal-b".into()).unwrap().revision;
    assert_ne!(a1, a0, "changed session must advance its own revision");
    assert_eq!(b1, b0, "unchanged session revision must stay stable");

    let mut prefs = engine.bootstrap().prefs;
    prefs.terminal_auto_highlight = !prefs.terminal_auto_highlight;
    assert!(engine.save_prefs(prefs).ok);
    let a2 = engine.terminal_frame("terminal-a".into()).unwrap().revision;
    let b2 = engine.terminal_frame("terminal-b".into()).unwrap().revision;
    assert_ne!(a2, a1);
    assert_ne!(b2, b1, "config change affects every terminal profile view");
}

#[test]
fn memory_report_tracks_scrollback_images_and_hidden_caches() {
    let dir = TempDir::new("terminal-memory-report");
    let engine = test_engine(dir.path());
    let id = "memory-report";
    let input = install_terminal(&engine, id);
    inject_input(
        &engine,
        id,
        &input,
        ConnIn::Data(b"hello\r\nworld".to_vec()),
    );
    engine.tick();
    let _ = engine.terminal_frame(id.to_string());
    let report = engine.memory_report();
    assert!(report.contains("terminals=1"), "{report}");
    assert!(report.contains("scrollback_bytes="), "{report}");
    assert!(report.contains("image_bytes=0"), "{report}");
    assert!(
        report.contains("row_cache_cells=") && !report.contains("row_cache_cells=0"),
        "{report}"
    );
    assert!(report.contains("published_frames=1"), "{report}");
    assert!(report.contains("global_images="), "{report}");
}

#[test]
fn hidden_terminal_caches_are_released_after_frame_request_expires() {
    let dir = TempDir::new("terminal-hidden-cache");
    let engine = test_engine(dir.path());
    let id = "hidden-cache";
    let input = install_terminal(&engine, id);
    inject_input(&engine, id, &input, ConnIn::Data(b"hello".to_vec()));
    engine.tick();
    let frame = engine.terminal_frame(id.to_string()).expect("frame");
    assert_eq!(frame.cells[0].code, 'h' as u32);
    {
        let slot = engine.sessions.get(id).expect("slot");
        let mut entry = slot.lock();
        let term = entry.as_terminal_mut().expect("terminal");
        assert!(term.frame_cache.is_some());
        assert!(term.row_cache.cached_cells() > 0);
    }
    {
        let slot = engine.sessions.get(id).expect("slot");
        slot.clear_frame_request();
    }
    engine.tick();
    let slot = engine.sessions.get(id).expect("slot");
    let mut entry = slot.lock();
    let term = entry.as_terminal_mut().expect("terminal");
    assert!(term.frame_cache.is_none());
    assert_eq!(term.row_cache.cached_cells(), 0);
    assert!(slot.published_frame().is_none());
}

#[test]
fn metrics_status_events_do_not_invalidate_terminal_frames() {
    let dir = TempDir::new("terminal-metrics");
    let engine = test_engine(dir.path());
    let id = "terminal-metrics-test";
    let _input = install_terminal(&engine, id);
    engine.tick();

    let base = engine
        .terminal_frame(id.to_string())
        .expect("baseline frame");
    {
        let slot = engine.sessions.get(id).expect("terminal");
        let mut entry = slot.lock();
        let term = entry.as_terminal_mut().expect("terminal");
        term.core.metrics.apply_agent_status(RemoteStatus {
            schema: 1,
            ts_ms: 9_999_999,
            hostname: Some("metrics-status-changed".into()),
            mem: Some(rsterm_remote::status::MemInfo {
                total: 8_000_000_000,
                used: 2_000_000_000,
                avail: 6_000_000_000,
            }),
            disk: Vec::new(),
            cpu: Some(rsterm_remote::status::CpuInfo {
                load1: 3.21,
                load5: 2.0,
                load15: 1.0,
                usage_percent: None,
            }),
            net: None,
            uptime_secs: Some(123),
            cwd: Some("/tmp".into()),
            ext: serde_json::Value::Null,
        });
    }
    let delta = engine.tick();
    assert!(
        delta.changed_ids.is_empty(),
        "metrics-only tick must not report terminal content changes: {:?}",
        delta.changed_ids
    );
    assert!(
        !delta.sessions_changed,
        "metrics-only tick must not rebuild session summaries"
    );
    assert_eq!(
        engine.terminal_frame(id.to_string()).unwrap().revision,
        base.revision
    );
    assert!(
        engine
            .terminal_frame_if_changed(id, base.revision)
            .is_none(),
        "shared frame projection should be skipped when revision is unchanged"
    );
}

#[test]
fn save_prefs_only_invalidates_frames_when_auto_highlight_changes() {
    let dir = TempDir::new("terminal-prefs");
    let engine = test_engine(dir.path());
    let _a = install_terminal(&engine, "prefs-a");
    let _b = install_terminal(&engine, "prefs-b");
    let a0 = engine.terminal_frame("prefs-a".into()).unwrap().revision;
    let b0 = engine.terminal_frame("prefs-b".into()).unwrap().revision;

    // Unrelated preferences (language/file view/update prompt) must not touch
    // terminal projections.
    let mut prefs = engine.bootstrap().prefs;
    prefs.language = if prefs.language == "en" {
        "zh_cn".into()
    } else {
        "en".into()
    };
    prefs.file_view_mode = "grid".into();
    prefs.check_updates = !prefs.check_updates;
    prefs.update_check_prompted = true;
    assert!(engine.save_prefs(prefs).ok);
    assert_eq!(
        engine.terminal_frame("prefs-a".into()).unwrap().revision,
        a0
    );
    assert_eq!(
        engine.terminal_frame("prefs-b".into()).unwrap().revision,
        b0
    );

    // Saving identical values again is a no-op for frame revisions.
    let same = engine.bootstrap().prefs;
    assert!(engine.save_prefs(same).ok);
    assert_eq!(
        engine.terminal_frame("prefs-a".into()).unwrap().revision,
        a0
    );

    // The actual frame-affecting preference bumps every terminal.
    let mut toggled = engine.bootstrap().prefs;
    toggled.terminal_auto_highlight = !toggled.terminal_auto_highlight;
    assert!(engine.save_prefs(toggled).ok);
    assert_eq!(
        engine.terminal_frame("prefs-a".into()).unwrap().revision,
        a0.wrapping_add(1)
    );
    assert_eq!(
        engine.terminal_frame("prefs-b".into()).unwrap().revision,
        b0.wrapping_add(1)
    );
}

#[test]
fn profile_changes_invalidate_only_terminals_using_that_profile() {
    let dir = TempDir::new("terminal-profiles");
    let engine = test_engine(dir.path());
    for (id, name) in [("profile-a", "A"), ("profile-b", "B")] {
        let saved = engine.save_profile(ProfileData {
            id: id.into(),
            name: name.into(),
            ..ProfileData::default()
        });
        assert!(saved.ok, "{:?}", saved.message);
    }
    let profiles = engine.catalog_snapshot().profiles.clone();
    let profile_a = profiles
        .iter()
        .find(|p| p.id == "profile-a")
        .unwrap()
        .clone();
    let profile_b = profiles
        .iter()
        .find(|p| p.id == "profile-b")
        .unwrap()
        .clone();
    let _a = install_terminal_with_profile(&engine, "term-profile-a", &profile_a);
    let _b = install_terminal_with_profile(&engine, "term-profile-b", &profile_b);

    let a0 = engine
        .terminal_frame("term-profile-a".into())
        .unwrap()
        .revision;
    let b0 = engine
        .terminal_frame("term-profile-b".into())
        .unwrap()
        .revision;

    // Saving an unchanged profile does not invalidate frames.
    let mut data_a = engine
        .bootstrap()
        .profiles
        .into_iter()
        .find(|p| p.id == "profile-a")
        .unwrap();
    assert!(engine.save_profile(data_a.clone()).ok);
    assert_eq!(
        engine
            .terminal_frame("term-profile-a".into())
            .unwrap()
            .revision,
        a0
    );

    // Changing a frame-relevant profile setting invalidates only sessions
    // resolving that profile.
    data_a.theme.bg = 0xFF102030;
    assert!(engine.save_profile(data_a).ok);
    assert_eq!(
        engine
            .terminal_frame("term-profile-a".into())
            .unwrap()
            .revision,
        a0.wrapping_add(1)
    );
    assert_eq!(
        engine
            .terminal_frame("term-profile-b".into())
            .unwrap()
            .revision,
        b0
    );
}

#[test]
fn resize_clamps_terminal_dimensions() {
    let dir = TempDir::new("terminal-resize");
    let engine = test_engine(dir.path());
    let id = "terminal-resize-test";
    let _input = install_terminal(&engine, id);
    engine.resize(id.to_string(), 0, 0);
    engine.resize(id.to_string(), 1_000_000, 1_000_000);
    let rows = {
        let slot = engine.sessions.get(id).expect("terminal");
        let entry = slot.lock();
        entry.as_terminal().expect("terminal").view.grid_rows
    };
    assert_eq!(rows, 1000);
}

/// `ENGINE-TERMINAL-06`: session metadata exposes stable identity, host,
/// activity and unnamed/device fallbacks.
#[test]
fn session_info_exposes_stable_identity_and_activity() {
    let dir = TempDir::new("terminal-session-info");
    let engine = test_engine(dir.path());
    let profile = TerminalProfile::default();
    let (handle, _in_tx) = dummy_handle();
    let mut config = SavedConnection::new_local("Prod", Some("/bin/sh"));
    config.conn_type = ConnectionType::Ssh;
    config.ssh_host = Some("10.0.0.5".into());
    config.ssh_user = Some("root".into());
    let opened = OpenedTerminal {
        handle,
        metrics: SessionMetrics::new(),
        sftp: None,
        ssh_auth: None,
        install_key_public_key: None,
    };
    let mut active = build_active_session(opened, &config, &profile, None);
    active.core.id = "session-info-test".into();
    active.core.terminal.screen.title = "vim main.rs".into();
    engine
        .sessions
        .push(SessionEntry::Terminal(Box::new(TerminalEntry::new(active))))
        .expect("push session");

    let sessions = engine.sessions();
    let info = sessions
        .iter()
        .find(|s| s.id == "session-info-test")
        .expect("session info");
    assert_eq!(info.name, "Prod");
    assert_eq!(info.host.as_deref(), Some("10.0.0.5"));
    assert_eq!(info.activity.as_deref(), Some("vim main.rs"));
    assert_eq!(info.label, "vim main.rs");

    {
        let slot = engine
            .sessions
            .get("session-info-test")
            .expect("terminal session");
        let mut entry = slot.lock();
        let term = entry.as_terminal_mut().expect("terminal session");
        term.core.terminal.screen.title.clear();
    }
    let idle = engine
        .sessions()
        .into_iter()
        .find(|s| s.id == "session-info-test")
        .expect("idle session info");
    assert_eq!(idle.name, "Prod");
    assert_eq!(idle.activity, None);
    assert_eq!(idle.label, "Prod");

    // A remote shell title with another hostname must not replace the
    // configured connection host or become a false activity label.
    {
        let slot = engine
            .sessions
            .get("session-info-test")
            .expect("terminal session");
        let mut entry = slot.lock();
        let term = entry.as_terminal_mut().expect("terminal session");
        term.core.terminal.screen.title = "root@other-host: ~".into();
    }
    let remote_title = engine
        .sessions()
        .into_iter()
        .find(|s| s.id == "session-info-test")
        .expect("remote-title session info");
    assert_eq!(remote_title.name, "Prod");
    assert_eq!(remote_title.host.as_deref(), Some("10.0.0.5"));
    assert_eq!(remote_title.activity, None);

    // Unnamed temporary SSH sessions fall back to username@host.
    let (handle, _in_tx) = dummy_handle();
    let mut unnamed = SavedConnection::new_local("", Some("/bin/sh"));
    unnamed.conn_type = ConnectionType::Ssh;
    unnamed.ssh_host = Some("10.0.0.9".into());
    unnamed.ssh_user = Some("alice".into());
    let opened = OpenedTerminal {
        handle,
        metrics: SessionMetrics::new(),
        sftp: None,
        ssh_auth: None,
        install_key_public_key: None,
    };
    let mut active = build_active_session(opened, &unnamed, &profile, None);
    active.core.id = "session-info-default-name".into();
    engine
        .sessions
        .push(SessionEntry::Terminal(Box::new(TerminalEntry::new(active))))
        .expect("push session");
    let default_name = engine
        .sessions()
        .into_iter()
        .find(|s| s.id == "session-info-default-name")
        .expect("default-name session info");
    assert_eq!(default_name.name, "alice@10.0.0.9");
    assert_eq!(default_name.host.as_deref(), Some("10.0.0.9"));
    assert_eq!(default_name.label, "alice@10.0.0.9");

    // A stored auth user overrides the legacy username for unnamed SSH sessions.
    let auth_user = AuthUser::new("Alice", "alice", None, None);
    let (handle, _in_tx) = dummy_handle();
    let mut auth_config = SavedConnection::new_local("", Some("/bin/sh"));
    auth_config.conn_type = ConnectionType::Ssh;
    auth_config.ssh_host = Some("10.0.0.7".into());
    auth_config.ssh_user = Some("legacy".into());
    auth_config.auth_user_id = Some(auth_user.id.clone());
    let opened = OpenedTerminal {
        handle,
        metrics: SessionMetrics::new(),
        sftp: None,
        ssh_auth: None,
        install_key_public_key: None,
    };
    let mut active = build_active_session(opened, &auth_config, &profile, Some(&auth_user));
    active.core.id = "session-info-auth-user-name".into();
    engine
        .sessions
        .push(SessionEntry::Terminal(Box::new(TerminalEntry::new(active))))
        .expect("push session");
    let auth_name = engine
        .sessions()
        .into_iter()
        .find(|s| s.id == "session-info-auth-user-name")
        .expect("auth-user session info");
    assert_eq!(auth_name.name, "alice@10.0.0.7");

    // Serial/BLE saved sessions use the port/device when no name is set.
    let (handle, _in_tx) = dummy_handle();
    let mut serial = SavedConnection::new_local("", Some("/bin/sh"));
    serial.conn_type = ConnectionType::Serial;
    serial.serial_port = Some("/dev/ttyUSB0".into());
    let opened = OpenedTerminal {
        handle,
        metrics: SessionMetrics::new(),
        sftp: None,
        ssh_auth: None,
        install_key_public_key: None,
    };
    let mut active = build_active_session(opened, &serial, &profile, None);
    active.core.id = "session-info-serial-name".into();
    engine
        .sessions
        .push(SessionEntry::Terminal(Box::new(TerminalEntry::new(active))))
        .expect("push session");
    let serial_name = engine
        .sessions()
        .into_iter()
        .find(|s| s.id == "session-info-serial-name")
        .expect("serial session info");
    assert_eq!(serial_name.name, "/dev/ttyUSB0");
}

/// `ENGINE-TERMINAL-08`: session locks are per-session. Holding one terminal's
/// lock must not block frame projection for another terminal.
#[test]
fn session_locks_are_independent() {
    let dir = TempDir::new("terminal-session-locks");
    let engine = Arc::new(test_engine(dir.path()));
    let _a = install_terminal(&engine, "lock-a");
    let _b = install_terminal(&engine, "lock-b");
    let slot_a = engine.sessions.get("lock-a").expect("session a");
    let guard = slot_a.lock();
    let (tx, rx) = mpsc::channel();
    let worker = Arc::clone(&engine);
    std::thread::spawn(move || {
        let frame = worker.terminal_frame("lock-b".into());
        let _ = tx.send(frame.is_some());
    });
    let got_frame = rx
        .recv_timeout(std::time::Duration::from_secs(1))
        .expect("terminal frame for another session blocked on unrelated session lock");
    drop(guard);
    assert!(got_frame);
}

/// `ENGINE-TERMINAL-09`: parallel tick advances all dirty terminals and returns
/// changes in stable session order even when worker threads complete out of order.
#[test]
fn parallel_tick_advances_multiple_dirty_terminals() {
    let dir = TempDir::new("terminal-parallel-tick");
    let engine = test_engine(dir.path());
    let input_a = install_terminal(&engine, "terminal-a");
    let input_b = install_terminal(&engine, "terminal-b");
    inject_input(
        &engine,
        "terminal-a",
        &input_a,
        ConnIn::Data(b"alpha".to_vec()),
    );
    inject_input(
        &engine,
        "terminal-b",
        &input_b,
        ConnIn::Data(b"beta".to_vec()),
    );
    let delta = engine.tick();
    assert_eq!(
        delta.changed_ids,
        vec!["terminal-a".to_string(), "terminal-b".to_string()]
    );
    let frame_a = engine.terminal_frame("terminal-a".into()).expect("frame a");
    let frame_b = engine.terminal_frame("terminal-b".into()).expect("frame b");
    assert!(frame_a.revision > 0);
    assert!(frame_b.revision > 0);
    assert_eq!(frame_a.session_id, "terminal-a");
    assert_eq!(frame_b.session_id, "terminal-b");
}

/// `ENGINE-TERMINAL-10`: while one terminal lock is held, a parallel tick still
/// advances other dirty terminals instead of serializing the whole engine.
#[test]
fn parallel_tick_does_not_wait_for_busy_unrelated_session() {
    let dir = TempDir::new("terminal-parallel-tick-lock");
    let engine = Arc::new(test_engine(dir.path()));
    let _input_a = install_terminal(&engine, "terminal-a");
    let input_b = install_terminal(&engine, "terminal-b");
    inject_input(
        &engine,
        "terminal-b",
        &input_b,
        ConnIn::Data(b"beta".to_vec()),
    );

    let slot_a = engine.sessions.get("terminal-a").expect("session a");
    let guard = slot_a.lock();
    let worker = Arc::clone(&engine);
    let tick = std::thread::spawn(move || worker.tick());

    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(2);
    let mut advanced = false;
    while std::time::Instant::now() < deadline {
        if let Some(frame) = engine.terminal_frame("terminal-b".into())
            && frame.revision > 0
        {
            advanced = true;
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(5));
    }
    drop(guard);
    let delta = tick.join().expect("tick thread");
    assert!(
        advanced,
        "terminal-b did not advance while terminal-a was locked"
    );
    assert_eq!(delta.changed_ids, vec!["terminal-b".to_string()]);
}

/// `ENGINE-TERMINAL-11`: once a frame snapshot is published, repeated reads
/// return it without waiting for the session mutex.
#[test]
fn published_frame_snapshot_read_bypasses_session_lock() {
    let dir = TempDir::new("terminal-frame-snapshot");
    let engine = Arc::new(test_engine(dir.path()));
    let input = install_terminal(&engine, "snapshot");
    inject_input(
        &engine,
        "snapshot",
        &input,
        ConnIn::Data(b"snapshot frame".to_vec()),
    );
    engine.tick();
    let first = engine
        .terminal_frame("snapshot".into())
        .expect("first frame");

    let slot = engine.sessions.get("snapshot").expect("session");
    let guard = slot.lock();
    let (tx, rx) = mpsc::channel();
    let worker = Arc::clone(&engine);
    std::thread::spawn(move || {
        let frame = worker.terminal_frame("snapshot".into());
        let _ = tx.send(frame);
    });
    let second = rx
        .recv_timeout(std::time::Duration::from_secs(1))
        .expect("published snapshot read blocked on session lock")
        .expect("snapshot frame");
    drop(guard);
    assert_eq!(second.revision, first.revision);
    assert_eq!(second.cells.len(), first.cells.len());
}

/// `ENGINE-TERMINAL-12`: row projection cache reuses unchanged rows when only
/// one visible row changes.
#[test]
fn output_only_tick_does_not_rebuild_session_metadata() {
    let dir = TempDir::new("terminal-metadata-tick");
    let engine = test_engine(dir.path());
    let input = install_terminal(&engine, "metadata-tick");
    // Simulate the initial session-list publication from creating a session.
    engine.runtime.lock().unwrap().sessions_dirty = true;
    let initial = engine.tick();
    assert!(initial.sessions_changed);
    assert!(initial.closed_ids.is_empty());

    inject_input(
        &engine,
        "metadata-tick",
        &input,
        ConnIn::Data(b"hello output\r\n".to_vec()),
    );
    let delta = engine.tick();
    assert_eq!(delta.changed_ids, vec!["metadata-tick".to_string()]);
    assert!(
        !delta.sessions_changed,
        "output-only tick must not rebuild/transfer session summaries"
    );
    assert!(delta.sessions.is_empty());

    inject_input(
        &engine,
        "metadata-tick",
        &input,
        ConnIn::Data(b"\x1b]0;vim main.rs\x07".to_vec()),
    );
    let title_delta = engine.tick();
    assert!(title_delta.sessions_changed);
    assert!(
        title_delta
            .sessions
            .iter()
            .any(|info| info.activity.as_deref() == Some("vim main.rs"))
    );
}

#[test]
fn dirty_row_projection_reuses_unchanged_rows() {
    let dir = TempDir::new("terminal-row-cache");
    let engine = test_engine(dir.path());
    let input = install_terminal(&engine, "row-cache");
    inject_input(
        &engine,
        "row-cache",
        &input,
        ConnIn::Data(b"first row\r\nsecond row\r\nthird row".to_vec()),
    );
    engine.tick();
    let before = engine
        .terminal_frame("row-cache".into())
        .expect("first frame");

    inject_input(
        &engine,
        "row-cache",
        &input,
        ConnIn::Data(b"\x1b[1;1HX".to_vec()),
    );
    engine.tick();
    let after = engine
        .terminal_frame("row-cache".into())
        .expect("second frame");
    assert_ne!(before.cells[0].code, after.cells[0].code);
    let slot = engine.sessions.get("row-cache").expect("session");
    let mut entry = slot.lock();
    let term = entry.as_terminal_mut().expect("terminal");
    assert!(
        term.row_cache.last_reused_rows >= (before.rows as usize).saturating_sub(1),
        "expected unchanged rows to be reused, got {}",
        term.row_cache.last_reused_rows
    );
}
