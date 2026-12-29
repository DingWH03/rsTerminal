//! Drain pending connection bytes into a terminal session.

use rsterm_connection::{ConnIn, ConnectionState};
use rsterm_terminal::parser::TermEvent;

use crate::terminal::ActiveSession;

/// Split terminal bytes from connection events without touching session state.
///
/// Untagged data and data for the active logical port share the active terminal
/// stream. All other events retain their original order for stateful handling.
fn collect_terminal_data(events: Vec<ConnIn>, active_port: u8) -> (Vec<u8>, Vec<ConnIn>) {
    let mut terminal_data: Option<Vec<u8>> = None;
    let mut remaining = Vec::new();

    for event in events {
        match event {
            ConnIn::Data(data) => match &mut terminal_data {
                Some(buffer) => buffer.extend_from_slice(&data),
                None => terminal_data = Some(data),
            },
            ConnIn::PortData { port, data } if port == active_port => match &mut terminal_data {
                Some(buffer) => buffer.extend_from_slice(&data),
                None => terminal_data = Some(data),
            },
            event => remaining.push(event),
        }
    }

    (terminal_data.unwrap_or_default(), remaining)
}

/// Outcomes from draining / viewing a terminal connection (handled by the app/UI).
#[derive(Debug, Default)]
pub enum ConnectionViewAction {
    /// 无操作
    #[default]
    None,
    /// 关闭当前显示的终端会话
    CloseSession,
    /// 分屏模式下隐藏（最小化）当前窗格
    MinimizePane,
    /// 使用给定的已保存连接 ID 重新连接 SSH 会话
    Reconnect(String),
}

/// Result of one bounded connection drain step.
#[derive(Debug, Default)]
pub struct DrainOutcome {
    /// Terminal content, connection state or port state changed.
    pub changed: bool,
    /// More queued input remains buffered; the scheduler should run again
    /// immediately instead of waiting for the idle poll interval.
    pub more: bool,
}

/// 从连接中读取待处理的字节并应用到终端仿真器。
///
/// 返回 `true` 表示终端内容、连接状态或端口状态发生变化；metrics 是独立
/// 于终端帧的监控侧通道，只推进监控 revision，不触发终端帧失效。
pub fn drain_connection(session: &mut ActiveSession, action: &mut ConnectionViewAction) -> bool {
    drain_connection_budgeted(session, action, usize::MAX, usize::MAX).changed
}

/// Bounded variant used by the Engine tick scheduler so one noisy session
/// cannot monopolize the shared state lock in a single frame.
pub fn drain_connection_budgeted(
    session: &mut ActiveSession,
    action: &mut ConnectionViewAction,
    max_bytes: usize,
    max_events: usize,
) -> DrainOutcome {
    let mut updated = false;
    // Clear the coalescing flag before draining so output arriving while this
    // tick is processing triggers another immediate UI wake instead of being
    // dropped until the idle poll timer.
    session.core.handle.repaint.clear_repaint_pending();
    let (events, more) = session.core.handle.drain_limited(max_bytes, max_events);
    let (pty_data, remaining) = collect_terminal_data(events, session.core.active_port);
    for ev in remaining {
        match ev {
            ConnIn::PortsChanged(ports) => {
                session.set_connection_ports(ports);
                updated = true;
            }
            ConnIn::PortData { port, data } => {
                session.receive_inactive_port_data(port, &data);
                updated = true;
            }
            ConnIn::StateChanged(s) => {
                updated = true;
                match s {
                    ConnectionState::Error(e) => {
                        session.core.disconnect_message = Some(e);
                    }
                    ConnectionState::Lost(m) => {
                        session.core.disconnect_message = Some(m);
                    }
                    ConnectionState::Closed => {
                        session.core.disconnect_message = None;
                        *action = ConnectionViewAction::CloseSession;
                    }
                    ConnectionState::Connected => {
                        session.core.disconnect_message = None;
                    }
                    ConnectionState::Connecting => {}
                }
            }
            ConnIn::Data(_) => unreachable!("terminal data was collected above"),
        }
    }
    if !pty_data.is_empty() {
        session.core.terminal.write(&pty_data);
        updated = true;
    }
    for resp in session.core.terminal.drain_pending() {
        match resp {
            TermEvent::Response(data) => session.send_active(data),
            TermEvent::PtyResize { rows: _, cols: _ } => {}
        }
    }
    if let Some(cwd) = session.core.terminal.screen.cwd.as_deref()
        && !cwd.is_empty()
    {
        session.core.metrics.note_osc_cwd(Some(cwd));
    }
    for ev in session.core.metrics.drain_events() {
        let line = rsterm_remote::format_metrics_event(&ev);
        match &ev {
            rsterm_remote::MetricsEvent::Status(_) => {
                log::debug!("[remote-metrics] {line}");
            }
            _ => {
                log::info!("[remote-metrics] {line}");
            }
        }
        // Metrics events are a side channel for the host monitor. They
        // advance `SessionMetrics::revision`, not the terminal frame.
    }
    DrainOutcome {
        changed: updated,
        more,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use rsterm_connection::ConnectionPort;

    #[test]
    fn collect_terminal_data_merges_stream_and_active_port_bytes() {
        let events = vec![
            ConnIn::Data(b"hello ".to_vec()),
            ConnIn::PortData {
                port: 2,
                data: b"ignored".to_vec(),
            },
            ConnIn::PortData {
                port: 1,
                data: b"world".to_vec(),
            },
            ConnIn::Data(b"!".to_vec()),
        ];

        let (data, remaining) = collect_terminal_data(events, 1);

        assert_eq!(data, b"hello world!");
        assert_eq!(remaining.len(), 1);
        assert!(matches!(
            &remaining[0],
            ConnIn::PortData { port: 2, data } if data == b"ignored"
        ));
    }

    #[test]
    fn collect_terminal_data_preserves_control_event_order() {
        let ports = vec![ConnectionPort::terminal(3, "shell")];
        let events = vec![
            ConnIn::StateChanged(ConnectionState::Connecting),
            ConnIn::Data(Vec::new()),
            ConnIn::PortsChanged(ports),
            ConnIn::StateChanged(ConnectionState::Connected),
        ];

        let (data, remaining) = collect_terminal_data(events, 3);

        assert!(data.is_empty());
        assert_eq!(remaining.len(), 3);
        assert!(matches!(
            remaining[0],
            ConnIn::StateChanged(ConnectionState::Connecting)
        ));
        assert!(matches!(remaining[1], ConnIn::PortsChanged(_)));
        assert!(matches!(
            remaining[2],
            ConnIn::StateChanged(ConnectionState::Connected)
        ));
    }
}
