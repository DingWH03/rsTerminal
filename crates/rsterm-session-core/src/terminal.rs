//! Runtime terminal session state and its UI-state facade.

use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::{Duration, Instant};

use crate::file_manager::{ExternalOpenState, TextEditState};
use crate::files_cache::SessionFilesCache;
use crate::view::{PortViewState, TerminalViewState};
use rsterm_connection::{ConnectionPort, ConnectionPortKind};
use rsterm_data::persist::types::ConnectionType;
use rsterm_terminal::Terminal;
use rsterm_terminal::screen::ImageBudget;

pub struct PortCoreState {
    pub port: u8,
    pub label: String,
    pub kind: ConnectionPortKind,
    pub terminal: Terminal,
}

impl PortCoreState {
    #[allow(clippy::too_many_arguments)]
    fn new(
        port: u8,
        label: impl Into<String>,
        kind: ConnectionPortKind,
        rows: usize,
        cols: usize,
        scrollback_lines: usize,
        auto_highlight_enabled: bool,
        image_budget: Option<Arc<ImageBudget>>,
    ) -> Self {
        let mut terminal = Terminal::new(rows.max(1), cols.max(1));
        terminal.set_scrollback_limit(scrollback_lines);
        terminal.set_auto_highlight_enabled(auto_highlight_enabled);
        if let Some(budget) = image_budget {
            let _ = terminal.set_image_budget(budget);
        }
        Self {
            port,
            label: label.into(),
            kind,
            terminal,
        }
    }
}

/// Compatibility container for callers that previously handled one combined port state.
pub struct PortUiState {
    pub core: PortCoreState,
    pub view: PortViewState,
}

/// UI-independent runtime and transport state for a terminal session.
/// Cached foreground-command probe so output-only ticks do not read /proc
/// repeatedly. The cache refreshes at most a few times per second.
#[derive(Clone)]
struct ActivityProbeEntry {
    shell_pid: Option<u32>,
    probed_at: Instant,
    command: Option<String>,
}

#[derive(Default)]
pub struct ActivityProbeCache {
    inner: std::sync::Mutex<Option<ActivityProbeEntry>>,
}

pub struct TerminalSessionCore {
    pub id: String,
    pub conn_type: ConnectionType,
    pub disconnect_message: Option<String>,
    pub saved_conn_id: Option<String>,
    pub name: String,
    /// Remote SSH host/IP copied from the connection configuration
    /// (`ssh_host`), not the local OS hostname.
    pub host: Option<String>,
    pub user_at_host: String,
    pub handle: rsterm_connection::ConnectionHandle,
    pub terminal: Terminal,
    pub active_port: u8,
    pub ports: Vec<ConnectionPort>,
    pub inactive_port_states: BTreeMap<u8, PortCoreState>,
    pub port_unread: BTreeMap<u8, usize>,
    pub scrollback_lines: usize,
    pub auto_highlight_enabled: bool,
    pub metrics: rsterm_remote::SessionMetrics,
    /// Foreground-command probe cache used by [`ActiveSession::activity_label`].
    pub activity_probe: ActivityProbeCache,
    /// SSH authentication result shared with the SSH worker thread.
    pub ssh_auth: Option<rsterm_connection::ssh_auth::SshAuthState>,
    /// Public key of the configured SSH key, used to build the install command.
    pub install_key_public_key: Option<String>,
    pub session_sftp: Option<std::sync::Arc<rsterm_fs::sftp::SftpClient>>,
    pub files: SessionFilesCache,
    pub external_opens: Vec<ExternalOpenState>,
    pub text_edits: Vec<TextEditState>,
}

/// Public facade kept on hot paths so callers do not need two mutable borrows.
pub struct ActiveSession {
    pub core: TerminalSessionCore,
    pub view: TerminalViewState,
}

impl ActiveSession {
    pub fn new(core: TerminalSessionCore, view: TerminalViewState) -> Self {
        Self { core, view }
    }

    pub fn core(&self) -> &TerminalSessionCore {
        &self.core
    }

    /// True when a key was configured, key auth failed, and password login succeeded.
    pub fn password_fallback(&self) -> bool {
        self.core
            .ssh_auth
            .as_ref()
            .is_some_and(|state| state.password_fallback())
    }

    pub fn core_mut(&mut self) -> &mut TerminalSessionCore {
        &mut self.core
    }

    pub fn view(&self) -> &TerminalViewState {
        &self.view
    }

    pub fn view_mut(&mut self) -> &mut TerminalViewState {
        &mut self.view
    }

    pub fn terminal(&self) -> &Terminal {
        &self.core.terminal
    }

    pub fn terminal_mut(&mut self) -> &mut Terminal {
        &mut self.core.terminal
    }

    /// Keep the active and inactive port terminals aligned with the preference.
    pub fn set_auto_highlight_enabled(&mut self, enabled: bool) {
        self.core.auto_highlight_enabled = enabled;
        self.core.terminal.set_auto_highlight_enabled(enabled);
        for state in self.core.inactive_port_states.values_mut() {
            state.terminal.set_auto_highlight_enabled(enabled);
        }
    }

    fn port_info(&self, port: u8) -> Option<&ConnectionPort> {
        self.core.ports.iter().find(|p| p.port == port)
    }

    fn port_label(&self, port: u8) -> String {
        self.port_info(port)
            .map(|p| p.name.clone())
            .unwrap_or_else(|| format!("Port {port}"))
    }

    fn port_kind(&self, port: u8) -> ConnectionPortKind {
        self.port_info(port)
            .map(|p| p.kind)
            .unwrap_or(ConnectionPortKind::Unknown)
    }

    fn blank_port_core(&self, port: u8) -> PortCoreState {
        PortCoreState::new(
            port,
            self.port_label(port),
            self.port_kind(port),
            self.view.grid_rows,
            self.view.grid_cols,
            self.core.scrollback_lines,
            self.core.auto_highlight_enabled,
            self.core.terminal.image_budget(),
        )
    }

    fn take_current_port_core(&mut self) -> PortCoreState {
        let image_budget = self.core.terminal.image_budget();
        let mut placeholder = Terminal::new(self.view.grid_rows.max(1), self.view.grid_cols.max(1));
        placeholder.set_scrollback_limit(self.core.scrollback_lines);
        placeholder.set_auto_highlight_enabled(self.core.auto_highlight_enabled);
        if let Some(budget) = image_budget {
            let _ = placeholder.set_image_budget(budget);
        }
        PortCoreState {
            port: self.core.active_port,
            label: self.port_label(self.core.active_port),
            kind: self.port_kind(self.core.active_port),
            terminal: std::mem::replace(&mut self.core.terminal, placeholder),
        }
    }

    fn take_current_port_view(&mut self) -> PortViewState {
        PortViewState {
            scroll_offset: self.view.scroll_offset,
            selection: self.view.selection.take(),
            selection_pointer: self.view.selection_pointer.take(),
            touch_state: std::mem::take(&mut self.view.touch_state),
            mouse_motion_last: self.view.mouse_motion_last.take(),
        }
    }

    fn restore_port(&mut self, core: PortCoreState, view: PortViewState) {
        self.core.active_port = core.port;
        self.core.terminal = core.terminal;
        self.view.scroll_offset = view.scroll_offset;
        self.view.selection = view.selection;
        self.view.selection_pointer = view.selection_pointer;
        self.view.touch_state = view.touch_state;
        self.view.mouse_motion_last = view.mouse_motion_last;
        self.core.port_unread.remove(&self.core.active_port);
    }

    pub fn set_connection_ports(&mut self, ports: Vec<ConnectionPort>) {
        if ports.is_empty() {
            return;
        }
        self.core.ports = ports;
        if !self
            .core
            .ports
            .iter()
            .any(|p| p.port == self.core.active_port)
        {
            self.switch_to_port(self.core.ports[0].port);
        }
        let known: Vec<u8> = self.core.ports.iter().map(|p| p.port).collect();
        self.core
            .inactive_port_states
            .retain(|port, _| known.contains(port));
        self.view
            .inactive_port_states
            .retain(|port, _| known.contains(port));
    }

    fn ensure_port_known(&mut self, port: u8) {
        if self.core.ports.iter().any(|p| p.port == port) {
            return;
        }
        self.core.ports.push(ConnectionPort {
            port,
            name: format!("Port {port}"),
            kind: ConnectionPortKind::Unknown,
            read_only: false,
            write_only: false,
        });
        self.core.ports.sort_by_key(|p| p.port);
    }

    pub fn switch_to_port(&mut self, port: u8) {
        if port == self.core.active_port {
            self.core.port_unread.remove(&port);
            return;
        }
        self.ensure_port_known(port);
        let current_port = self.core.active_port;
        let current_core = self.take_current_port_core();
        let current_view = self.take_current_port_view();
        self.core
            .inactive_port_states
            .insert(current_port, current_core);
        self.view
            .inactive_port_states
            .insert(current_port, current_view);
        let next_core = self
            .core
            .inactive_port_states
            .remove(&port)
            .unwrap_or_else(|| self.blank_port_core(port));
        let next_view = self
            .view
            .inactive_port_states
            .remove(&port)
            .unwrap_or_default();
        self.restore_port(next_core, next_view);
    }

    pub fn receive_inactive_port_data(&mut self, port: u8, data: &[u8]) {
        self.ensure_port_known(port);
        if !self.core.inactive_port_states.contains_key(&port) {
            let state = self.blank_port_core(port);
            self.core.inactive_port_states.insert(port, state);
        }
        self.view.inactive_port_states.entry(port).or_default();
        if let Some(state) = self.core.inactive_port_states.get_mut(&port) {
            state.terminal.write(data);
        }
        *self.core.port_unread.entry(port).or_insert(0) += data.len();
    }

    pub fn send_active(&self, data: Vec<u8>) {
        if self.core.ports.is_empty() {
            self.core.handle.send(data);
        } else {
            self.core.handle.send_to_port(self.core.active_port, data);
        }
    }

    pub fn paste_text(&mut self, text: &str) -> crate::ConnectionViewAction {
        let bracketed = self.core.terminal.screen.bracketed_paste_enabled()
            && self.core.terminal.screen.in_alternate_screen();
        self.send_active(paste_payload(text, bracketed));
        let mut action = crate::ConnectionViewAction::None;
        let _ = crate::drain_connection(self, &mut action);
        action
    }

    /// Foreground command or meaningful terminal title while busy, if any.
    pub fn activity_label(&self) -> Option<String> {
        match self.core.conn_type {
            ConnectionType::Serial | ConnectionType::Ble => None,
            ConnectionType::Local | ConnectionType::Ssh => {
                let pid = self.core.handle.shell_pid;
                let now = Instant::now();
                let cached = {
                    let mut guard = self
                        .core
                        .activity_probe
                        .inner
                        .lock()
                        .unwrap_or_else(std::sync::PoisonError::into_inner);
                    let refresh = guard.as_ref().is_none_or(|entry| {
                        entry.shell_pid != pid
                            || now.saturating_duration_since(entry.probed_at)
                                >= Duration::from_millis(250)
                    });
                    if refresh {
                        let command = rsterm_platform::get().foreground_command(pid);
                        *guard = Some(ActivityProbeEntry {
                            shell_pid: pid,
                            probed_at: now,
                            command: command.clone(),
                        });
                        command
                    } else {
                        guard.as_ref().and_then(|entry| entry.command.clone())
                    }
                };
                if let Some(cmd) = cached {
                    let label = rsterm_platform::get().truncate_label(&cmd, 32);
                    if !label.trim().is_empty() {
                        return Some(label);
                    }
                }
                let title = self.core.terminal.screen.title.trim();
                if !title.is_empty()
                    && !rsterm_platform::get().title_is_idle_host(title, &self.core.user_at_host)
                {
                    return Some(rsterm_platform::get().truncate_label(title, 32));
                }
                None
            }
        }
    }

    /// Stable idle label used when no activity label is shown.
    pub fn idle_label(&self) -> String {
        match self.core.conn_type {
            ConnectionType::Serial | ConnectionType::Ble => self.core.name.clone(),
            ConnectionType::Local | ConnectionType::Ssh => {
                // Prefer the saved connection name / host label over the
                // generic `user@host`, so multiple sessions stay distinguishable.
                let name = self.core.name.trim();
                if !name.is_empty() {
                    return rsterm_platform::get().truncate_label(name, 32);
                }
                self.core.user_at_host.clone()
            }
        }
    }

    pub fn tab_label(&self) -> String {
        self.activity_label().unwrap_or_else(|| self.idle_label())
    }

    pub fn sidebar_has_new_window(&self) -> bool {
        matches!(
            self.core.conn_type,
            ConnectionType::Local | ConnectionType::Ssh
        )
    }
}

pub fn normalize_paste_text(text: &str) -> String {
    text.replace("\r\n", "\n").replace('\r', "\n")
}

pub fn paste_payload(text: &str, bracketed: bool) -> Vec<u8> {
    let normalized = normalize_paste_text(text);
    if bracketed {
        let mut bytes = Vec::with_capacity(normalized.len() + 14);
        bytes.extend_from_slice(b"\x1b[200~");
        bytes.extend_from_slice(normalized.as_bytes());
        bytes.extend_from_slice(b"\x1b[201~");
        bytes
    } else {
        normalized.into_bytes()
    }
}

#[cfg(test)]
mod tests {
    use super::{normalize_paste_text, paste_payload};

    #[test]
    fn paste_normalizes_newlines_and_wraps_bracketed_mode() {
        assert_eq!(normalize_paste_text("a\r\nb\rc"), "a\nb\nc");
        assert_eq!(paste_payload("a\r\nb", false), b"a\nb");
        assert_eq!(paste_payload("a\r\nb", true), b"\x1b[200~a\nb\x1b[201~");
    }
}
