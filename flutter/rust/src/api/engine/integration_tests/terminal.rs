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
    install_terminal_with_profile(engine, id, &TerminalProfile::default())
}

fn install_terminal_with_profile(
    engine: &Engine,
    id: &str,
    profile: &TerminalProfile,
) -> mpsc::Sender<ConnIn> {
    let (handle, in_tx) = dummy_handle();
    let config = SavedConnection::new_local("Test Terminal", Some("/bin/sh"));
    let opened = OpenedTerminal {
        handle,
        metrics: SessionMetrics::new(),
        sftp: None,
        ssh_auth: None,
        install_key_public_key: None,
    };
    let mut active = build_active_session(opened, &config, profile, None);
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
        let st = engine.state.lock_recover();
        let term = st
            .sessions
            .iter()
            .find_map(|s| match s {
                SessionEntry::Terminal(t) if t.core.id == id => Some(t),
                _ => None,
            })
            .expect("terminal");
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
    let profiles = engine.state.lock_recover().profiles.clone();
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
    let rows = engine
        .state
        .lock_recover()
        .sessions
        .iter()
        .find_map(|s| match s {
            SessionEntry::Terminal(t) if t.core.id == id => Some(t.view.grid_rows),
            _ => None,
        })
        .unwrap();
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
        .state
        .lock_recover()
        .sessions
        .push(SessionEntry::Terminal(Box::new(active)));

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
        let mut st = engine.state.lock_recover();
        let term = st
            .sessions
            .iter_mut()
            .find_map(|entry| match entry {
                SessionEntry::Terminal(term) if term.core.id == "session-info-test" => Some(term),
                _ => None,
            })
            .expect("terminal session");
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
        let mut st = engine.state.lock_recover();
        let term = st
            .sessions
            .iter_mut()
            .find_map(|entry| match entry {
                SessionEntry::Terminal(term) if term.core.id == "session-info-test" => Some(term),
                _ => None,
            })
            .expect("terminal session");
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
        .state
        .lock_recover()
        .sessions
        .push(SessionEntry::Terminal(Box::new(active)));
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
        .state
        .lock_recover()
        .sessions
        .push(SessionEntry::Terminal(Box::new(active)));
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
        .state
        .lock_recover()
        .sessions
        .push(SessionEntry::Terminal(Box::new(active)));
    let serial_name = engine
        .sessions()
        .into_iter()
        .find(|s| s.id == "session-info-serial-name")
        .expect("serial session info");
    assert_eq!(serial_name.name, "/dev/ttyUSB0");
}
