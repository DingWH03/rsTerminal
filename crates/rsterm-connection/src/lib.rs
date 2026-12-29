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
        let mut events = Vec::new();
        while let Ok(event) = self.receiver.try_recv() {
            if let ConnIn::StateChanged(s) = &event {
                self.state = s.clone()
            }
            events.push(event);
        }
        events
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
