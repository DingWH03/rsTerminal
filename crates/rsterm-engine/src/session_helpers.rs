//! Session connection opening, reconnect and ActiveSession construction helpers.

use std::path::Path;
use std::time::Instant;

use rsterm_connection::{ConnectionHandle, LocalConnectParams, ble, local, serial, ssh};
use rsterm_data::persist::types::{
    AuthUser, ConnectionType, SavedConnection, SshKey, TerminalProfile,
};
use rsterm_fs::sftp::SftpClient;
use rsterm_remote::status::SessionMetrics;
use rsterm_session_core::{ActiveSession, TerminalSessionCore, TerminalViewState, connect_params};
use rsterm_terminal::Terminal;

pub fn local_connect_params(config: &SavedConnection) -> LocalConnectParams {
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

pub struct OpenedTerminal {
    pub handle: ConnectionHandle,
    pub metrics: SessionMetrics,
    pub sftp: Option<std::sync::Arc<SftpClient>>,
    pub ssh_auth: Option<rsterm_connection::ssh_auth::SshAuthState>,
    pub install_key_public_key: Option<String>,
}

pub fn open_terminal(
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
pub fn ssh_user_at_host(config: &SavedConnection, auth_user: Option<&AuthUser>) -> String {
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

pub fn build_active_session(
    opened: OpenedTerminal,
    config: &SavedConnection,
    profile: &TerminalProfile,
    auth_user: Option<&AuthUser>,
) -> ActiveSession {
    build_active_session_with_image_budget(opened, config, profile, auth_user, None)
}

pub fn build_active_session_with_image_budget(
    opened: OpenedTerminal,
    config: &SavedConnection,
    profile: &TerminalProfile,
    auth_user: Option<&AuthUser>,
    image_budget: Option<std::sync::Arc<rsterm_terminal::screen::ImageBudget>>,
) -> ActiveSession {
    let rows = rsterm_terminal::DEFAULT_GRID_ROWS;
    let cols = rsterm_terminal::DEFAULT_GRID_COLS;
    let mut terminal = Terminal::new(rows, cols);
    terminal.set_zsh_quirks(local_shell_uses_zsh_quirks(config));
    terminal.set_scrollback_limit(profile.scrollback_lines);
    if let Some(budget) = image_budget {
        let _ = terminal.set_image_budget(budget);
    }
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
            activity_probe: Default::default(),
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

pub fn reconnect_terminal(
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
