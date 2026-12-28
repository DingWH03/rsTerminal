//! `ENGINE-TERMINAL-*`: frame projection cache, palettes and auto-color toggles.

use std::sync::mpsc;

use rsterm_connection::{ConnIn, ConnectionHandle, RepaintNotifier};

use super::super::session_helpers::{OpenedTerminal, build_active_session};
use super::super::*;
use super::{TempDir, test_engine};

fn dummy_handle() -> (ConnectionHandle, mpsc::Sender<ConnIn>) {
    let (out_tx, _out_rx) = mpsc::channel();
    let (in_tx, in_rx) = mpsc::channel();
    let handle = ConnectionHandle::new(
        out_tx,
        in_rx,
        std::thread::spawn(|| {}),
        std::thread::spawn(|| {}),
        RepaintNotifier::default(),
    );
    (handle, in_tx)
}

fn install_terminal(engine: &Engine, id: &str) -> mpsc::Sender<ConnIn> {
    let (handle, in_tx) = dummy_handle();
    let config = SavedConnection::new_local("Test Terminal", Some("/bin/sh"));
    let profile = TerminalProfile::default();
    let opened = OpenedTerminal {
        handle,
        metrics: SessionMetrics::new(),
        sftp: None,
        ssh_auth: None,
        install_key_public_key: None,
    };
    let mut active = build_active_session(opened, &config, &profile);
    active.core.id = id.to_string();
    engine
        .state
        .lock_recover()
        .sessions
        .push(SessionEntry::Terminal(Box::new(active)));
    in_tx
}

#[test]
fn terminal_frame_caches_projection_and_applies_shared_palette() {
    let dir = TempDir::new("terminal-frame");
    let engine = test_engine(dir.path());
    let id = "terminal-frame-test";
    let input = install_terminal(&engine, id);

    input
        .send(ConnIn::Data(b"ERROR 42".to_vec()))
        .expect("inject terminal bytes");
    engine.tick();

    let error_color =
        rsterm_highlight::SyntaxPalette::DARK.color(rsterm_highlight::TokenKind::LogError);
    let number_color =
        rsterm_highlight::SyntaxPalette::DARK.color(rsterm_highlight::TokenKind::Number);
    let frame = engine.terminal_frame(id.to_string()).expect("frame");
    assert_eq!(frame.cells[0].fg, error_color);
    assert_eq!(frame.cells[6].fg, number_color);
    assert!(engine.state.lock_recover().frame_cache.contains_key(id));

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
    assert_eq!(
        engine
            .state
            .lock_recover()
            .sessions
            .iter()
            .find_map(|s| match s {
                SessionEntry::Terminal(t) if t.core.id == id => Some(t),
                _ => None,
            })
            .expect("terminal")
            .core
            .terminal
            .screen
            .cells[0][0]
            .auto_color(),
        AutoColor::LogError
    );

    // Alternate-screen TUIs never receive auto-colors even when enabled.
    let mut prefs = engine.bootstrap().prefs;
    prefs.terminal_auto_highlight = true;
    assert!(engine.save_prefs(prefs).ok);
    input
        .send(ConnIn::Data(b"\x1b[?1049hERROR".to_vec()))
        .expect("inject alternate screen");
    engine.tick();
    let alt = engine.terminal_frame(id.to_string()).expect("alt frame");
    assert!(alt.alternate_screen);
    assert_ne!(alt.cells[0].fg, error_color);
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

    first
        .send(ConnIn::Data(b"one".to_vec()))
        .expect("inject bytes");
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
