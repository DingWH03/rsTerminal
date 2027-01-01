#[cfg(test)]
use crate::ConnIn;
use std::io::{Read, Write};
use std::sync::mpsc;
use std::time::Duration;

use portable_pty::{CommandBuilder, MasterPty, PtySize};

use crate::LocalConnectParams;
use crate::{
    ConnOut, ConnectionHandle, ConnectionState, RepaintNotifier, conn_event_channel,
    emit_conn_data, emit_conn_state, pty_burst, winchg,
};

fn pty_size(rows: u16, cols: u16) -> PtySize {
    PtySize {
        rows: rows.max(1),
        cols: cols.max(1),
        pixel_width: cols.max(1).saturating_mul(8),
        pixel_height: rows.max(1).saturating_mul(16),
    }
}

/// Unix: SIGWINCH to the foreground process group. Windows ConPTY: resize on the handle is enough.
fn signal_winch_if_needed(master: &dyn MasterPty, shell_pid: Option<u32>) {
    #[cfg(unix)]
    if let Some(fd) = master.as_raw_fd() {
        winchg::signal_winch(fd, shell_pid);
    }
}

fn apply_pty_resize(master: &dyn MasterPty, rows: u16, cols: u16, shell_pid: Option<u32>) {
    let _ = master.resize(pty_size(rows, cols));
    signal_winch_if_needed(master, shell_pid);
    // Try TIOCSWINSZ first – the kernel will broadcast SIGWINCH to the foreground
    // process group on success.  Always send our own SIGWINCH as well because:
    //   - Some kernels/pty layers skip the automatic SIGWINCH when the size is the
    //     same (harmless extra signal).
    //   - portable-pty might fail TIOCSWINSZ (e.g. Windows ConPTY fallback).
    // Re-deliver SIGWINCH after a short delay: the shell may not have installed
    // its handler when the first signal arrives during early startup.
    #[cfg(unix)]
    {
        let master_fd = master.as_raw_fd();
        let shell = shell_pid;
        std::thread::spawn(move || {
            std::thread::sleep(std::time::Duration::from_millis(200));
            if let Some(fd) = master_fd
                && fd >= 0
            {
                unsafe {
                    let pgid = libc::tcgetpgrp(fd);
                    if pgid > 0 {
                        libc::kill(-pgid, libc::SIGWINCH);
                    } else if let Some(pid) = shell {
                        libc::kill(pid as i32, libc::SIGWINCH);
                    }
                }
            }
        });
    }
}

struct IntegrationTempCleanup(Vec<std::path::PathBuf>);

impl Drop for IntegrationTempCleanup {
    fn drop(&mut self) {
        for path in self.0.drain(..) {
            if path.is_dir() {
                let _ = std::fs::remove_dir_all(&path);
            } else {
                let _ = std::fs::remove_file(&path);
            }
        }
    }
}

fn prepare_shell_integration(cmd: &mut CommandBuilder, shell: &str) -> IntegrationTempCleanup {
    let kind = crate::shell_integration::ShellKind::detect(shell);
    if kind == crate::shell_integration::ShellKind::Other {
        // Android's /system/bin/sh (mksh) is interactive as soon as it has a
        // controlling TTY; avoid passing the GNU login flag there.
        #[cfg(all(unix, not(target_os = "android")))]
        cmd.arg("-l");
        return IntegrationTempCleanup(Vec::new());
    }
    let original_zdotdir = cmd
        .get_env("ZDOTDIR")
        .map(|value| value.to_string_lossy().into_owned())
        .filter(|value| !value.is_empty());
    let home = cmd
        .get_env("HOME")
        .map(|value| value.to_string_lossy().into_owned())
        .or_else(|| std::env::var("HOME").ok())
        .unwrap_or_default();
    let original_env_file = cmd
        .get_env("ENV")
        .map(|value| value.to_string_lossy().into_owned())
        .or_else(|| std::env::var("ENV").ok())
        .filter(|value| !value.is_empty());
    let xdg_config_home = cmd
        .get_env("XDG_CONFIG_HOME")
        .map(|value| value.to_string_lossy().into_owned())
        .or_else(|| std::env::var("XDG_CONFIG_HOME").ok())
        .filter(|value| !value.is_empty());
    let nu_config = xdg_config_home
        .map(|base| format!("{base}/nushell/config.nu"))
        .or_else(|| {
            if cfg!(target_os = "macos") {
                (!home.is_empty())
                    .then(|| format!("{home}/Library/Application Support/nushell/config.nu"))
            } else {
                (!home.is_empty()).then(|| format!("{home}/.config/nushell/config.nu"))
            }
        });
    if let Some(plan) = crate::shell_integration::prepare_local(
        shell,
        original_zdotdir.as_deref(),
        &home,
        original_env_file.as_deref(),
        nu_config.as_deref(),
    ) {
        for arg in plan.args {
            cmd.arg(arg);
        }
        for (key, value) in plan.env {
            cmd.env(key, value);
        }
        return IntegrationTempCleanup(plan.cleanup_paths);
    }
    #[cfg(all(unix, not(target_os = "android")))]
    cmd.arg("-l");
    IntegrationTempCleanup(Vec::new())
}

#[cfg(unix)]
fn is_pty_read_eof(err: &std::io::Error) -> bool {
    err.raw_os_error() == Some(libc::EIO)
}

#[cfg(not(unix))]
fn is_pty_read_eof(_err: &std::io::Error) -> bool {
    false
}

pub fn connect_local(
    params: &LocalConnectParams,
    rows: u16,
    cols: u16,
) -> Result<ConnectionHandle, String> {
    let (to_conn_tx, to_conn_rx) = mpsc::channel::<ConnOut>();
    let (from_conn_tx, from_conn_rx) = conn_event_channel();
    let resize_slot = std::sync::Arc::new(std::sync::Mutex::new(None::<(u16, u16)>));
    let writer_resize_slot = std::sync::Arc::clone(&resize_slot);

    let shell = params
        .shell
        .clone()
        .unwrap_or_else(|| rsterm_platform::get().default_shell());

    let sys = portable_pty::native_pty_system();
    let pair = sys
        .openpty(pty_size(rows, cols))
        .map_err(|e| format!("Failed to open PTY: {e}"))?;

    // Ensure the PTY has the correct size before spawning the shell.
    // Some setups lose the initial TIOCSWINSZ, so apply it explicitly.
    let _ = pair.master.resize(pty_size(rows, cols));

    let mut cmd = CommandBuilder::new(&shell);

    // Inherit system environment variables, excluding server/credential secrets
    // that a local shell subprocess should never be able to read back.
    for (key, value) in std::env::vars() {
        if matches!(key.as_str(), "RSTERM_WEB_TOKEN" | "RSTERM_DB_PASSWORD") {
            continue;
        }
        cmd.env(&key, &value);
    }
    // Override with per-connection environment.
    for (key, value) in &params.env_vars {
        cmd.env(key, value);
    }
    // A GUI-launched app may inherit TERM=dumb; force a usable emulator
    // environment for local PTYs (htop/btop/clear rely on TERM/COLORTERM).
    let term_ok = params
        .env_vars
        .get("TERM")
        .is_some_and(|v| !v.is_empty() && v != "dumb" && v != "unknown");
    if !term_ok {
        cmd.env("TERM", "xterm-256color");
    }
    if params
        .env_vars
        .get("COLORTERM")
        .is_none_or(|v| v.is_empty())
    {
        cmd.env("COLORTERM", "truecolor");
    }

    let working_dir = params.working_dir.as_deref().and_then(|dir| {
        let path = std::path::Path::new(dir);
        (path.is_dir() && std::fs::read_dir(path).is_ok()).then_some(path)
    });
    if let Some(dir) = working_dir {
        cmd.cwd(dir);
    } else {
        #[cfg(target_os = "android")]
        {
            let fallback = std::env::var("HOME")
                .ok()
                .filter(|home| {
                    let path = std::path::Path::new(home);
                    path.is_dir() && std::fs::read_dir(path).is_ok()
                })
                .map(std::path::PathBuf::from)
                .unwrap_or_else(std::env::temp_dir);
            if fallback.is_dir() && std::fs::read_dir(&fallback).is_ok() {
                cmd.cwd(&fallback);
            }
        }
    }
    #[cfg(target_os = "android")]
    {
        let home_ok = std::env::var("HOME").ok().is_some_and(|home| {
            let path = std::path::Path::new(&home);
            path.is_dir() && std::fs::read_dir(path).is_ok()
        });
        if !home_ok {
            let fallback = working_dir.map(std::path::Path::to_path_buf).or_else(|| {
                let tmp = std::env::temp_dir();
                (tmp.is_dir() && std::fs::read_dir(&tmp).is_ok()).then_some(tmp)
            });
            if let Some(home) = fallback {
                cmd.env("HOME", home.to_string_lossy().as_ref());
            }
        }
    }

    let integration_cleanup = prepare_shell_integration(&mut cmd, &shell);

    let child = match pair.slave.spawn_command(cmd) {
        Ok(child) => child,
        Err(e) => {
            drop(integration_cleanup);
            return Err(format!("Failed to spawn command: {e}"));
        }
    };

    let shell_pid = child.process_id();

    drop(pair.slave);

    let master = pair.master;
    #[cfg(unix)]
    let poll_fd = master.as_raw_fd();
    let mut reader = master.try_clone_reader().map_err(|e| e.to_string())?;
    let mut writer = master.take_writer().map_err(|e| e.to_string())?;

    let repaint = RepaintNotifier::default();
    emit_conn_state(&from_conn_tx, &repaint, ConnectionState::Connected);

    let reader_from_tx = from_conn_tx.clone();
    let reader_repaint = repaint.clone();
    let reader_integration_cleanup = integration_cleanup;
    let reader_thread = std::thread::spawn(move || {
        let _integration_cleanup = reader_integration_cleanup;
        let mut buf = [0u8; 32 * 1024];
        loop {
            match reader.read(&mut buf) {
                Ok(0) => {
                    emit_conn_state(&reader_from_tx, &reader_repaint, ConnectionState::Closed);
                    return;
                }
                Ok(n) => {
                    let mut chunk = buf[..n].to_vec();
                    #[cfg(unix)]
                    if let Some(fd) = poll_fd {
                        let _ =
                            pty_burst::append_until_idle(fd, &mut *reader, &mut buf, &mut chunk);
                    }
                    emit_conn_data(&reader_from_tx, &reader_repaint, chunk);
                }
                Err(e) if is_pty_read_eof(&e) => {
                    // Linux PTY masters report EIO (not EOF) once the child
                    // closes the last slave fd. Treat that as a normal shell
                    // exit so the session can close cleanly.
                    emit_conn_state(&reader_from_tx, &reader_repaint, ConnectionState::Closed);
                    return;
                }
                Err(e) => {
                    emit_conn_state(
                        &reader_from_tx,
                        &reader_repaint,
                        ConnectionState::Error(e.to_string()),
                    );
                    return;
                }
            }
        }
    });

    let writer_from_tx = from_conn_tx;
    let writer_repaint = repaint.clone();
    let writer_thread = std::thread::spawn(move || {
        let repaint = writer_repaint;
        loop {
            let pending_resize = writer_resize_slot
                .lock()
                .ok()
                .and_then(|mut slot| slot.take());
            if let Some((rows, cols)) = pending_resize {
                apply_pty_resize(&*master, rows, cols, shell_pid);
                continue;
            }
            match to_conn_rx.recv_timeout(Duration::from_millis(10)) {
                Ok(ConnOut::Data(data)) | Ok(ConnOut::PortData { port: 0, data }) => {
                    if writer.write_all(&data).is_err() {
                        emit_conn_state(
                            &writer_from_tx,
                            &repaint,
                            ConnectionState::Lost("Connection lost.".into()),
                        );
                        return;
                    }
                    let _ = writer.flush();
                }
                Ok(ConnOut::PortData { .. }) => {
                    // Non-multiplexed PTY connections only expose port 0.
                }
                Ok(ConnOut::Resize(rows, cols)) => {
                    apply_pty_resize(&*master, rows, cols, shell_pid);
                }
                Ok(ConnOut::Winch) => {
                    signal_winch_if_needed(&*master, shell_pid);
                }
                Ok(ConnOut::Close) => {
                    emit_conn_state(&writer_from_tx, &repaint, ConnectionState::Closed);
                    return;
                }
                Err(mpsc::RecvTimeoutError::Timeout) => {}
                Err(mpsc::RecvTimeoutError::Disconnected) => return,
            }
        }
    });

    Ok(ConnectionHandle::new(
        to_conn_tx,
        from_conn_rx,
        reader_thread,
        writer_thread,
        repaint,
    )
    .with_pty_child(child)
    .with_resize_slot(resize_slot))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(unix)]
    #[test]
    fn pty_eio_read_is_treated_as_shell_exit() {
        assert!(is_pty_read_eof(&std::io::Error::from_raw_os_error(
            libc::EIO
        )));
        assert!(!is_pty_read_eof(&std::io::Error::from_raw_os_error(
            libc::EPIPE
        )));
    }

    #[cfg(unix)]
    #[test]
    fn local_zsh_does_not_leak_temporary_zdotdir_to_children() {
        use std::time::{Duration, Instant};
        if std::process::Command::new("zsh")
            .arg("--version")
            .output()
            .is_err()
        {
            return;
        }
        let root = std::env::temp_dir().join(format!(
            "rsterm-zdotdir-shim-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let home = root.join("home");
        let custom = root.join("custom");
        std::fs::create_dir_all(&home).unwrap();
        std::fs::create_dir_all(&custom).unwrap();
        std::fs::write(home.join(".zshrc"), "echo RS_HOME_ZSHRC\n").unwrap();
        std::fs::write(custom.join(".zprofile"), "echo RS_CUSTOM_ZPROFILE\n").unwrap();
        std::fs::write(custom.join(".zshrc"), "echo RS_CUSTOM_ZSHRC\n").unwrap();

        let default_original = std::env::var("ZDOTDIR")
            .ok()
            .filter(|value| !value.is_empty());
        for (zdotdir, expected_header, expected_rc, unexpected_rc) in [
            (
                None,
                if default_original.is_some() {
                    format!(
                        "ZDOTDIR={}",
                        default_original.as_deref().unwrap_or_default()
                    )
                } else {
                    "RS_ZDOTDIR_UNSET".to_string()
                },
                "RS_HOME_ZSHRC",
                "RS_CUSTOM_ZSHRC",
            ),
            (
                Some(custom.to_string_lossy().into_owned()),
                format!("ZDOTDIR={}", custom.to_string_lossy()),
                "RS_CUSTOM_ZSHRC",
                "RS_HOME_ZSHRC",
            ),
        ] {
            let mut env_vars = std::collections::HashMap::new();
            env_vars.insert("HOME".to_string(), home.to_string_lossy().into_owned());
            if let Some(value) = zdotdir {
                env_vars.insert("ZDOTDIR".to_string(), value);
            }
            let params = LocalConnectParams {
                shell: Some("zsh".into()),
                working_dir: Some(root.to_string_lossy().into_owned()),
                env_vars,
            };
            let mut handle = connect_local(&params, 24, 100).expect("spawn zsh");
            handle.send(
                b"env | grep '^ZDOTDIR=' || echo RS_ZDOTDIR_UNSET; echo RS_END_$((1+1))\n".to_vec(),
            );
            let deadline = Instant::now() + Duration::from_secs(8);
            let mut output = Vec::new();
            while Instant::now() < deadline {
                for event in handle.drain() {
                    if let ConnIn::Data(data) = event {
                        output.extend_from_slice(&data);
                    }
                }
                let text = String::from_utf8_lossy(&output);
                if text.contains("RS_END_2") {
                    break;
                }
                std::thread::sleep(Duration::from_millis(20));
            }
            let text = String::from_utf8_lossy(&output).into_owned();
            assert!(text.contains("RS_END_2"), "zsh output: {text}");
            assert!(text.contains(expected_rc), "missing {expected_rc}: {text}");
            assert!(!text.contains(unexpected_rc), "unexpected rc: {text}");
            assert!(
                text.contains(&expected_header),
                "expected child ZDOTDIR {expected_header}: {text}"
            );
            assert!(
                text.contains("133;B"),
                "missing prompt-end OSC 133 B: {text}"
            );
            assert!(!text.contains("rsterm-zsh-"), "leaked shim path: {text}");
            handle.send(b"exit\n".to_vec());
            drop(handle);
        }
        let _ = std::fs::remove_dir_all(&root);
    }

    #[cfg(unix)]
    #[test]
    fn local_tcsh_loads_config_and_emits_integration() {
        use std::time::{Duration, Instant};
        if std::process::Command::new("tcsh")
            .arg("--version")
            .output()
            .is_err()
        {
            return;
        }
        let root = std::env::temp_dir().join(format!(
            "rsterm-tcsh-integration-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&root).unwrap();
        std::fs::write(root.join(".tcshrc"), "echo RS_TCSH_CONFIG_LOADED\n").unwrap();
        let mut env_vars = std::collections::HashMap::new();
        env_vars.insert("HOME".to_string(), root.to_string_lossy().into_owned());
        let params = LocalConnectParams {
            shell: Some("tcsh".into()),
            working_dir: Some(root.to_string_lossy().into_owned()),
            env_vars,
        };
        let mut handle = connect_local(&params, 24, 100).expect("spawn tcsh");
        std::thread::sleep(Duration::from_millis(200));
        handle.send(b"printf 'RS_TCSH_DONE_%s\\n' ok\n".to_vec());
        let deadline = Instant::now() + Duration::from_secs(8);
        let mut output = Vec::new();
        while Instant::now() < deadline {
            for event in handle.drain() {
                if let ConnIn::Data(data) = event {
                    output.extend_from_slice(&data);
                }
            }
            let text = String::from_utf8_lossy(&output);
            if text.contains("RS_TCSH_DONE_ok") {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        let text = String::from_utf8_lossy(&output).into_owned();
        assert!(
            text.contains("RS_TCSH_CONFIG_LOADED"),
            "tcsh output: {text}"
        );
        assert!(text.contains("RS_TCSH_DONE_ok"), "tcsh output: {text}");
        assert!(text.contains("133;A"), "missing OSC 133 A: {text}");
        assert!(text.contains("133;C"), "missing OSC 133 C: {text}");
        assert!(text.contains("133;B"), "missing OSC 133 B: {text}");
        assert!(text.contains("133;D;"), "missing OSC 133 D: {text}");
        assert!(text.contains("]7;file://"), "missing OSC 7: {text}");
        handle.send(b"exit\n".to_vec());
        drop(handle);
        let _ = std::fs::remove_dir_all(&root);
    }

    #[cfg(unix)]
    #[test]
    fn local_xonsh_loads_config_and_emits_integration() {
        use std::time::{Duration, Instant};
        if std::process::Command::new("xonsh")
            .arg("--version")
            .output()
            .is_err()
        {
            return;
        }
        let root = std::env::temp_dir().join(format!(
            "rsterm-xonsh-integration-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let config_dir = root.join(".config");
        std::fs::create_dir_all(config_dir.join("xonsh")).unwrap();
        std::fs::write(
            config_dir.join("xonsh/rc.xsh"),
            "print('RS_XONSH_CONFIG_LOADED')\n",
        )
        .unwrap();
        let mut env_vars = std::collections::HashMap::new();
        env_vars.insert("HOME".to_string(), root.to_string_lossy().into_owned());
        env_vars.insert(
            "XDG_CONFIG_HOME".to_string(),
            config_dir.to_string_lossy().into_owned(),
        );
        let params = LocalConnectParams {
            shell: Some("xonsh".into()),
            working_dir: Some(root.to_string_lossy().into_owned()),
            env_vars,
        };
        let mut handle = connect_local(&params, 24, 100).expect("spawn xonsh");
        let deadline = Instant::now() + Duration::from_secs(10);
        let mut output = Vec::new();
        let mut sent = false;
        let mut answered_cpr = false;
        let mut answered_before = false;
        while Instant::now() < deadline {
            for event in handle.drain() {
                if let ConnIn::Data(data) = event {
                    output.extend_from_slice(&data);
                }
            }
            let text = String::from_utf8_lossy(&output);
            if !answered_before && text.contains("133;A") {
                if text.contains("\x1b[6n") {
                    handle.send(b"\x1b[1;1R".to_vec());
                    answered_cpr = true;
                }
                answered_before = true;
            }
            if answered_cpr && !sent {
                handle.send(b"echo RS_XONSH_DONE_ok\n".to_vec());
                sent = true;
            } else if !sent && text.contains("\x1b[6n") {
                handle.send(b"\x1b[1;1R".to_vec());
                answered_cpr = true;
            }
            let text = String::from_utf8_lossy(&output);
            if text.contains("RS_XONSH_DONE_ok") {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        let text = String::from_utf8_lossy(&output).into_owned();
        assert!(
            text.contains("RS_XONSH_CONFIG_LOADED"),
            "xonsh output: {text}"
        );
        assert!(text.contains("RS_XONSH_DONE_ok"), "xonsh output: {text}");
        assert!(text.contains("133;A"), "missing OSC 133 A: {text}");
        assert!(text.contains("133;B"), "missing OSC 133 B: {text}");
        assert!(text.contains("133;C"), "missing OSC 133 C: {text}");
        assert!(text.contains("133;B"), "missing OSC 133 B: {text}");
        assert!(text.contains("133;D;"), "missing OSC 133 D: {text}");
        assert!(text.contains("]7;file://"), "missing OSC 7: {text}");
        handle.send(b"exit\n".to_vec());
        drop(handle);
        let _ = std::fs::remove_dir_all(&root);
    }

    #[cfg(unix)]
    #[test]
    fn local_fish_loads_config_and_emits_integration() {
        use std::time::{Duration, Instant};
        if std::process::Command::new("fish")
            .arg("--version")
            .output()
            .is_err()
        {
            return;
        }
        let root = std::env::temp_dir().join(format!(
            "rsterm-fish-integration-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let home = root.join("home");
        let config_dir = home.join(".config");
        std::fs::create_dir_all(config_dir.join("fish")).unwrap();
        std::fs::write(
            config_dir.join("fish/config.fish"),
            "echo RS_FISH_CONFIG_LOADED\n",
        )
        .unwrap();
        let mut env_vars = std::collections::HashMap::new();
        env_vars.insert("HOME".to_string(), home.to_string_lossy().into_owned());
        env_vars.insert(
            "XDG_CONFIG_HOME".to_string(),
            config_dir.to_string_lossy().into_owned(),
        );
        let params = LocalConnectParams {
            shell: Some("fish".into()),
            working_dir: Some(root.to_string_lossy().into_owned()),
            env_vars,
        };
        let mut handle = connect_local(&params, 24, 100).expect("spawn fish");
        handle.send(b"printf 'RS_END_%s\\n' ok; echo RS_PROBE_LINE\n".to_vec());
        let deadline = Instant::now() + Duration::from_secs(8);
        let mut output = Vec::new();
        while Instant::now() < deadline {
            for event in handle.drain() {
                if let ConnIn::Data(data) = event {
                    output.extend_from_slice(&data);
                }
            }
            let text = String::from_utf8_lossy(&output);
            if text.contains("RS_END_ok") {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        let text = String::from_utf8_lossy(&output).into_owned();
        assert!(
            text.contains("RS_FISH_CONFIG_LOADED"),
            "fish output: {text}"
        );
        assert!(text.contains("RS_END_ok"), "fish output: {text}");
        assert!(text.contains("\x1b]133;"), "missing OSC 133: {text}");
        assert!(text.contains("]7;file://"), "missing OSC 7: {text}");
        assert!(
            text.contains("133;B"),
            "missing prompt-end OSC 133 B: {text}"
        );
        handle.send(b"exit\n".to_vec());
        drop(handle);
        let _ = std::fs::remove_dir_all(&root);
    }

    #[cfg(unix)]
    #[test]
    fn local_bash_loads_config_and_emits_integration() {
        use std::time::{Duration, Instant};
        if std::process::Command::new("bash")
            .arg("--version")
            .output()
            .is_err()
        {
            return;
        }
        let root = std::env::temp_dir().join(format!(
            "rsterm-bash-integration-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&root).unwrap();
        std::fs::write(root.join(".bashrc"), "echo RS_BASH_CONFIG_LOADED\n").unwrap();
        let mut env_vars = std::collections::HashMap::new();
        env_vars.insert("HOME".to_string(), root.to_string_lossy().into_owned());
        let params = LocalConnectParams {
            shell: Some("bash".into()),
            working_dir: Some(root.to_string_lossy().into_owned()),
            env_vars,
        };
        let mut handle = connect_local(&params, 24, 100).expect("spawn bash");
        handle.send(b"printf 'RS_BASH_DONE_%s\n' ok\n".to_vec());
        let deadline = Instant::now() + Duration::from_secs(8);
        let mut output = Vec::new();
        while Instant::now() < deadline {
            for event in handle.drain() {
                if let ConnIn::Data(data) = event {
                    output.extend_from_slice(&data);
                }
            }
            let text = String::from_utf8_lossy(&output);
            if text.contains("RS_BASH_DONE_ok") {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        let text = String::from_utf8_lossy(&output).into_owned();
        assert!(
            text.contains("RS_BASH_CONFIG_LOADED"),
            "bash output: {text}"
        );
        assert!(text.contains("RS_BASH_DONE_ok"), "bash output: {text}");
        assert!(text.contains("\x1b]133;"), "missing OSC 133: {text}");
        assert!(text.contains("]7;file://"), "missing OSC 7: {text}");
        assert!(
            text.contains("133;B"),
            "missing prompt-end OSC 133 B: {text}"
        );
        handle.send(b"exit\n".to_vec());
        drop(handle);
        let _ = std::fs::remove_dir_all(&root);
    }

    #[cfg(all(unix, not(target_os = "android")))]
    #[test]
    fn local_posix_sh_loads_env_and_emits_prompt_markers() {
        use std::time::{Duration, Instant};
        if !std::path::Path::new("/bin/sh").exists() {
            return;
        }
        let root = std::env::temp_dir().join(format!(
            "rsterm-sh-integration-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&root).unwrap();
        let user_env = root.join("user-env.sh");
        std::fs::write(&user_env, "echo RS_SH_USER_ENV\n").unwrap();
        let mut env_vars = std::collections::HashMap::new();
        env_vars.insert("HOME".to_string(), root.to_string_lossy().into_owned());
        env_vars.insert("ENV".to_string(), user_env.to_string_lossy().into_owned());
        let params = LocalConnectParams {
            shell: Some("/bin/sh".into()),
            working_dir: Some(root.to_string_lossy().into_owned()),
            env_vars,
        };
        let mut handle = connect_local(&params, 24, 100).expect("spawn sh");
        handle.send(
            b"printf 'RS_SH_DONE_%s\n' ok
"
            .to_vec(),
        );
        let deadline = Instant::now() + Duration::from_secs(8);
        let mut output = Vec::new();
        while Instant::now() < deadline {
            for event in handle.drain() {
                if let ConnIn::Data(data) = event {
                    output.extend_from_slice(&data);
                }
            }
            let text = String::from_utf8_lossy(&output);
            if text.contains("RS_SH_DONE_ok") {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        let text = String::from_utf8_lossy(&output).into_owned();
        assert!(text.contains("RS_SH_USER_ENV"), "sh output: {text}");
        assert!(text.contains("RS_SH_DONE_ok"), "sh output: {text}");
        assert!(text.contains("133;A"), "missing OSC 133 A: {text}");
        assert!(text.contains("133;B"), "missing OSC 133 B: {text}");
        assert!(text.contains("]7;file://"), "missing OSC 7: {text}");
        handle.send(
            b"exit
"
            .to_vec(),
        );
        drop(handle);
        let _ = std::fs::remove_dir_all(&root);
    }

    #[cfg(all(unix, not(target_os = "android")))]
    #[test]
    fn local_tmux_pane_inherits_shell_integration() {
        use std::time::{Duration, Instant};
        if std::process::Command::new("tmux")
            .arg("-V")
            .output()
            .is_err()
        {
            return;
        }
        for shell in ["bash", "fish", "zsh", "/bin/sh"] {
            if std::process::Command::new(shell)
                .arg("--version")
                .output()
                .is_err()
            {
                continue;
            }
            let root = std::env::temp_dir().join(format!(
                "rsterm-tmux-integration-test-{}-{}",
                shell.replace('/', "_"),
                uuid::Uuid::new_v4().simple()
            ));
            std::fs::create_dir_all(&root).unwrap();
            let log = root.join("pane.log");
            let label = shell.replace('/', "_");
            let socket = format!("rsterm-tmux-{}-{}", label, std::process::id());
            let mut env_vars = std::collections::HashMap::new();
            env_vars.insert("HOME".to_string(), root.to_string_lossy().into_owned());
            env_vars.insert("TERM".to_string(), "xterm-256color".to_string());
            let params = LocalConnectParams {
                shell: Some(shell.into()),
                working_dir: Some(root.to_string_lossy().into_owned()),
                env_vars,
            };
            let mut handle = connect_local(&params, 24, 100).expect("spawn shell");
            std::thread::sleep(Duration::from_millis(300));
            let err_path = root.join("tmux.err");
            let cmd = format!(
                "tmux -L {socket} new-session -d -s t 2>{}\nsleep 0.3\ntmux -L {socket} pipe-pane -o -t t 'cat > {}'\nsleep 0.2\ntmux -L {socket} send-keys -t t 'printf RS_TMUX_ok' Enter\nsleep 0.5\ntmux -L {socket} kill-server\n",
                err_path.display(),
                log.display()
            );
            handle.send(cmd.into_bytes());
            let deadline = Instant::now() + Duration::from_secs(8);
            let mut pane = String::new();
            let mut outer = Vec::new();
            while Instant::now() < deadline {
                for event in handle.drain() {
                    if let ConnIn::Data(data) = event {
                        outer.extend_from_slice(&data);
                    }
                }
                if let Ok(text) = std::fs::read_to_string(&log) {
                    pane = text;
                    if pane.contains("RS_TMUX_ok") && pane.contains("133;A") {
                        break;
                    }
                }
                std::thread::sleep(Duration::from_millis(50));
            }
            let tmux_err = std::fs::read_to_string(&err_path).unwrap_or_default();
            let outer_text = String::from_utf8_lossy(&outer).into_owned();
            let _ = std::process::Command::new("tmux")
                .args(["-L", &socket, "kill-server"])
                .status();
            assert!(
                pane.contains("RS_TMUX_ok"),
                "{shell} tmux pane output: {pane:?}; outer: {outer_text:?}; err: {tmux_err:?}"
            );
            assert!(
                pane.contains("133;A"),
                "{shell} tmux pane missing OSC 133 A: {pane:?}"
            );
            assert!(
                pane.contains("133;B"),
                "{shell} tmux pane missing OSC 133 B: {pane:?}"
            );
            assert!(
                pane.contains("]7;file://"),
                "{shell} tmux pane missing OSC 7: {pane:?}"
            );
            handle.send(b"exit\n".to_vec());
            drop(handle);
            let _ = std::fs::remove_dir_all(&root);
        }
    }

    #[cfg(all(unix, not(target_os = "android")))]
    #[test]
    fn local_tmux_persistent_helper_survives_outer_session_close() {
        use std::time::{Duration, Instant};
        if std::process::Command::new("tmux")
            .arg("-V")
            .output()
            .is_err()
            || std::process::Command::new("bash")
                .arg("--version")
                .output()
                .is_err()
        {
            return;
        }
        let root = std::env::temp_dir().join(format!(
            "rsterm-tmux-persist-test-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&root).unwrap();
        let log = root.join("pane.log");
        let socket = format!("rsterm-tmux-persist-{}", uuid::Uuid::new_v4().simple());
        let mut env_vars = std::collections::HashMap::new();
        env_vars.insert("HOME".to_string(), root.to_string_lossy().into_owned());
        env_vars.insert("TERM".to_string(), "xterm-256color".to_string());
        let params = LocalConnectParams {
            shell: Some("bash".into()),
            working_dir: Some(root.to_string_lossy().into_owned()),
            env_vars,
        };
        let mut handle = connect_local(&params, 24, 100).expect("spawn bash");
        std::thread::sleep(Duration::from_millis(250));
        handle.send(format!("tmux -L {socket} new-session -d -s t\n").into_bytes());
        std::thread::sleep(Duration::from_millis(500));
        // Close the outer rsTerminal shell/session: its temporary integration
        // files are cleaned up while the detached tmux server keeps running.
        handle.send(b"exit\n".to_vec());
        let deadline = Instant::now() + Duration::from_secs(3);
        while Instant::now() < deadline {
            let closed = handle
                .drain()
                .into_iter()
                .any(|event| matches!(event, ConnIn::StateChanged(ConnectionState::Closed)));
            if closed {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        drop(handle);
        std::thread::sleep(Duration::from_millis(150));

        let pane = std::process::Command::new("tmux")
            .args([
                "-L",
                &socket,
                "new-window",
                "-d",
                "-t",
                "t",
                "-P",
                "-F",
                "#{pane_id}",
            ])
            .output()
            .expect("tmux new-window");
        assert!(
            pane.status.success(),
            "tmux new-window failed: {}",
            String::from_utf8_lossy(&pane.stderr)
        );
        let pane_id = String::from_utf8_lossy(&pane.stdout).trim().to_string();
        assert!(!pane_id.is_empty());
        let pipe_cmd = format!("cat >> '{}'", log.display());
        let status = std::process::Command::new("tmux")
            .args(["-L", &socket, "pipe-pane", "-o", "-t", &pane_id, &pipe_cmd])
            .status()
            .expect("tmux pipe-pane");
        assert!(status.success());
        std::thread::sleep(Duration::from_millis(200));
        let _ = std::process::Command::new("tmux")
            .args(["-L", &socket, "send-keys", "-t", &pane_id, "C-l"])
            .status();
        let _ = std::process::Command::new("tmux")
            .args([
                "-L",
                &socket,
                "send-keys",
                "-t",
                &pane_id,
                "printf RS_TMUX_PERSIST_ok",
                "Enter",
            ])
            .status();
        let deadline = Instant::now() + Duration::from_secs(8);
        let mut pane_output = String::new();
        while Instant::now() < deadline {
            if let Ok(text) = std::fs::read_to_string(&log) {
                pane_output = text;
                if pane_output.contains("RS_TMUX_PERSIST_ok")
                    && pane_output.contains("133;A")
                    && pane_output.contains("133;B")
                    && pane_output.contains("]7;file://")
                {
                    break;
                }
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        let _ = std::process::Command::new("tmux")
            .args(["-L", &socket, "kill-server"])
            .status();
        let _ = std::fs::remove_dir_all(&root);
        assert!(
            pane_output.contains("RS_TMUX_PERSIST_ok")
                && pane_output.contains("133;A")
                && pane_output.contains("133;B")
                && pane_output.contains("]7;file://"),
            "persistent tmux new pane missing integration: {pane_output:?}"
        );
    }

    #[cfg(unix)]
    #[test]
    fn local_shell_exit_emits_closed_state() {
        use std::time::{Duration, Instant};
        let params = LocalConnectParams {
            shell: Some("/bin/sh".into()),
            working_dir: None,
            env_vars: std::collections::HashMap::new(),
        };
        let mut handle = connect_local(&params, 24, 80).expect("spawn local shell");
        handle.send(b"exit\n".to_vec());
        let deadline = Instant::now() + Duration::from_secs(8);
        loop {
            for event in handle.drain() {
                if matches!(event, ConnIn::StateChanged(ConnectionState::Closed)) {
                    return;
                }
            }
            assert!(
                Instant::now() < deadline,
                "local shell exit did not produce ConnectionState::Closed"
            );
            std::thread::sleep(Duration::from_millis(20));
        }
    }
}
