//! Session construction and lookup helpers shared by the engine methods.

use super::*;

// ───────────────────────────── session helpers ─────────────────────────────

pub(super) fn session_id(entry: &SessionEntry) -> String {
    match entry {
        SessionEntry::Terminal(t) => t.core.id.clone(),
        SessionEntry::Files(f) => f.id.clone(),
    }
}

pub(super) fn find_terminal<'a>(
    sessions: &'a [SessionEntry],
    id: &str,
) -> Option<&'a ActiveSession> {
    sessions.iter().find_map(|s| match s {
        SessionEntry::Terminal(t) if t.core.id == id => Some(&**t),
        _ => None,
    })
}

pub(super) fn find_terminal_mut<'a>(
    sessions: &'a mut [SessionEntry],
    id: &str,
) -> Option<&'a mut ActiveSession> {
    sessions.iter_mut().find_map(|s| match s {
        SessionEntry::Terminal(t) if t.core.id == id => Some(&mut **t),
        _ => None,
    })
}

pub(super) fn find_files_mut<'a>(
    sessions: &'a mut [SessionEntry],
    id: &str,
) -> Option<&'a mut FileManagerSession> {
    sessions.iter_mut().find_map(|s| match s {
        SessionEntry::Files(f) if f.id == id => Some(&mut **f),
        _ => None,
    })
}

pub(super) fn session_info(entry: &SessionEntry) -> SessionInfo {
    match entry {
        SessionEntry::Terminal(t) => {
            let state = match &t.core.handle.state {
                ConnectionState::Connecting => "connecting",
                ConnectionState::Connected => "connected",
                ConnectionState::Closed => "closed",
                ConnectionState::Lost(_) => "lost",
                ConnectionState::Error(_) => "error",
            };
            let connections = matches!(&t.core.handle.state, ConnectionState::Connected);
            let key_install_command = if connections && t.password_fallback() {
                t.core
                    .install_key_public_key
                    .as_deref()
                    .map(ssh_keys::install_key_command)
            } else {
                None
            };
            let activity = t.activity_label();
            let label = activity.clone().unwrap_or_else(|| t.idle_label());
            SessionInfo {
                id: t.core.id.clone(),
                kind: "terminal".into(),
                label,
                name: {
                    let name = t.core.name.trim();
                    if name.is_empty() {
                        t.core.user_at_host.clone()
                    } else {
                        name.to_string()
                    }
                },
                host: t.core.host.clone(),
                activity,
                conn_type: t.core.conn_type.as_str().to_string(),
                saved_connection_id: t.core.saved_conn_id.clone(),
                profile_id: Some(t.view.profile_id.clone()),
                state: state.into(),
                disconnect_message: t.core.disconnect_message.clone(),
                unread: t.core.port_unread.values().copied().sum::<usize>() as u32,
                ports: t
                    .core
                    .ports
                    .iter()
                    .map(|p| PortInfo {
                        port: p.port as u32,
                        name: p.name.clone(),
                        kind: match p.kind {
                            ConnectionPortKind::Terminal => "terminal",
                            ConnectionPortKind::Serial => "serial",
                            ConnectionPortKind::Log => "log",
                            ConnectionPortKind::Shell => "shell",
                            ConnectionPortKind::Command => "command",
                            ConnectionPortKind::Control => "control",
                            ConnectionPortKind::FileTransfer => "file_transfer",
                            ConnectionPortKind::Unknown => "unknown",
                        }
                        .into(),
                        read_only: p.read_only,
                        write_only: p.write_only,
                        unread: t.core.port_unread.get(&p.port).copied().unwrap_or(0) as u32,
                    })
                    .collect(),
                active_port: t.core.active_port as u32,
                cwd: t.core.terminal.screen.cwd.clone(),
                title: t.core.terminal.screen.title.clone(),
                key_install_command,
            }
        }
        SessionEntry::Files(f) => {
            let name = f.tab_label();
            SessionInfo {
                id: f.id.clone(),
                kind: "files".into(),
                label: name.clone(),
                name,
                host: f.host.clone(),
                activity: None,
                conn_type: "files".into(),
                saved_connection_id: f.saved_conn_id.clone(),
                profile_id: None,
                state: "connected".into(),
                disconnect_message: None,
                unread: 0,
                ports: Vec::new(),
                active_port: 0,
                cwd: f
                    .remote
                    .as_ref()
                    .map(|r| r.cwd.clone())
                    .or_else(|| f.left_local.as_ref().map(|p| p.cwd.display().to_string())),
                title: f.title.clone(),
                key_install_command: None,
            }
        }
    }
}

pub(super) fn local_connect_params(config: &SavedConnection) -> LocalConnectParams {
    #[cfg(not(target_os = "android"))]
    {
        connect_params::local_params(config)
    }
    #[cfg(target_os = "android")]
    {
        let mut params = connect_params::local_params(config);
        // Use the app's private data directory as writable default cwd/HOME.
        let app_home = rsterm_data::config_dir()
            .and_then(|dir| dir.parent().map(Path::to_path_buf))
            .filter(|dir| dir.is_dir());
        if params
            .working_dir
            .as_deref()
            .is_none_or(|dir| !Path::new(dir).is_dir() || std::fs::read_dir(dir).is_err())
        {
            if let Some(home) = &app_home {
                params.working_dir = Some(home.display().to_string());
            }
        }
        let home_ok = std::env::var("HOME")
            .ok()
            .is_some_and(|home| Path::new(&home).is_dir() && std::fs::read_dir(&home).is_ok());
        if !home_ok {
            if let Some(home) = &app_home {
                params
                    .env_vars
                    .insert("HOME".to_string(), home.display().to_string());
            }
        }
        params
    }
}

pub(super) struct OpenedTerminal {
    pub(super) handle: ConnectionHandle,
    pub(super) metrics: SessionMetrics,
    pub(super) sftp: Option<std::sync::Arc<SftpClient>>,
    pub(super) ssh_auth: Option<rsterm_connection::ssh_auth::SshAuthState>,
    pub(super) install_key_public_key: Option<String>,
}

pub(super) fn open_terminal(
    config: &SavedConnection,
    profile: &TerminalProfile,
    user: Option<&AuthUser>,
    ssh_key: Option<&SshKey>,
    connections: &[SavedConnection],
    users: &[AuthUser],
    ssh_keys: &[SshKey],
) -> Result<OpenedTerminal, String> {
    let _ = profile;
    let rows = 24u16;
    let cols = 80u16;
    match config.conn_type {
        ConnectionType::Local => {
            let handle = local::connect_local(&local_connect_params(config), rows, cols)?;
            Ok(OpenedTerminal {
                handle,
                metrics: SessionMetrics::new(),
                sftp: None,
                ssh_auth: None,
                install_key_public_key: None,
            })
        }
        ConnectionType::Ssh => {
            let params = connect_params::ssh_params(config, connections, users, ssh_keys)?;
            let install_key_public_key = ssh_key.map(|key| key.public_key.clone());
            let auth = connect_params::ssh_auth(config, user, ssh_key);
            let outcome = ssh::connect_ssh_session(&params, auth, rows, cols)?;
            let sftp = std::sync::Arc::new(SftpClient::from_endpoint(outcome.sftp_endpoint));
            Ok(OpenedTerminal {
                handle: outcome.handle,
                metrics: outcome.metrics,
                sftp: Some(sftp),
                ssh_auth: Some(outcome.auth_state),
                install_key_public_key,
            })
        }
        ConnectionType::Serial => {
            let handle = serial::connect_serial(&connect_params::serial_params(config)?)?;
            Ok(OpenedTerminal {
                handle,
                metrics: SessionMetrics::new(),
                sftp: None,
                ssh_auth: None,
                install_key_public_key: None,
            })
        }
        ConnectionType::Ble => {
            let handle = ble::connect_ble(&connect_params::ble_params(config)?)?;
            Ok(OpenedTerminal {
                handle,
                metrics: SessionMetrics::new(),
                sftp: None,
                ssh_auth: None,
                install_key_public_key: None,
            })
        }
    }
}

fn local_shell_uses_zsh_quirks(config: &SavedConnection) -> bool {
    if config.conn_type != ConnectionType::Local {
        return true;
    }
    if cfg!(windows) {
        return false;
    }
    let shell = config
        .shell
        .clone()
        .unwrap_or_else(|| rsterm_platform::get().default_shell());
    let base = Path::new(&shell)
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or(&shell)
        .to_ascii_lowercase();
    !matches!(
        base.as_str(),
        "cmd" | "cmd.exe" | "powershell" | "powershell.exe" | "pwsh" | "pwsh.exe"
    )
}

/// Resolve the idle SSH identity (`username@host`) from the selected auth user
/// or the connection's legacy username, so unnamed sessions are identifiable.
pub(super) fn ssh_user_at_host(config: &SavedConnection, auth_user: Option<&AuthUser>) -> String {
    let user = auth_user
        .map(|user| user.username.trim())
        .filter(|user| !user.is_empty())
        .or_else(|| {
            config
                .ssh_user
                .as_deref()
                .map(str::trim)
                .filter(|user| !user.is_empty())
        })
        .unwrap_or("root");
    let host = config
        .ssh_host
        .as_deref()
        .map(str::trim)
        .filter(|host| !host.is_empty())
        .unwrap_or("host");
    rsterm_platform::get().ssh_user_at_host(user, host)
}

pub(super) fn build_active_session(
    opened: OpenedTerminal,
    config: &SavedConnection,
    profile: &TerminalProfile,
    auth_user: Option<&AuthUser>,
) -> ActiveSession {
    let rows = rsterm_terminal::DEFAULT_GRID_ROWS;
    let cols = rsterm_terminal::DEFAULT_GRID_COLS;
    let mut terminal = Terminal::new(rows, cols);
    terminal.set_zsh_quirks(local_shell_uses_zsh_quirks(config));
    terminal.set_scrollback_limit(profile.scrollback_lines);
    let user_at_host = match config.conn_type {
        ConnectionType::Local => rsterm_platform::get().local_user_at_host(),
        ConnectionType::Ssh => ssh_user_at_host(config, auth_user),
        _ => String::new(),
    };
    let id = uuid::Uuid::new_v4().to_string();
    let configured_name = config.name.trim();
    let name = if configured_name.is_empty() {
        match config.conn_type {
            ConnectionType::Serial => config
                .serial_port
                .clone()
                .unwrap_or_else(|| "Serial".to_string()),
            ConnectionType::Ble => config
                .ble_device
                .clone()
                .unwrap_or_else(|| "BLE".to_string()),
            ConnectionType::Local | ConnectionType::Ssh => String::new(),
        }
    } else {
        configured_name.to_string()
    };
    ActiveSession::new(
        TerminalSessionCore {
            id,
            conn_type: config.conn_type,
            disconnect_message: None,
            saved_conn_id: Some(config.id.clone()),
            name,
            // Identity host always comes from the connection configuration,
            // never from the OS hostname or the terminal OSC title.
            host: if config.conn_type == ConnectionType::Ssh {
                config
                    .ssh_host
                    .as_deref()
                    .map(str::trim)
                    .filter(|host| !host.is_empty())
                    .map(ToString::to_string)
            } else {
                None
            },
            user_at_host,
            handle: opened.handle,
            terminal,
            active_port: 0,
            ports: Vec::new(),
            inactive_port_states: Default::default(),
            port_unread: Default::default(),
            scrollback_lines: profile.scrollback_lines,
            auto_highlight_enabled: true,
            metrics: opened.metrics,
            ssh_auth: opened.ssh_auth,
            install_key_public_key: opened.install_key_public_key,
            session_sftp: opened.sftp,
            files: Default::default(),
            external_opens: Vec::new(),
            text_edits: Vec::new(),
        },
        TerminalViewState {
            profile_id: profile.id.clone(),
            live_font_size: profile.font_size,
            inactive_port_states: Default::default(),
            scroll_offset: 0,
            selection: None,
            selection_pointer: None,
            touch_state: Default::default(),
            want_terminal_focus: true,
            terminal_had_focus: false,
            layout_font_size: profile.font_size,
            frame_revision: 0,
            last_pty_rows: rows as u16,
            last_pty_cols: cols as u16,
            size_label_dims: (cols, rows),
            size_label_hide_at: None::<Instant>,
            size_label_active: false,
            grid_rows: rows,
            grid_cols: cols,
            mouse_motion_last: None,
            font_generation: 0,
        },
    )
}

pub(super) fn reconnect_terminal(
    term: &mut ActiveSession,
    conn_id: &str,
    connections: &[SavedConnection],
    users: &[AuthUser],
    ssh_keys: &[SshKey],
) -> bool {
    let Some(config) = connections.iter().find(|c| c.id == conn_id) else {
        return false;
    };
    let user = config
        .auth_user_id
        .as_ref()
        .and_then(|uid| users.iter().find(|u| u.id == *uid));
    let ssh_key = user
        .and_then(|u| u.ssh_key_id.as_ref())
        .and_then(|key_id| ssh_keys.iter().find(|key| key.id == *key_id));
    let profile = term.view.profile_id.clone();
    let _ = profile;
    let result = match config.conn_type {
        ConnectionType::Ssh => {
            let params = match connect_params::ssh_params(config, connections, users, ssh_keys) {
                Ok(p) => p,
                Err(_) => return false,
            };
            let install_key_public_key = ssh_key.map(|key| key.public_key.clone());
            match ssh::connect_ssh_session(
                &params,
                connect_params::ssh_auth(config, user, ssh_key),
                24,
                80,
            ) {
                Ok(out) => Some((
                    out.handle,
                    Some(out.metrics),
                    Some(std::sync::Arc::new(SftpClient::from_endpoint(
                        out.sftp_endpoint,
                    ))),
                    Some(out.auth_state),
                    install_key_public_key,
                )),
                Err(_) => None,
            }
        }
        ConnectionType::Local => {
            match local::connect_local(&local_connect_params(config), 24, 80) {
                Ok(handle) => Some((handle, None, None, None, None)),
                Err(_) => None,
            }
        }
        ConnectionType::Serial => connect_params::serial_params(config)
            .and_then(|p| serial::connect_serial(&p))
            .ok()
            .map(|h| (h, None, None, None, None)),
        ConnectionType::Ble => connect_params::ble_params(config)
            .and_then(|p| ble::connect_ble(&p))
            .ok()
            .map(|h| (h, None, None, None, None)),
    };
    if let Some((handle, metrics, sftp, ssh_auth, install_key_public_key)) = result {
        term.core.handle = handle;
        if let Some(m) = metrics {
            term.core.metrics = m;
        }
        if sftp.is_some() {
            term.core.session_sftp = sftp;
            term.core.files.invalidate_pending();
        }
        term.core.ssh_auth = ssh_auth;
        term.core.install_key_public_key = install_key_public_key;
        term.core.disconnect_message = None;
        let configured_name = config.name.trim();
        term.core.name = if configured_name.is_empty() {
            match config.conn_type {
                ConnectionType::Serial => config
                    .serial_port
                    .clone()
                    .unwrap_or_else(|| "Serial".to_string()),
                ConnectionType::Ble => config
                    .ble_device
                    .clone()
                    .unwrap_or_else(|| "BLE".to_string()),
                ConnectionType::Local | ConnectionType::Ssh => String::new(),
            }
        } else {
            configured_name.to_string()
        };
        // Identity host follows the connection configuration, not the OS.
        term.core.host = if config.conn_type == ConnectionType::Ssh {
            config
                .ssh_host
                .as_deref()
                .map(str::trim)
                .filter(|host| !host.is_empty())
                .map(ToString::to_string)
        } else {
            None
        };
        term.core.user_at_host = match config.conn_type {
            ConnectionType::Local => rsterm_platform::get().local_user_at_host(),
            ConnectionType::Ssh => ssh_user_at_host(config, user),
            _ => String::new(),
        };
        term.view.want_terminal_focus = true;
        true
    } else {
        false
    }
}
