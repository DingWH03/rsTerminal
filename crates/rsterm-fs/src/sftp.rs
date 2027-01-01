use std::path::Path;
use std::sync::mpsc;
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread::{self, JoinHandle};
use std::time::Duration;

use russh::client::{self, Handle};
use russh_sftp::client::SftpSession;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::time::timeout;

use crate::FileEntry;
use crate::entry_info::EntryInfo;
use crate::transfer_progress::ByteProgress;
use rsterm_connection::JumpHostSpec;
use rsterm_connection::RepaintNotifier;
pub use rsterm_connection::sftp_endpoint::DiskUsageResult;
use rsterm_connection::sftp_endpoint::{
    SftpDirEntry, SftpEndpoint, SftpProgress, SftpRequest, SftpStatInfo, SftpStatus,
    mark_connected, mark_error,
};
use rsterm_connection::sftp_mux;
use rsterm_connection::ssh_auth::{ResolvedSshAuth, SshAuthOutcome, authenticate_handle};

pub struct SftpClient {
    req_tx: mpsc::Sender<SftpRequest>,
    _thread: JoinHandle<()>,
    status: Arc<Mutex<SftpStatus>>,
    /// Kept so callers can refresh the notifier context later if needed.
    #[allow(dead_code)]
    repaint: Option<RepaintNotifier>,
}

struct SftpSshClient {
    host: String,
    port: u16,
    rejection: Arc<Mutex<Option<String>>>,
}

impl client::Handler for SftpSshClient {
    type Error = russh::Error;

    async fn check_server_key(
        &mut self,
        server_public_key: &russh::keys::PublicKeyOrCertificate,
    ) -> Result<bool, Self::Error> {
        let key = server_public_key.public_key();
        match rsterm_connection::host_keys::verify_server_key(&self.host, self.port, &key) {
            Ok(()) => Ok(true),
            Err(message) => {
                if let Ok(mut slot) = self.rejection.lock() {
                    *slot = Some(message);
                }
                Ok(false)
            }
        }
    }
}

impl SftpProgress for ByteProgress {
    fn is_cancelled(&self) -> bool {
        ByteProgress::is_cancelled(self)
    }

    fn add_bytes(&self, n: u64, label: &str) {
        ByteProgress::add_bytes(self, n, label)
    }

    fn set_label(&self, label: &str) {
        ByteProgress::set_label(self, label)
    }

    fn begin_file(&self, name: &str, total: u64) {
        ByteProgress::begin_file(self, name, total);
    }

    fn finish_file(&self, state: &str) {
        ByteProgress::finish_file(self, state);
    }

    fn begin_file_token(&self, name: &str, total: u64) -> usize {
        ByteProgress::begin_file_token(self, name, total)
    }

    fn add_bytes_token(&self, token: usize, n: u64, label: &str) {
        ByteProgress::add_file_bytes(self, token, n, label);
    }

    fn finish_file_token(&self, token: usize, state: &str) {
        ByteProgress::finish_file_token(self, token, state);
    }
}

fn lock_status(status: &Mutex<SftpStatus>) -> MutexGuard<'_, SftpStatus> {
    status
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

fn file_entry_from(e: SftpDirEntry) -> FileEntry {
    let permissions = e.permissions.map(|mode| {
        let perms = crate::entry_info::format_unix_permissions(mode);
        if e.is_symlink {
            format!("l{perms}")
        } else {
            perms
        }
    });
    FileEntry {
        name: e.name,
        is_dir: e.is_dir,
        is_symlink: e.is_symlink,
        size: e.size,
        modified: e.modified,
        permissions,
        owner: e.owner,
        group: e.group,
    }
}

/// Async receiver that maps connection-layer SFTP entries to fs entries on
/// the caller thread without spawning an OS thread per directory request.
pub struct ListDirReceiver {
    rx: mpsc::Receiver<Result<Vec<SftpDirEntry>, String>>,
}

impl ListDirReceiver {
    pub fn try_recv(&self) -> Result<Result<Vec<FileEntry>, String>, mpsc::TryRecvError> {
        match self.rx.try_recv() {
            Ok(Ok(entries)) => Ok(Ok(entries.into_iter().map(file_entry_from).collect())),
            Ok(Err(error)) => Ok(Err(error)),
            Err(error) => Err(error),
        }
    }

    pub fn recv(&self) -> Result<Result<Vec<FileEntry>, String>, mpsc::RecvError> {
        self.rx
            .recv()
            .map(|result| result.map(|entries| entries.into_iter().map(file_entry_from).collect()))
    }
}

fn entry_info_from(s: SftpStatInfo) -> EntryInfo {
    EntryInfo {
        path: s.path,
        name: s.name,
        kind: s.kind,
        size: s.size,
        permissions: s.permissions,
        owner: s.owner,
        group: s.group,
        can_chmod: s.mode.is_some(),
        can_chown: s.mode.is_some(),
        mode: s.mode,
        modified: s.modified,
    }
}

fn as_progress(p: Option<Arc<ByteProgress>>) -> Option<Arc<dyn SftpProgress>> {
    p.map(|p| p as Arc<dyn SftpProgress>)
}

/// Wait for an SFTP worker reply without a deadline on the whole operation.
/// Each underlying SFTP request is bounded by the session request timeout, and
/// transfer loops report errors or respect cancellation as they make progress,
/// so large uploads/downloads over slow links are not cut off by total age.
fn await_reply<T>(rx: mpsc::Receiver<Result<T, String>>) -> Result<T, String> {
    match rx.recv() {
        Ok(result) => result,
        Err(_) => Err("SFTP operation stopped".to_string()),
    }
}

impl SftpClient {
    pub fn connect(
        host: impl Into<String>,
        port: u16,
        auth: ResolvedSshAuth,
        jump_hosts: Vec<JumpHostSpec>,
        repaint: Option<RepaintNotifier>,
    ) -> Result<Self, String> {
        let host = host.into();
        if auth.username.is_empty() {
            return Err("SSH user not configured".to_string());
        }

        let (req_tx, req_rx) = mpsc::channel();
        let status: Arc<Mutex<SftpStatus>> = Arc::new(Mutex::new(SftpStatus::Connecting));
        let thread_status = status.clone();
        let thread_repaint = repaint.clone();
        let thread = thread::spawn(move || {
            if let Err(e) = sftp_worker(
                &host,
                port,
                auth,
                jump_hosts,
                req_rx,
                thread_status,
                thread_repaint,
            ) {
                log::error!("SFTP worker ended: {e}");
            }
        });

        Ok(Self {
            req_tx,
            _thread: thread,
            status,
            repaint,
        })
    }

    /// Wrap a shared-session SFTP endpoint from `connection::ssh`.
    pub fn from_endpoint(endpoint: SftpEndpoint) -> Self {
        Self {
            req_tx: endpoint.request_tx,
            _thread: thread::spawn(|| {}),
            status: endpoint.status,
            repaint: Some(endpoint.repaint),
        }
    }

    /// Attach a wake callback to this client's connection notifier.
    pub fn set_wake(&self, wake: impl Fn() + Send + Sync + 'static) {
        if let Some(repaint) = &self.repaint {
            repaint.set_wake(wake);
        }
    }

    /// Allow another wake after the UI has polled this client's pending work.
    pub fn clear_repaint_pending(&self) {
        if let Some(repaint) = &self.repaint {
            repaint.clear_repaint_pending();
        }
    }

    pub fn is_connected(&self) -> bool {
        matches!(*lock_status(&self.status), SftpStatus::Connected)
    }

    pub fn is_connecting(&self) -> bool {
        matches!(*lock_status(&self.status), SftpStatus::Connecting)
    }

    pub fn connection_error(&self) -> Option<String> {
        match &*lock_status(&self.status) {
            SftpStatus::Error(e) => Some(e.clone()),
            _ => None,
        }
    }

    fn call_unit(
        &self,
        build: impl FnOnce(mpsc::SyncSender<Result<(), String>>) -> SftpRequest,
    ) -> Result<(), String> {
        let rx = self.begin_unit(build)?;
        await_reply(rx)
    }

    fn begin_unit(
        &self,
        build: impl FnOnce(mpsc::SyncSender<Result<(), String>>) -> SftpRequest,
    ) -> Result<mpsc::Receiver<Result<(), String>>, String> {
        let (tx, rx) = mpsc::sync_channel(1);
        self.req_tx
            .send(build(tx))
            .map_err(|_| "SFTP thread stopped".to_string())?;
        Ok(rx)
    }

    fn begin_string(
        &self,
        build: impl FnOnce(mpsc::SyncSender<Result<String, String>>) -> SftpRequest,
    ) -> Result<mpsc::Receiver<Result<String, String>>, String> {
        let (tx, rx) = mpsc::sync_channel(1);
        self.req_tx
            .send(build(tx))
            .map_err(|_| "SFTP thread stopped".to_string())?;
        Ok(rx)
    }

    pub fn begin_home_dir(&self) -> Result<mpsc::Receiver<Result<String, String>>, String> {
        self.begin_string(|reply| SftpRequest::Home { reply })
    }

    pub fn begin_list_dir(&self, path: &str) -> Result<ListDirReceiver, String> {
        let (tx, rx) = mpsc::sync_channel(1);
        self.req_tx
            .send(SftpRequest::List {
                path: path.to_string(),
                reply: tx,
            })
            .map_err(|_| "SFTP thread stopped".to_string())?;
        Ok(ListDirReceiver { rx })
    }

    pub fn home_dir(&self) -> Result<String, String> {
        let rx = self.begin_home_dir()?;
        await_reply(rx)
    }

    pub fn list_dir(&self, path: &str) -> Result<Vec<FileEntry>, String> {
        let rx = self.begin_list_dir(path)?;
        rx.recv()
            .unwrap_or_else(|_| Err("SFTP operation stopped".into()))
    }

    pub fn upload(&self, local: &Path, remote: &str) -> Result<(), String> {
        self.upload_with_progress(local, remote, None, "")
    }

    pub fn upload_with_progress(
        &self,
        local: &Path,
        remote: &str,
        progress: Option<Arc<ByteProgress>>,
        label: &str,
    ) -> Result<(), String> {
        self.call_unit(|reply| SftpRequest::Upload {
            local: local.to_path_buf(),
            remote: remote.to_string(),
            progress: as_progress(progress),
            label: label.to_string(),
            reply,
        })
    }

    pub fn download(&self, remote: &str, local: &Path) -> Result<(), String> {
        self.download_with_progress(remote, local, None, "")
    }

    pub fn download_with_progress(
        &self,
        remote: &str,
        local: &Path,
        progress: Option<Arc<ByteProgress>>,
        label: &str,
    ) -> Result<(), String> {
        self.download_with_sftp_progress(remote, local, as_progress(progress), label)
    }

    pub fn download_with_sftp_progress(
        &self,
        remote: &str,
        local: &Path,
        progress: Option<Arc<dyn SftpProgress>>,
        label: &str,
    ) -> Result<(), String> {
        self.call_unit(|reply| SftpRequest::Download {
            remote: remote.to_string(),
            local: local.to_path_buf(),
            progress,
            label: label.to_string(),
            reply,
        })
    }

    pub fn read_bytes(&self, path: &str, max_bytes: u64) -> Result<Vec<u8>, String> {
        let (tx, rx) = mpsc::sync_channel(1);
        self.req_tx
            .send(SftpRequest::ReadBytes {
                path: path.to_string(),
                max_bytes,
                reply: tx,
            })
            .map_err(|_| "SFTP thread stopped".to_string())?;
        await_reply(rx)
    }

    pub fn read_bytes_with_progress(
        &self,
        path: &str,
        max_bytes: u64,
        progress: Option<Arc<dyn SftpProgress>>,
    ) -> Result<Vec<u8>, String> {
        let (tx, rx) = mpsc::sync_channel(1);
        self.req_tx
            .send(SftpRequest::ReadBytesProgress {
                path: path.to_string(),
                max_bytes,
                progress,
                reply: tx,
            })
            .map_err(|_| "SFTP thread stopped".to_string())?;
        await_reply(rx)
    }

    pub fn file_probe(&self, path: &str) -> Result<(bool, u64), String> {
        let (tx, rx) = mpsc::sync_channel(1);
        self.req_tx
            .send(SftpRequest::FileProbe {
                path: path.to_string(),
                reply: tx,
            })
            .map_err(|_| "SFTP thread stopped".to_string())?;
        await_reply(rx)
    }

    pub fn open_read_stream(&self, stream_id: &str, path: &str) -> Result<(), String> {
        self.call_unit(|reply| SftpRequest::OpenReadStream {
            stream_id: stream_id.to_string(),
            path: path.to_string(),
            reply,
        })
    }

    pub fn read_stream(&self, stream_id: &str, max_bytes: u64) -> Result<Vec<u8>, String> {
        let (tx, rx) = mpsc::sync_channel(1);
        self.req_tx
            .send(SftpRequest::ReadStream {
                stream_id: stream_id.to_string(),
                max_bytes,
                reply: tx,
            })
            .map_err(|_| "SFTP thread stopped".to_string())?;
        await_reply(rx)
    }

    /// Fire-and-forget close for a persistent drag read stream.
    pub fn close_read_stream(&self, stream_id: &str) {
        let _ = self.req_tx.send(SftpRequest::CloseReadStream {
            stream_id: stream_id.to_string(),
        });
    }

    pub fn write_bytes(&self, path: &str, data: &[u8]) -> Result<(), String> {
        self.call_unit(|reply| SftpRequest::WriteBytes {
            remote: path.to_string(),
            data: data.to_vec(),
            reply,
        })
    }

    pub fn entry_info(&self, path: &str) -> Result<EntryInfo, String> {
        let (tx, rx) = mpsc::sync_channel(1);
        self.req_tx
            .send(SftpRequest::Stat {
                path: path.to_string(),
                reply: tx,
            })
            .map_err(|_| "SFTP thread stopped".to_string())?;
        await_reply(rx).map(entry_info_from)
    }

    pub fn path_bytes(&self, path: &str) -> Result<u64, String> {
        let (tx, rx) = mpsc::sync_channel(1);
        self.req_tx
            .send(SftpRequest::PathBytes {
                path: path.to_string(),
                reply: tx,
            })
            .map_err(|_| "SFTP thread stopped".to_string())?;
        await_reply(rx)
    }

    pub fn remove(&self, path: &str, is_dir: bool) -> Result<(), String> {
        self.call_unit(|reply| SftpRequest::Remove {
            path: path.to_string(),
            is_dir,
            reply,
        })
    }

    pub fn mkdir(&self, path: &str) -> Result<(), String> {
        self.call_unit(|reply| SftpRequest::Mkdir {
            path: path.to_string(),
            reply,
        })
    }

    pub fn rename(&self, from: &str, to: &str) -> Result<(), String> {
        self.call_unit(|reply| SftpRequest::Rename {
            from: from.to_string(),
            to: to.to_string(),
            reply,
        })
    }

    pub fn set_metadata(
        &self,
        path: &str,
        permissions: Option<u32>,
        owner: Option<String>,
        group: Option<String>,
    ) -> Result<(), String> {
        self.call_unit(|reply| SftpRequest::SetMetadata {
            path: path.to_string(),
            permissions,
            owner,
            group,
            reply,
        })
    }

    pub fn begin_disk_usage(&self, path: &str) -> Result<mpsc::Receiver<DiskUsageResult>, String> {
        let (tx, rx) = mpsc::sync_channel(1);
        self.req_tx
            .send(SftpRequest::DiskUsage {
                path: path.to_string(),
                reply: tx,
            })
            .map_err(|_| "SFTP thread stopped".to_string())?;
        Ok(rx)
    }

    pub fn disk_usage(&self, path: &str) -> Result<(u64, u64), String> {
        let rx = self.begin_disk_usage(path)?;
        await_reply(rx)
    }
}

impl Drop for SftpClient {
    fn drop(&mut self) {
        let _ = self.req_tx.send(SftpRequest::Shutdown);
    }
}

#[allow(clippy::too_many_arguments)]
fn spawn_sftp_task<F>(rt: &tokio::runtime::Runtime, tasks: &mut tokio::task::JoinSet<()>, future: F)
where
    F: std::future::Future<Output = ()> + Send + 'static,
{
    tasks.spawn_on(future, rt.handle());
}

fn sftp_worker(
    host: &str,
    port: u16,
    auth: ResolvedSshAuth,
    jump_hosts: Vec<JumpHostSpec>,
    req_rx: mpsc::Receiver<SftpRequest>,
    status: Arc<Mutex<SftpStatus>>,
    repaint: Option<RepaintNotifier>,
) -> Result<(), String> {
    let workers = std::thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(2)
        .clamp(2, 4);
    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(workers)
        .enable_all()
        .build()
        .map_err(|e| e.to_string())?;

    let notify = || {
        if let Some(r) = &repaint {
            r.request_repaint();
        }
    };

    let (sftp, _handles) = match rt.block_on(async {
        timeout(
            Duration::from_secs(25),
            connect_sftp(host, port, &auth, &jump_hosts),
        )
        .await
    }) {
        Ok(Ok((sftp, handles))) => {
            mark_connected(&status);
            notify();
            (sftp, handles)
        }
        Ok(Err(e)) => {
            let msg = format!("SFTP connection failed: {e}");
            mark_error(&status, msg.clone());
            notify();
            drain_requests_with_error(&req_rx, &msg);
            return Err(msg);
        }
        Err(_) => {
            let msg = format!("SFTP connection to {host}:{port} timed out (25s)");
            mark_error(&status, msg.clone());
            notify();
            drain_requests_with_error(&req_rx, &msg);
            return Err(msg);
        }
    };
    sftp.set_timeout(120);

    let sftp = Arc::new(sftp);
    let read_streams = sftp_mux::new_read_streams();
    let mut tasks: tokio::task::JoinSet<()> = tokio::task::JoinSet::new();
    while let Ok(req) = req_rx.recv() {
        if matches!(req, SftpRequest::Shutdown) {
            break;
        }
        while tasks.try_join_next().is_some() {}
        if tasks.len() >= 64 {
            let _ = rt.block_on(tasks.join_next());
        }
        let sftp = Arc::clone(&sftp);
        let streams = Arc::clone(&read_streams);
        // `sftp_worker` is a synchronous thread, not a Tokio runtime context:
        // JoinSet::spawn would panic here, while spawn_on uses the worker
        // runtime explicitly. A panic drops the reply sender and surfaces as
        // "SFTP list request disconnected" in the file manager.
        spawn_sftp_task(&rt, &mut tasks, async move {
            sftp_mux::apply_sftp_request(sftp.as_ref(), &streams, req).await;
        });
    }
    tasks.abort_all();
    if rt
        .block_on(timeout(Duration::from_millis(500), async {
            while tasks.join_next().await.is_some() {}
        }))
        .is_err()
    {
        log::warn!("SFTP worker shutdown timed out waiting for background tasks");
    }
    if rt
        .block_on(timeout(
            Duration::from_millis(500),
            sftp_mux::close_all_read_streams(&read_streams),
        ))
        .is_err()
    {
        log::warn!("SFTP worker shutdown timed out closing read streams");
    }
    Ok(())
}

async fn connect_sftp_hop<R>(
    stream: R,
    host: &str,
    port: u16,
    auth: &ResolvedSshAuth,
    ssh_config: Arc<client::Config>,
) -> Result<(Handle<SftpSshClient>, SshAuthOutcome), String>
where
    R: AsyncRead + AsyncWrite + Unpin + Send + 'static,
{
    let rejection = Arc::new(Mutex::new(None));
    let client = SftpSshClient {
        host: host.to_string(),
        port,
        rejection: Arc::clone(&rejection),
    };
    let mut handle = match timeout(
        Duration::from_secs(20),
        client::connect_stream(ssh_config, stream, client),
    )
    .await
    {
        Ok(Ok(handle)) => handle,
        Ok(Err(error)) => {
            let rejection = rejection.lock().ok().and_then(|mut slot| slot.take());
            return Err(rejection.unwrap_or_else(|| error.to_string()));
        }
        Err(_) => return Err(format!("SFTP SSH connection to {host}:{port} timed out")),
    };
    let outcome = match timeout(
        Duration::from_secs(30),
        authenticate_handle(&mut handle, auth),
    )
    .await
    {
        Ok(Ok(outcome)) => outcome,
        Ok(Err(error)) => return Err(error),
        Err(_) => return Err("SSH authentication timed out (30s)".to_string()),
    };
    Ok((handle, outcome))
}

async fn connect_sftp(
    host: &str,
    port: u16,
    auth: &ResolvedSshAuth,
    jump_hosts: &[JumpHostSpec],
) -> Result<(SftpSession, Vec<Arc<Handle<SftpSshClient>>>), String> {
    let mut config = client::Config::default();
    config.keepalive_interval = Some(Duration::from_secs(15));
    config.keepalive_max = 3;
    config.inactivity_timeout = Some(Duration::from_secs(180));
    config.nodelay = true;
    let ssh_config = Arc::new(config);
    let mut handles = Vec::new();
    if jump_hosts.is_empty() {
        let tcp = timeout(
            Duration::from_secs(20),
            tokio::net::TcpStream::connect((host, port)),
        )
        .await
        .map_err(|_| format!("SSH connection to {host}:{port} timed out (20s)"))?
        .map_err(|e| e.to_string())?;
        if ssh_config.nodelay {
            let _ = tcp.set_nodelay(true);
        }
        let (handle, _) = connect_sftp_hop(tcp, host, port, auth, Arc::clone(&ssh_config)).await?;
        let sftp = sftp_mux::open_sftp_on_handle(&handle).await?;
        handles.push(Arc::new(handle));
        return Ok((sftp, handles));
    }
    let first = &jump_hosts[0];
    let tcp = timeout(
        Duration::from_secs(20),
        tokio::net::TcpStream::connect((first.host.as_str(), first.port)),
    )
    .await
    .map_err(|_| format!("ProxyJump {}:{} timed out", first.host, first.port))?
    .map_err(|e| e.to_string())?;
    if ssh_config.nodelay {
        let _ = tcp.set_nodelay(true);
    }
    let (first_handle, _) = connect_sftp_hop(
        tcp,
        &first.host,
        first.port,
        &first.auth,
        Arc::clone(&ssh_config),
    )
    .await?;
    handles.push(Arc::new(first_handle));
    for jump in jump_hosts.iter().skip(1) {
        let previous = handles
            .last()
            .ok_or_else(|| "ProxyJump chain is empty".to_string())?;
        let channel = timeout(
            Duration::from_secs(10),
            previous.channel_open_direct_tcpip(
                jump.host.as_str(),
                jump.port as u32,
                "127.0.0.1",
                0,
            ),
        )
        .await
        .map_err(|_| format!("ProxyJump channel to {}:{} timed out", jump.host, jump.port))?
        .map_err(|e| format!("ProxyJump {}:{} failed: {e}", jump.host, jump.port))?;
        let (handle, _) = connect_sftp_hop(
            channel.into_stream(),
            &jump.host,
            jump.port,
            &jump.auth,
            Arc::clone(&ssh_config),
        )
        .await?;
        handles.push(Arc::new(handle));
    }
    let previous = handles
        .last()
        .ok_or_else(|| "ProxyJump chain is empty".to_string())?;
    let channel = timeout(
        Duration::from_secs(10),
        previous.channel_open_direct_tcpip(host.to_string(), port as u32, "127.0.0.1", 0),
    )
    .await
    .map_err(|_| format!("ProxyJump channel to {host}:{port} timed out"))?
    .map_err(|e| format!("ProxyJump to {host}:{port} failed: {e}"))?;
    let (handle, _) = connect_sftp_hop(
        channel.into_stream(),
        host,
        port,
        auth,
        Arc::clone(&ssh_config),
    )
    .await?;
    let sftp = sftp_mux::open_sftp_on_handle(&handle).await?;
    handles.push(Arc::new(handle));
    Ok((sftp, handles))
}

fn drain_requests_with_error(req_rx: &mpsc::Receiver<SftpRequest>, err: &str) {
    while let Ok(req) = req_rx.recv() {
        match req {
            SftpRequest::List { reply, .. } => {
                let _ = reply.send(Err(err.into()));
            }
            SftpRequest::Upload { reply, .. }
            | SftpRequest::Download { reply, .. }
            | SftpRequest::Remove { reply, .. }
            | SftpRequest::Mkdir { reply, .. }
            | SftpRequest::Rename { reply, .. }
            | SftpRequest::SetMetadata { reply, .. }
            | SftpRequest::WriteBytes { reply, .. } => {
                let _ = reply.send(Err(err.into()));
            }
            SftpRequest::ReadBytes { reply, .. } | SftpRequest::ReadBytesProgress { reply, .. } => {
                let _ = reply.send(Err(err.into()));
            }
            SftpRequest::Stat { reply, .. } => {
                let _ = reply.send(Err(err.into()));
            }
            SftpRequest::PathBytes { reply, .. } => {
                let _ = reply.send(Err(err.into()));
            }
            SftpRequest::DiskUsage { reply, .. } => {
                let _ = reply.send(Err(err.into()));
            }
            SftpRequest::Home { reply } => {
                let _ = reply.send(Err(err.into()));
            }
            SftpRequest::FileProbe { reply, .. } => {
                let _ = reply.send(Err(err.into()));
            }
            SftpRequest::OpenReadStream { reply, .. } => {
                let _ = reply.send(Err(err.into()));
            }
            SftpRequest::ReadStream { reply, .. } => {
                let _ = reply.send(Err(err.into()));
            }
            SftpRequest::CloseReadStream { .. } => {}
            SftpRequest::Shutdown => {}
        }
    }
}

pub fn join_remote(base: &str, name: &str) -> String {
    if base.ends_with('/') {
        format!("{base}{name}")
    } else {
        format!("{base}/{name}")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn await_reply_waits_for_slow_successful_operations() {
        let (tx, rx) = mpsc::channel();
        let sender = thread::spawn(move || {
            thread::sleep(Duration::from_millis(25));
            let _ = tx.send(Ok(42));
        });
        assert_eq!(await_reply(rx).unwrap(), 42);
        sender.join().unwrap();
    }

    #[test]
    fn await_reply_reports_stopped_worker_when_channel_closes() {
        let (tx, rx) = mpsc::channel::<Result<(), String>>();
        drop(tx);
        assert_eq!(await_reply(rx).unwrap_err(), "SFTP operation stopped");
    }

    #[test]
    fn sftp_tasks_can_be_spawned_from_sync_worker_without_runtime_context() {
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(1)
            .enable_all()
            .build()
            .expect("runtime");
        let mut tasks = tokio::task::JoinSet::new();
        let (tx, rx) = mpsc::channel();
        spawn_sftp_task(&rt, &mut tasks, async move {
            let _ = tx.send(7u32);
        });
        rt.block_on(async {
            while let Some(result) = tasks.join_next().await {
                result.expect("task should not panic");
            }
        });
        assert_eq!(rx.try_recv().expect("task output"), 7);
    }

    #[test]
    fn list_dir_receiver_maps_entries_on_caller_thread() {
        let (tx, rx) = mpsc::sync_channel(1);
        let receiver = ListDirReceiver { rx };
        tx.send(Ok(vec![SftpDirEntry {
            name: "remote.txt".into(),
            is_dir: false,
            is_symlink: false,
            size: 7,
            modified: None,
            permissions: Some(0o644),
            owner: Some("root".into()),
            group: Some("root".into()),
        }]))
        .unwrap();
        let entries = receiver.try_recv().unwrap().unwrap();
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].name, "remote.txt");
        assert_eq!(entries[0].permissions.as_deref(), Some("rw-r--r--"));
    }
}
