//! Per-session sidebar file listing cache.
//!
//! Each [`crate::terminal::ActiveSession`] owns a cache. List fetches are driven by
//! cwd / prompt-mark changes (and SFTP replies), not by the Files tab painting.

use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::mpsc;
use std::time::{Duration, Instant};

use rsterm_data::persist::types::{AuthUser, ConnectionType, SavedConnection, SshKey};
use rsterm_fs::FileEntry;
use rsterm_fs::local;
use rsterm_fs::sftp::{SftpClient, join_remote};

use crate::connect_params;
use crate::terminal::ActiveSession;

type LocalListing = (Result<Vec<FileEntry>, String>, Option<(u64, u64)>);

enum PendingOp {
    Home(mpsc::Receiver<Result<String, String>>),
    List {
        path: String,
        rx: mpsc::Receiver<Result<Vec<FileEntry>, String>>,
    },
    LocalList {
        path: String,
        rx: mpsc::Receiver<LocalListing>,
    },
}

/// Reactive file listing state for one terminal session.
#[derive(Default)]
pub struct SessionFilesCache {
    /// Shell / agent cwd being followed when [`Self::browse_cwd`] is `None`.
    tracked_cwd: Option<String>,
    /// Manual browse override (enter dir / go up). Cleared when shell cwd changes.
    browse_cwd: Option<String>,
    last_semantic_seq: u64,
    entries: Vec<FileEntry>,
    error: Option<String>,
    loading: bool,
    pending: Option<PendingOp>,
    /// Last time `/proc/<pid>/cwd` was probed (avoids a syscall every tick).
    last_proc_cwd_check: Option<Instant>,
    /// In-flight remote filesystem usage request.
    pending_disk: Option<(String, mpsc::Receiver<rsterm_fs::sftp::DiskUsageResult>)>,
    storage_total: u64,
    storage_avail: u64,
    /// Bumped when listing contents change — UI can detect updates.
    pub generation: u64,
}

impl SessionFilesCache {
    pub fn effective_cwd(&self) -> Option<&str> {
        self.browse_cwd.as_deref().or(self.tracked_cwd.as_deref())
    }

    pub fn entries(&self) -> &[FileEntry] {
        &self.entries
    }

    pub fn error(&self) -> Option<&str> {
        self.error.as_deref()
    }

    pub fn is_busy(&self) -> bool {
        self.loading || self.pending.is_some()
    }

    pub fn is_waiting_cwd(&self) -> bool {
        self.effective_cwd().is_none()
    }

    pub fn storage_usage(&self) -> (u64, u64) {
        (self.storage_total, self.storage_avail)
    }

    fn touch(&mut self) {
        self.generation = self.generation.wrapping_add(1);
    }

    /// Drop in-flight work (e.g. after reconnect replaces the SFTP client).
    pub fn invalidate_pending(&mut self) {
        self.pending = None;
        self.loading = true;
        self.error = None;
        self.touch();
    }

    fn request_reload(&mut self) {
        self.loading = true;
        self.pending = None;
        self.error = None;
        self.touch();
        // Keep stale `entries` until the new list arrives so focus switches stay instant.
    }

    /// Request a fresh listing (e.g. after saving an opened file).
    pub fn reload(&mut self) {
        self.request_reload();
    }

    fn set_shell_cwd(&mut self, cwd: &str) {
        if self.tracked_cwd.as_deref() != Some(cwd) {
            self.tracked_cwd = Some(cwd.to_string());
            self.browse_cwd = None;
            self.request_reload();
        }
    }

    fn note_semantic_mark(&mut self, mark_seq: u64) {
        if self.last_semantic_seq == mark_seq {
            return;
        }
        self.last_semantic_seq = mark_seq;
        if self.browse_cwd.is_none() && self.tracked_cwd.is_some() {
            self.request_reload();
        }
    }

    pub fn enter_dir(&mut self, conn_type: ConnectionType, name: &str) {
        let Some(cur) = self.effective_cwd().map(str::to_string) else {
            return;
        };
        let next = match conn_type {
            ConnectionType::Local => local::join_path(Path::new(&cur), name)
                .to_string_lossy()
                .into_owned(),
            ConnectionType::Ssh => join_remote(&cur, name),
            _ => return,
        };
        self.browse_cwd = Some(next);
        self.request_reload();
        self.entries.clear();
        self.generation = self.generation.wrapping_add(1);
    }

    /// Navigate to an explicitly entered path (local or SFTP). Validation is
    /// performed by the caller; the next listing tick reports errors.
    pub fn navigate(&mut self, conn_type: ConnectionType, path: String) {
        if !matches!(conn_type, ConnectionType::Local | ConnectionType::Ssh) {
            return;
        }
        self.browse_cwd = Some(path);
        self.request_reload();
        self.entries.clear();
        self.generation = self.generation.wrapping_add(1);
    }

    pub fn go_up(&mut self, conn_type: ConnectionType) {
        let Some(cur) = self.effective_cwd().map(str::to_string) else {
            return;
        };
        let parent = match conn_type {
            ConnectionType::Local => Path::new(&cur)
                .parent()
                .map(|p| p.to_string_lossy().into_owned()),
            ConnectionType::Ssh => {
                let p = Path::new(&cur);
                p.parent().map(|parent| {
                    if parent.as_os_str().is_empty() {
                        "/".to_string()
                    } else {
                        parent.to_string_lossy().into_owned()
                    }
                })
            }
            _ => None,
        };
        if let Some(p) = parent {
            self.browse_cwd = Some(p);
            self.request_reload();
            self.entries.clear();
            self.generation = self.generation.wrapping_add(1);
        }
    }

    #[cfg(any(target_os = "linux", target_os = "windows"))]
    pub fn handle_inbound_drop(
        &mut self,
        conn_type: ConnectionType,
        sftp: Option<&Arc<SftpClient>>,
        paths: &[PathBuf],
    ) {
        let Some(cwd) = self.effective_cwd().map(str::to_string) else {
            return;
        };
        match conn_type {
            ConnectionType::Local => {
                for src in paths {
                    let dest = rsterm_platform::dnd::dest_path(Path::new(&cwd), src);
                    if src.is_dir() {
                        let _ = copy_dir_recursive(src, &dest);
                    } else if let Err(e) = std::fs::copy(src, &dest) {
                        self.error = Some(e.to_string());
                    }
                }
            }
            ConnectionType::Ssh => {
                let Some(client) = sftp else {
                    return;
                };
                for src in paths {
                    let name = src
                        .file_name()
                        .map(|n| n.to_string_lossy().into_owned())
                        .unwrap_or_else(|| "dropped".into());
                    let remote = join_remote(&cwd, &name);
                    if let Err(e) = client.upload(src, &remote) {
                        self.error = Some(e);
                    }
                }
            }
            _ => {}
        }
        self.request_reload();
    }

    #[cfg(any(target_os = "linux", target_os = "windows"))]
    pub fn drag_out_paths(&self, conn_type: ConnectionType, indices: &[usize]) -> Vec<PathBuf> {
        let Some(cwd) = self.effective_cwd() else {
            return Vec::new();
        };
        match conn_type {
            ConnectionType::Local => indices
                .iter()
                .filter_map(|&i| self.entries.get(i))
                .map(|e| local::join_path(Path::new(cwd), &e.name))
                .collect(),
            ConnectionType::Ssh => indices
                .iter()
                .filter_map(|&i| self.entries.get(i))
                .map(|e| PathBuf::from(join_remote(cwd, &e.name)))
                .collect(),
            _ => Vec::new(),
        }
    }
}

/// Advance listing state from session signals (cwd, marks, SFTP replies).
///
/// Call from the session drain path so caches stay hot even when the Files tab is hidden.
pub fn tick_session_files(
    session: &mut ActiveSession,
    connections: &[SavedConnection],
    auth_users: &[AuthUser],
    ssh_keys: &[SshKey],
) {
    match session.core.conn_type {
        ConnectionType::Local => tick_local(session),
        ConnectionType::Ssh => tick_ssh(session, connections, auth_users, ssh_keys),
        ConnectionType::Serial | ConnectionType::Ble => {}
    }
}

fn tick_local(session: &mut ActiveSession) {
    let osc = session.core.terminal.screen.cwd.clone();
    let mark_seq = session.core.terminal.screen.semantic.mark_seq;
    let shell_pid = session.core.handle.shell_pid;
    let cache = &mut session.core.files;

    let now = Instant::now();
    let probe_proc = cache.browse_cwd.is_none()
        && cache
            .last_proc_cwd_check
            .is_none_or(|at| now.duration_since(at) >= Duration::from_millis(150));
    let proc_cwd = if probe_proc {
        cache.last_proc_cwd_check = Some(now);
        local_shell_cwd(shell_pid)
    } else {
        None
    };

    let cwd = osc
        .as_deref()
        .filter(|s| !s.is_empty())
        .or(proc_cwd.as_deref());

    if let Some(cwd) = cwd {
        cache.set_shell_cwd(cwd);
    } else if cache.tracked_cwd.is_none() {
        let home = rsterm_fs::home_dir().to_string_lossy().into_owned();
        cache.set_shell_cwd(&home);
    }

    // Prefer live /proc while following the shell (no manual browse).
    if cache.browse_cwd.is_none()
        && let Some(cwd) = proc_cwd.as_deref()
    {
        cache.set_shell_cwd(cwd);
    }

    cache.note_semantic_mark(mark_seq);

    poll_pending(cache);
    if cache.loading
        && cache.pending.is_none()
        && let Some(cwd) = cache.effective_cwd().map(str::to_string)
    {
        let path = PathBuf::from(cwd.clone());
        let (tx, rx) = mpsc::channel();
        // Local directory listings/statvfs can block on slow or network-backed
        // mounts; keep them off the Engine state lock and tick thread.
        std::thread::spawn(move || {
            let listing = local::list_dir(&path);
            let usage = if listing.is_ok() {
                rsterm_fs::entry_info::local_disk_usage(&path)
            } else {
                None
            };
            let _ = tx.send((listing, usage));
        });
        cache.pending = Some(PendingOp::LocalList { path: cwd, rx });
    }
}

fn tick_ssh(
    session: &mut ActiveSession,
    connections: &[SavedConnection],
    auth_users: &[AuthUser],
    ssh_keys: &[SshKey],
) {
    if let Some(cwd) = session.core.terminal.screen.cwd.as_deref()
        && !cwd.is_empty()
    {
        session.core.metrics.note_osc_cwd(Some(cwd));
    }

    let osc = session.core.terminal.screen.cwd.clone();
    let mark_seq = session.core.terminal.screen.semantic.mark_seq;
    let merged = session.core.metrics.effective_cwd(osc.as_deref());

    {
        let cache = &mut session.core.files;
        if let Some(ref cwd) = merged {
            cache.set_shell_cwd(cwd);
        }
        cache.note_semantic_mark(mark_seq);
        poll_pending(cache);
        poll_pending_disk(cache);
    }

    ensure_session_sftp(session, connections, auth_users, ssh_keys);

    let Some(client) = session.core.session_sftp.clone() else {
        return;
    };
    if client.connection_error().is_some() || client.is_connecting() {
        return;
    }

    let cache = &mut session.core.files;
    if cache.tracked_cwd.is_none() && cache.pending.is_none() {
        match client.begin_home_dir() {
            Ok(rx) => {
                cache.pending = Some(PendingOp::Home(rx));
                cache.loading = true;
            }
            Err(e) => {
                cache.error = Some(e);
                cache.touch();
            }
        }
    } else if cache.loading
        && cache.pending.is_none()
        && let Some(cwd) = cache.effective_cwd().map(str::to_string)
    {
        match client.begin_list_dir(&cwd) {
            Ok(rx) => {
                cache.pending = Some(PendingOp::List { path: cwd, rx });
            }
            Err(e) => {
                cache.error = Some(e);
                cache.loading = false;
                cache.touch();
            }
        }
    }
    if cache.loading
        && cache.pending_disk.is_none()
        && let Some(cwd) = cache.effective_cwd().map(str::to_string)
        && let Ok(rx) = client.begin_disk_usage(&cwd)
    {
        cache.pending_disk = Some((cwd, rx));
    }
    poll_pending(cache);
    poll_pending_disk(cache);
}

fn ensure_session_sftp(
    session: &mut ActiveSession,
    connections: &[SavedConnection],
    auth_users: &[AuthUser],
    ssh_keys: &[SshKey],
) {
    if session.core.session_sftp.is_some() {
        return;
    }
    let Some(conn_id) = session.core.saved_conn_id.as_deref() else {
        return;
    };
    let Some(conn) = connections.iter().find(|c| c.id == conn_id) else {
        return;
    };
    let auth_user = conn
        .auth_user_id
        .as_ref()
        .and_then(|id| auth_users.iter().find(|u| u.id == *id));
    let ssh_key = auth_user
        .and_then(|u| u.ssh_key_id.as_ref())
        .and_then(|id| ssh_keys.iter().find(|key| key.id == *id));
    let auth = connect_params::ssh_auth(conn, auth_user, ssh_key);
    let Some(host) = conn.ssh_host.clone() else {
        session.core.files.error = Some("SSH host not configured".into());
        session.core.files.loading = false;
        session.core.files.generation = session.core.files.generation.wrapping_add(1);
        return;
    };
    let port = conn.ssh_port.unwrap_or(22);
    let jumps = match connect_params::ssh_jump_hosts(conn, connections, auth_users, ssh_keys) {
        Ok(jumps) => jumps,
        Err(error) => {
            session.core.files.error = Some(error);
            session.core.files.loading = false;
            session.core.files.generation = session.core.files.generation.wrapping_add(1);
            return;
        }
    };
    let repaint = session.core.handle.repaint.clone();
    match SftpClient::connect(host, port, auth, jumps, Some(repaint)) {
        Ok(client) => {
            session.core.session_sftp = Some(Arc::new(client));
            session.core.files.invalidate_pending();
        }
        Err(e) => {
            session.core.files.error = Some(e);
            session.core.files.loading = false;
            session.core.files.generation = session.core.files.generation.wrapping_add(1);
        }
    }
}

fn poll_pending(cache: &mut SessionFilesCache) {
    let Some(pending) = cache.pending.take() else {
        return;
    };
    match pending {
        PendingOp::Home(rx) => match rx.try_recv() {
            Ok(Ok(home)) => {
                if cache.tracked_cwd.is_none() {
                    cache.set_shell_cwd(&home);
                } else {
                    cache.request_reload();
                }
            }
            Ok(Err(e)) => {
                log::warn!("SFTP home failed: {e}");
                if cache.tracked_cwd.is_none() {
                    cache.set_shell_cwd("/");
                } else {
                    cache.request_reload();
                }
            }
            Err(mpsc::TryRecvError::Empty) => {
                cache.pending = Some(PendingOp::Home(rx));
            }
            Err(mpsc::TryRecvError::Disconnected) => {
                cache.error = Some("SFTP home request disconnected".into());
                cache.loading = false;
                cache.touch();
            }
        },
        PendingOp::List { path, rx } => match rx.try_recv() {
            Ok(Ok(entries)) => {
                if cache.effective_cwd() == Some(path.as_str()) {
                    cache.entries = entries;
                    cache.error = None;
                    cache.generation = cache.generation.wrapping_add(1);
                }
                cache.loading = false;
            }
            Ok(Err(e)) => {
                cache.entries.clear();
                cache.error = Some(e);
                cache.loading = false;
                cache.generation = cache.generation.wrapping_add(1);
            }
            Err(mpsc::TryRecvError::Empty) => {
                cache.pending = Some(PendingOp::List { path, rx });
            }
            Err(mpsc::TryRecvError::Disconnected) => {
                cache.error = Some("SFTP list request disconnected".into());
                cache.loading = false;
                cache.touch();
            }
        },
        PendingOp::LocalList { path, rx } => match rx.try_recv() {
            Ok((listing, usage)) => {
                if cache.effective_cwd() == Some(path.as_str()) {
                    match listing {
                        Ok(entries) => {
                            cache.entries = entries;
                            cache.error = None;
                        }
                        Err(e) => {
                            cache.entries.clear();
                            cache.error = Some(e);
                        }
                    }
                    if let Some((total, avail)) = usage {
                        cache.storage_total = total;
                        cache.storage_avail = avail;
                    }
                    cache.generation = cache.generation.wrapping_add(1);
                    cache.loading = false;
                }
            }
            Err(mpsc::TryRecvError::Empty) => {
                cache.pending = Some(PendingOp::LocalList { path, rx });
            }
            Err(mpsc::TryRecvError::Disconnected) => {
                if cache.effective_cwd() == Some(path.as_str()) {
                    cache.error = Some("Local listing thread stopped".into());
                    cache.loading = false;
                    cache.generation = cache.generation.wrapping_add(1);
                }
            }
        },
    }
}

fn poll_pending_disk(cache: &mut SessionFilesCache) {
    let Some((path, rx)) = cache.pending_disk.take() else {
        return;
    };
    match rx.try_recv() {
        Ok(Ok((total, avail))) => {
            if cache.effective_cwd() == Some(path.as_str()) {
                cache.storage_total = total;
                cache.storage_avail = avail;
                cache.touch();
            }
        }
        Ok(Err(e)) => {
            log::debug!("SFTP disk usage failed: {e}");
        }
        Err(mpsc::TryRecvError::Empty) => {
            cache.pending_disk = Some((path, rx));
        }
        Err(mpsc::TryRecvError::Disconnected) => {}
    }
}

fn local_shell_cwd(pid: Option<u32>) -> Option<String> {
    #[cfg(target_os = "linux")]
    {
        let pid = pid?;
        let path = std::fs::read_link(format!("/proc/{pid}/cwd")).ok()?;
        let s = path.to_string_lossy().into_owned();
        if s.is_empty() { None } else { Some(s) }
    }
    #[cfg(not(target_os = "linux"))]
    {
        let _ = pid;
        None
    }
}

#[cfg(any(target_os = "linux", target_os = "windows"))]
fn copy_dir_recursive(src: &Path, dest: &Path) -> Result<(), String> {
    std::fs::create_dir_all(dest).map_err(|e| e.to_string())?;
    for entry in std::fs::read_dir(src).map_err(|e| e.to_string())? {
        let entry = entry.map_err(|e| e.to_string())?;
        let ty = entry.file_type().map_err(|e| e.to_string())?;
        let to = dest.join(entry.file_name());
        if ty.is_dir() {
            copy_dir_recursive(&entry.path(), &to)?;
        } else {
            std::fs::copy(entry.path(), &to).map_err(|e| e.to_string())?;
        }
    }
    Ok(())
}
