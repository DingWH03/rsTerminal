//! Transport and connection layer for rsTerminal.
//!
//! This crate owns the byte-stream transports and their lifecycle without any
//! UI dependency:
//!
//! - [`local`] — local PTY shells and process creation.
//! - [`ssh`] / [`ssh_auth`] / [`ssh_keys`] — SSH sessions, authentication and keys.
//! - [`sftp_endpoint`] / [`sftp_mux`] — multiplexed SFTP operations over one SSH channel.
//! - [`serial`] / [`ble`] — serial port and Bluetooth LE transports.
//! - [`params`] — normalized connection parameter structs shared by callers.
//!
//! All transports produce [`ConnIn`] / consume [`ConnOut`] events through
//! [`ConnectionHandle`], keeping the session runtime and Flutter bridge
//! independent from concrete transport implementations.

pub mod ble;
pub mod enumeration;
pub mod forward;
pub mod host_keys;
pub mod local;
pub mod params;
pub mod pty_burst;
pub mod serial;
pub mod sftp_endpoint;
pub mod sftp_mux;
pub mod shell_integration;
pub mod ssh;
pub mod ssh_auth;
pub mod ssh_config;
pub mod ssh_keys;
pub mod winchg;

pub use params::{
    BleConnectParams, JumpHostSpec, LocalConnectParams, PortForwardKind, PortForwardSpec,
    SerialConnectParams, SshConnectParams,
};
pub use sftp_endpoint::{
    SftpDirEntry, SftpEndpoint, SftpProgress, SftpRequest, SftpStatInfo, SftpStatus,
};

use std::collections::VecDeque;
use std::fmt;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

type ResizeSlot = Arc<Mutex<Option<(u16, u16)>>>;

#[derive(Debug, Clone)]
pub enum ConnectionState {
    Connecting,
    Connected,
    /// Normal end: shell exit (EOF), Ctrl+D, user closed the tab.
    Closed,
    /// Link dropped without a clean EOF (network reset, broken pipe, etc.).
    Lost(String),
    /// Failed to connect or authenticate.
    Error(String),
}

impl fmt::Display for ConnectionState {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ConnectionState::Connecting => write!(f, "Connecting..."),
            ConnectionState::Connected => write!(f, "Connected"),
            ConnectionState::Closed => write!(f, "Closed"),
            ConnectionState::Lost(m) => write!(f, "Lost: {m}"),
            ConnectionState::Error(e) => write!(f, "Error: {e}"),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ConnectionPortKind {
    Terminal,
    Serial,
    Log,
    Shell,
    Command,
    Control,
    FileTransfer,
    Unknown,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ConnectionPort {
    pub port: u8,
    pub name: String,
    pub kind: ConnectionPortKind,
    pub read_only: bool,
    pub write_only: bool,
}

impl ConnectionPort {
    pub fn terminal(port: u8, name: impl Into<String>) -> Self {
        Self {
            port,
            name: name.into(),
            kind: ConnectionPortKind::Terminal,
            read_only: false,
            write_only: false,
        }
    }

    pub fn serial(port: u8, name: impl Into<String>) -> Self {
        Self {
            port,
            name: name.into(),
            kind: ConnectionPortKind::Serial,
            read_only: false,
            write_only: false,
        }
    }
}

#[derive(Debug, Clone)]
pub enum ConnIn {
    Data(Vec<u8>),
    /// A connection can expose multiple logical terminal/serial ports over one transport.
    PortsChanged(Vec<ConnectionPort>),
    /// Data tagged with a logical port. BLE multi-UART and future mux transports use this.
    PortData {
        port: u8,
        data: Vec<u8>,
    },
    StateChanged(ConnectionState),
}

#[derive(Debug, Clone)]
pub enum ConnOut {
    Data(Vec<u8>),
    /// Write bytes to a logical port. Transports that do not support ports treat port 0 as Data.
    PortData {
        port: u8,
        data: Vec<u8>,
    },
    Resize(u16, u16),
    /// Re-deliver SIGWINCH without changing winsize (ncurses full refresh after resize).
    Winch,
    Close,
}

/// Wakes the UI event loop when connection I/O threads receive terminal output.
///
/// Inject a wake callback from the app/ui boundary (e.g. `ctx.request_repaint`).
#[derive(Clone, Default)]
pub struct RepaintNotifier(Arc<RepaintNotifierInner>);

struct RepaintNotifierInner {
    wake: Mutex<Option<Arc<dyn Fn() + Send + Sync>>>,
    /// Coalesce bursty PTY output (e.g. long shell history redraw) into one repaint per frame.
    repaint_pending: AtomicBool,
}

impl Default for RepaintNotifierInner {
    fn default() -> Self {
        Self {
            wake: Mutex::new(None),
            repaint_pending: AtomicBool::new(false),
        }
    }
}

impl RepaintNotifier {
    pub fn set_wake(&self, wake: impl Fn() + Send + Sync + 'static) {
        if let Ok(mut guard) = self.0.wake.lock() {
            *guard = Some(Arc::new(wake));
        }
    }

    pub fn request_repaint(&self) {
        if self
            .0
            .repaint_pending
            .compare_exchange(false, true, Ordering::AcqRel, Ordering::Relaxed)
            .is_err()
        {
            return;
        }
        if let Ok(guard) = self.0.wake.lock() {
            if let Some(wake) = guard.as_ref() {
                wake();
            } else {
                self.0.repaint_pending.store(false, Ordering::Release);
            }
        }
    }

    /// Allow another repaint after the UI has drained pending PTY data.
    pub fn clear_repaint_pending(&self) {
        self.0.repaint_pending.store(false, Ordering::Release);
    }
}

pub fn emit_conn_data(
    from: &std::sync::mpsc::Sender<ConnIn>,
    repaint: &RepaintNotifier,
    data: Vec<u8>,
) {
    if from.send(ConnIn::Data(data)).is_ok() {
        repaint.request_repaint();
    }
}

pub fn emit_conn_port_data(
    from: &std::sync::mpsc::Sender<ConnIn>,
    repaint: &RepaintNotifier,
    port: u8,
    data: Vec<u8>,
) {
    if from.send(ConnIn::PortData { port, data }).is_ok() {
        repaint.request_repaint();
    }
}

pub fn emit_conn_state(
    from: &std::sync::mpsc::Sender<ConnIn>,
    repaint: &RepaintNotifier,
    state: ConnectionState,
) {
    if from.send(ConnIn::StateChanged(state)).is_ok() {
        repaint.request_repaint();
    }
}

pub fn emit_conn_ports_changed(
    from: &std::sync::mpsc::Sender<ConnIn>,
    repaint: &RepaintNotifier,
    ports: Vec<ConnectionPort>,
) {
    if from.send(ConnIn::PortsChanged(ports)).is_ok() {
        repaint.request_repaint();
    }
}

pub struct ConnectionHandle {
    pub sender: std::sync::mpsc::Sender<ConnOut>,
    pub receiver: std::sync::mpsc::Receiver<ConnIn>,
    pub state: ConnectionState,
    pub repaint: RepaintNotifier,
    /// Local PTY shell PID (for tab foreground process label).
    pub shell_pid: Option<u32>,
    /// Local PTY: latest pending resize consumed by the writer thread without blocking callers.
    resize_slot: Option<ResizeSlot>,
    /// Input events read from the channel beyond a bounded drain budget.
    pending_in: VecDeque<ConnIn>,
    _reader_thread: Option<std::thread::JoinHandle<()>>,
    _writer_thread: Option<std::thread::JoinHandle<()>>,
    _pty_child: Option<Box<dyn portable_pty::Child + Send + Sync>>,
}

impl ConnectionHandle {
    pub fn new(
        sender: std::sync::mpsc::Sender<ConnOut>,
        receiver: std::sync::mpsc::Receiver<ConnIn>,
        reader_thread: std::thread::JoinHandle<()>,
        writer_thread: std::thread::JoinHandle<()>,
        repaint: RepaintNotifier,
    ) -> Self {
        Self {
            sender,
            receiver,
            state: ConnectionState::Connecting,
            repaint,
            shell_pid: None,
            resize_slot: None,
            pending_in: VecDeque::new(),
            _reader_thread: Some(reader_thread),
            _writer_thread: Some(writer_thread),
            _pty_child: None,
        }
    }

    pub fn with_pty_child(mut self, child: Box<dyn portable_pty::Child + Send + Sync>) -> Self {
        self.shell_pid = child.process_id();
        self._pty_child = Some(child);
        self
    }

    pub fn with_resize_slot(mut self, slot: ResizeSlot) -> Self {
        self.resize_slot = Some(slot);
        self
    }

    pub fn send(&self, data: Vec<u8>) {
        let _ = self.sender.send(ConnOut::Data(data));
    }

    pub fn send_to_port(&self, port: u8, data: Vec<u8>) {
        if port == 0 {
            let _ = self.sender.send(ConnOut::Data(data));
        } else {
            let _ = self.sender.send(ConnOut::PortData { port, data });
        }
    }

    pub fn resize(&self, rows: u16, cols: u16) {
        if let Some(slot) = &self.resize_slot
            && let Ok(mut pending) = slot.lock()
        {
            *pending = Some((rows, cols));
            return;
        }
        let _ = self.sender.send(ConnOut::Resize(rows, cols));
    }

    /// Ask the PTY writer to signal SIGWINCH again (htop/ncurses may need this after the grid catches up).
    pub fn signal_winch(&self) {
        let _ = self.sender.send(ConnOut::Winch);
    }

    pub fn close(&self) {
        let _ = self.sender.send(ConnOut::Close);
    }

    pub fn drain(&mut self) -> Vec<ConnIn> {
        self.drain_limited(usize::MAX, usize::MAX).0
    }

    /// Drain pending connection events with byte/event budgets.
    ///
    /// Returns `(events, truncated)`. When more data is already queued, the
    /// leftover is kept in arrival order and `truncated` tells the caller to
    /// schedule another wake immediately. Bounding each tick keeps one noisy
    /// terminal (large paste/build log/TUI redraw) from monopolizing the shared
    /// engine lock while still making forward progress.
    pub fn drain_limited(&mut self, max_bytes: usize, max_events: usize) -> (Vec<ConnIn>, bool) {
        let max_events = max_events.max(1);
        let mut events = Vec::new();
        let mut bytes = 0usize;
        let mut truncated = false;

        loop {
            let next = if let Some(event) = self.pending_in.pop_front() {
                Some(event)
            } else {
                self.receiver.try_recv().ok()
            };
            let Some(event) = next else {
                break;
            };
            let cost = match &event {
                ConnIn::Data(data) => data.len(),
                ConnIn::PortData { data, .. } => data.len(),
                _ => 0,
            };
            if !events.is_empty()
                && (events.len() >= max_events || bytes.saturating_add(cost) > max_bytes)
            {
                self.pending_in.push_front(event);
                truncated = true;
                break;
            }
            if let ConnIn::StateChanged(state) = &event {
                self.state = state.clone();
            }
            bytes = bytes.saturating_add(cost);
            events.push(event);
            if events.len() >= max_events {
                if !self.pending_in.is_empty() {
                    truncated = true;
                    break;
                }
                if let Ok(extra) = self.receiver.try_recv() {
                    self.pending_in.push_back(extra);
                    truncated = true;
                }
                break;
            }
        }

        (events, truncated)
    }
}

impl Drop for ConnectionHandle {
    fn drop(&mut self) {
        let _ = self.sender.send(ConnOut::Close);
        // Do not join I/O threads here: blocking read/write on PTY/SSH can freeze UI shutdown.
        drop(self._writer_thread.take());
        drop(self._reader_thread.take());
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    #[test]
    fn repaint_notifier_coalesces_until_cleared() {
        let wake = RepaintNotifier::default();
        let calls = Arc::new(AtomicUsize::new(0));
        let thread_calls = Arc::clone(&calls);
        wake.set_wake(move || {
            thread_calls.fetch_add(1, Ordering::SeqCst);
        });
        wake.request_repaint();
        wake.request_repaint();
        wake.request_repaint();
        assert_eq!(calls.load(Ordering::SeqCst), 1);
        wake.clear_repaint_pending();
        wake.request_repaint();
        assert_eq!(calls.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn drain_limited_preserves_order_and_reports_backlog() {
        let (out_tx, _out_rx) = std::sync::mpsc::channel();
        let (in_tx, in_rx) = std::sync::mpsc::channel();
        let mut handle = ConnectionHandle::new(
            out_tx,
            in_rx,
            std::thread::spawn(|| {}),
            std::thread::spawn(|| {}),
            RepaintNotifier::default(),
        );
        in_tx
            .send(ConnIn::Data(vec![b'a'; 12]))
            .expect("enqueue first chunk");
        in_tx
            .send(ConnIn::StateChanged(ConnectionState::Connected))
            .expect("enqueue state");
        in_tx
            .send(ConnIn::Data(vec![b'b'; 12]))
            .expect("enqueue second chunk");

        let (first, truncated) = handle.drain_limited(12, 8);
        assert!(truncated);
        assert_eq!(first.len(), 2);
        assert!(matches!(&first[0], ConnIn::Data(data) if data == &vec![b'a'; 12]));
        assert!(matches!(
            first[1],
            ConnIn::StateChanged(ConnectionState::Connected)
        ));
        assert!(matches!(handle.state, ConnectionState::Connected));

        let (second, truncated) = handle.drain_limited(12, 8);
        assert!(!truncated);
        assert_eq!(second.len(), 1);
        assert!(matches!(&second[0], ConnIn::Data(data) if data == &vec![b'b'; 12]));

        // Event count limit also defers zero-cost control events in order.
        let (out_tx, _out_rx) = std::sync::mpsc::channel();
        let (in_tx, in_rx) = std::sync::mpsc::channel();
        let mut handle = ConnectionHandle::new(
            out_tx,
            in_rx,
            std::thread::spawn(|| {}),
            std::thread::spawn(|| {}),
            RepaintNotifier::default(),
        );
        in_tx.send(ConnIn::Data(vec![1])).expect("enqueue data");
        in_tx
            .send(ConnIn::StateChanged(ConnectionState::Lost("x".into())))
            .expect("enqueue state");
        let (first, truncated) = handle.drain_limited(usize::MAX, 1);
        assert!(truncated);
        assert_eq!(first.len(), 1);
        assert!(matches!(handle.state, ConnectionState::Connecting));
        let (second, truncated) = handle.drain_limited(usize::MAX, 1);
        assert!(!truncated);
        assert_eq!(second.len(), 1);
        assert!(matches!(handle.state, ConnectionState::Lost(_)));
    }

    #[test]
    fn resize_slot_is_non_blocking_and_keeps_latest_value() {
        let (out_tx, _out_rx) = std::sync::mpsc::channel();
        let (_in_tx, in_rx) = std::sync::mpsc::channel();
        let slot = Arc::new(Mutex::new(None));
        let handle = ConnectionHandle::new(
            out_tx,
            in_rx,
            std::thread::spawn(|| {}),
            std::thread::spawn(|| {}),
            RepaintNotifier::default(),
        )
        .with_resize_slot(Arc::clone(&slot));
        handle.resize(24, 80);
        handle.resize(30, 120);
        assert_eq!(*slot.lock().unwrap(), Some((30, 120)));
    }
}
