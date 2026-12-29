//! Session construction and lookup helpers shared by the engine methods.

use super::*;
pub(super) use rsterm_engine::session_helpers::*;

// ───────────────────────────── session helpers ─────────────────────────────

pub(super) fn session_info(entry: &SessionEntry, number: u32) -> SessionInfo {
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
                number,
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
                number,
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
