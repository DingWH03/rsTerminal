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
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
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

/// Bounded connection event sender. Blocking sends create natural backpressure
/// for PTY/SSH/serial/BLE readers when the UI/tick consumer falls behind.
#[derive(Clone)]
pub struct ConnSender {
    sender: std::sync::mpsc::SyncSender<ConnIn>,
    metrics: Arc<ConnQueueMetrics>,
}

#[derive(Default)]
struct ConnQueueMetrics {
    capacity: usize,
    queued_events: AtomicUsize,
    queued_bytes: AtomicUsize,
    peak_events: AtomicUsize,
    peak_bytes: AtomicUsize,
}

impl ConnQueueMetrics {
    fn reserve_send(&self, bytes: usize) {
        // Account before handing the event to the channel so a fast receiver
        // can never decrement before the matching increment is visible.
        let events = self.queued_events.fetch_add(1, Ordering::AcqRel) + 1;
        let total_bytes = self.queued_bytes.fetch_add(bytes, Ordering::AcqRel) + bytes;
        self.peak_events.fetch_max(events, Ordering::Relaxed);
        self.peak_bytes.fetch_max(total_bytes, Ordering::Relaxed);
    }

    fn cancel_send(&self, bytes: usize) {
        self.queued_events
            .try_update(Ordering::AcqRel, Ordering::Acquire, |value| {
                Some(value.saturating_sub(1))
            })
            .ok();
        self.queued_bytes
            .try_update(Ordering::AcqRel, Ordering::Acquire, |value| {
                Some(value.saturating_sub(bytes))
            })
            .ok();
    }

    fn record_recv(&self, bytes: usize) {
        if self.capacity == 0 {
            return;
        }
        self.queued_events
            .try_update(Ordering::AcqRel, Ordering::Acquire, |value| {
                Some(value.saturating_sub(1))
            })
            .ok();
        self.queued_bytes
            .try_update(Ordering::AcqRel, Ordering::Acquire, |value| {
                Some(value.saturating_sub(bytes))
            })
            .ok();
    }

    fn snapshot(&self) -> ConnectionQueueSnapshot {
        ConnectionQueueSnapshot {
            capacity: self.capacity,
            queued_events: self.queued_events.load(Ordering::Acquire),
            queued_bytes: self.queued_bytes.load(Ordering::Acquire),
            peak_events: self.peak_events.load(Ordering::Relaxed),
            peak_bytes: self.peak_bytes.load(Ordering::Relaxed),
        }
    }
}

/// Live pressure snapshot for one bounded connection input channel.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ConnectionQueueSnapshot {
    pub capacity: usize,
    pub queued_events: usize,
    pub queued_bytes: usize,
    pub peak_events: usize,
    pub peak_bytes: usize,
}

/// Combined channel + handle overflow stats for diagnostics.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ConnectionInputQueueStats {
    pub channel: ConnectionQueueSnapshot,
    pub pending_events: usize,
    pub pending_bytes: usize,
}

impl ConnectionInputQueueStats {
    pub fn total_events(&self) -> usize {
        self.channel
            .queued_events
            .saturating_add(self.pending_events)
    }

    pub fn total_bytes(&self) -> usize {
        self.channel.queued_bytes.saturating_add(self.pending_bytes)
    }
}

/// Receiving half paired with [`ConnSender`] so diagnostics can track queue
/// occupancy without draining or peeking into unconsumed terminal bytes.
pub struct ConnReceiver {
    receiver: std::sync::mpsc::Receiver<ConnIn>,
    metrics: Arc<ConnQueueMetrics>,
}

impl ConnReceiver {
    pub fn try_recv(&self) -> Result<ConnIn, std::sync::mpsc::TryRecvError> {
        let result = self.receiver.try_recv();
        if let Ok(event) = &result {
            self.metrics.record_recv(conn_in_payload_bytes(event));
        }
        result
    }

    pub fn recv(&self) -> Result<ConnIn, std::sync::mpsc::RecvError> {
        let result = self.receiver.recv();
        if let Ok(event) = &result {
            self.metrics.record_recv(conn_in_payload_bytes(event));
        }
        result
    }

    pub fn queue_snapshot(&self) -> ConnectionQueueSnapshot {
        self.metrics.snapshot()
    }
}

impl From<std::sync::mpsc::Receiver<ConnIn>> for ConnReceiver {
    fn from(receiver: std::sync::mpsc::Receiver<ConnIn>) -> Self {
        Self {
            receiver,
            metrics: Arc::new(ConnQueueMetrics::default()),
        }
    }
}

impl ConnSender {
    pub fn send(&self, event: ConnIn) -> Result<(), std::sync::mpsc::SendError<ConnIn>> {
        let bytes = conn_in_payload_bytes(&event);
        self.metrics.reserve_send(bytes);
        let result = self.sender.send(event);
        if result.is_err() {
            self.metrics.cancel_send(bytes);
        }
        result
    }

    pub fn queue_snapshot(&self) -> ConnectionQueueSnapshot {
        self.metrics.snapshot()
    }
}

fn conn_in_payload_bytes(event: &ConnIn) -> usize {
    match event {
        ConnIn::Data(data) | ConnIn::PortData { data, .. } => data.len(),
        ConnIn::PortsChanged(_) | ConnIn::StateChanged(_) => 0,
    }
}

/// Maximum queued connection events; combined with drain budgets this keeps
/// unconsumed terminal output bounded without dropping bytes.
pub const CONN_OUTPUT_QUEUE_CAPACITY: usize = 64;

pub fn conn_event_channel() -> (ConnSender, ConnReceiver) {
    let metrics = Arc::new(ConnQueueMetrics {
        capacity: CONN_OUTPUT_QUEUE_CAPACITY,
        ..Default::default()
    });
    let (sender, receiver) = std::sync::mpsc::sync_channel(CONN_OUTPUT_QUEUE_CAPACITY);
    (
        ConnSender {
            sender,
            metrics: Arc::clone(&metrics),
        },
        ConnReceiver { receiver, metrics },
    )
}

pub fn emit_conn_data(from: &ConnSender, repaint: &RepaintNotifier, data: Vec<u8>) {
    if from.send(ConnIn::Data(data)).is_ok() {
        repaint.request_repaint();
    }
}

pub fn emit_conn_port_data(from: &ConnSender, repaint: &RepaintNotifier, port: u8, data: Vec<u8>) {
    if from.send(ConnIn::PortData { port, data }).is_ok() {
        repaint.request_repaint();
    }
}

pub fn emit_conn_state(from: &ConnSender, repaint: &RepaintNotifier, state: ConnectionState) {
    if from.send(ConnIn::StateChanged(state)).is_ok() {
        repaint.request_repaint();
    }
}

pub fn emit_conn_ports_changed(
    from: &ConnSender,
    repaint: &RepaintNotifier,
    ports: Vec<ConnectionPort>,
) {
    if from.send(ConnIn::PortsChanged(ports)).is_ok() {
        repaint.request_repaint();
    }
}

pub struct ConnectionHandle {
    pub sender: std::sync::mpsc::Sender<ConnOut>,
    pub receiver: ConnReceiver,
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
    pub fn new<R: Into<ConnReceiver>>(
        sender: std::sync::mpsc::Sender<ConnOut>,
        receiver: R,
        reader_thread: std::thread::JoinHandle<()>,
        writer_thread: std::thread::JoinHandle<()>,
        repaint: RepaintNotifier,
    ) -> Self {
        Self {
            sender,
            receiver: receiver.into(),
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

    pub fn input_queue_stats(&self) -> ConnectionInputQueueStats {
        let pending_bytes = self
            .pending_in
            .iter()
            .map(conn_in_payload_bytes)
            .sum::<usize>();
        ConnectionInputQueueStats {
            channel: self.receiver.queue_snapshot(),
            pending_events: self.pending_in.len(),
            pending_bytes,
        }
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
    fn bounded_connection_queue_applies_backpressure_without_dropping() {
        let (out_tx, _out_rx) = std::sync::mpsc::channel();
        let (in_tx, in_rx) = conn_event_channel();
        let mut handle = ConnectionHandle::new(
            out_tx,
            in_rx,
            std::thread::spawn(|| {}),
            std::thread::spawn(|| {}),
            RepaintNotifier::default(),
        );
        for index in 0..CONN_OUTPUT_QUEUE_CAPACITY {
            in_tx
                .send(ConnIn::Data(vec![index as u8]))
                .expect("fill queue");
        }
        let full = handle.input_queue_stats();
        assert_eq!(full.channel.capacity, CONN_OUTPUT_QUEUE_CAPACITY);
        assert_eq!(full.channel.queued_events, CONN_OUTPUT_QUEUE_CAPACITY);
        assert_eq!(full.channel.queued_bytes, CONN_OUTPUT_QUEUE_CAPACITY);
        assert_eq!(full.channel.peak_events, CONN_OUTPUT_QUEUE_CAPACITY);
        let (done_tx, done_rx) = std::sync::mpsc::channel();
        let producer = std::thread::spawn(move || {
            let result = in_tx.send(ConnIn::Data(vec![99]));
            let _ = done_tx.send(result.is_ok());
        });
        std::thread::sleep(std::time::Duration::from_millis(60));
        assert!(
            matches!(
                done_rx.try_recv(),
                Err(std::sync::mpsc::TryRecvError::Empty)
            ),
            "producer should block while queue is full"
        );
        let (first, _) = handle.drain_limited(1, 1);
        assert_eq!(first.len(), 1);
        assert!(
            done_rx
                .recv_timeout(std::time::Duration::from_secs(2))
                .expect("producer resumes")
        );
        // The drained event is consumed; the resumed producer refills the slot
        // while `drain_limited` may retain at most one lookahead event.
        let after_drain = handle.input_queue_stats();
        assert!(after_drain.channel.queued_events <= CONN_OUTPUT_QUEUE_CAPACITY);
        assert!(after_drain.pending_events <= 1);
        assert!(after_drain.total_events() <= CONN_OUTPUT_QUEUE_CAPACITY + 1);
        producer.join().unwrap();
        let mut seen = vec![0u8];
        while !handle.pending_in.is_empty() || handle.receiver.try_recv().is_ok() {
            let (mut events, _) = handle.drain_limited(usize::MAX, usize::MAX);
            for event in events.drain(..) {
                if let ConnIn::Data(data) = event {
                    seen.extend(data);
                }
            }
        }
        assert_eq!(seen.last().copied(), Some(99));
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
