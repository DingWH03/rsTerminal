//! Interactive SSH PTY plus optional shared SFTP + status agent on one TCP connection.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, mpsc};
use std::time::Duration;

use russh::client::{self, ChannelOpenHandle, Handle, Msg};
use russh::{Channel, ChannelMsg, Disconnect};
use tokio::sync::mpsc as tokio_mpsc;
use tokio::time::timeout;

use crate::sftp_endpoint::{
    SftpEndpoint, SftpRequest, SftpStatus, mark_connected, mark_error, reply_sftp_gone,
};
use crate::sftp_mux;
use crate::{
    ConnOut, ConnSender, ConnectionHandle, ConnectionState, JumpHostSpec, PortForwardKind,
    PortForwardSpec, RepaintNotifier, SshConnectParams, conn_event_channel, emit_conn_data,
    emit_conn_state,
    ssh_auth::{ResolvedSshAuth, SshAuthOutcome, SshAuthState, authenticate_handle},
};
use rsterm_remote::agent_script_lf;
use rsterm_remote::protocol::{AgentToClient, push_bytes};
use rsterm_remote::status::{MetricsEvent, SessionMetrics};

/// Bash `PROMPT_COMMAND` that emits OSC 7 (`file://host/path`) for cwd tracking over SSH.
///
/// Sent via SSH `set_env` (no PTY echo). Requires the server to accept the variable
/// (`AcceptEnv PROMPT_COMMAND` / `SetEnv`, etc.); otherwise it is ignored.
pub const SSH_OSC7_PROMPT_COMMAND: &str = r#"printf "\033]7;file://%s%s\033\\" "$HOSTNAME" "$PWD""#;

/// Result of opening a multiplexed SSH session (PTY + shared SFTP + status agent).
pub struct SshConnectOutcome {
    pub handle: ConnectionHandle,
    pub metrics: SessionMetrics,
    /// Shared-session SFTP endpoint; wrap with `fs::SftpClient::from_endpoint` at app boundary.
    pub sftp_endpoint: SftpEndpoint,
    /// Filled in by the SSH worker once authentication completes.
    pub auth_state: SshAuthState,
}

type ReverseRoutes = Arc<Mutex<HashMap<(String, u32), (String, u16)>>>;

/// Reap completed SFTP tasks so long-lived shared sessions do not retain one
/// finished `JoinSet` entry per request. Shutdown still drains with `join_next`.
fn reap_finished_sftp_tasks(tasks: &mut tokio::task::JoinSet<()>) {
    while let Some(result) = tasks.try_join_next() {
        if let Err(error) = result {
            log::debug!("SFTP task ended with error: {error}");
        }
    }
}

/// Abort outstanding background tasks and wait at most `wait` for them to
/// finish. Shutdown must never let a stuck SFTP/forward task block the SSH
/// session loop or the caller closing the session.
async fn abort_and_drain_tasks(tasks: &mut tokio::task::JoinSet<()>, wait: Duration) {
    tasks.abort_all();
    let drained = timeout(wait, async { while tasks.join_next().await.is_some() {} }).await;
    if drained.is_err() {
        log::warn!("background tasks did not stop within {wait:?}; continuing shutdown");
    }
}

fn normalize_reverse_host(host: &str) -> String {
    let host = host.trim().trim_matches(['[', ']']).to_ascii_lowercase();
    if host.is_empty() || host == "localhost" {
        "127.0.0.1".to_string()
    } else {
        host
    }
}

fn lookup_reverse_route(
    routes: &HashMap<(String, u32), (String, u16)>,
    connected_address: &str,
    connected_port: u32,
) -> Option<(String, u16)> {
    let address = normalize_reverse_host(connected_address);
    if let Some(target) = routes.get(&(address, connected_port)) {
        return Some(target.clone());
    }
    routes
        .iter()
        .find(|((host, port), _)| {
            *port == connected_port && matches!(host.as_str(), "0.0.0.0" | "::")
        })
        .map(|(_, target)| target.clone())
}

struct SshClient {
    host: String,
    port: u16,
    rejection: Arc<Mutex<Option<String>>>,
    reverse_routes: Option<ReverseRoutes>,
}

impl client::Handler for SshClient {
    type Error = russh::Error;

    async fn check_server_key(
        &mut self,
        server_public_key: &russh::keys::PublicKeyOrCertificate,
    ) -> Result<bool, Self::Error> {
        let key = server_public_key.public_key();
        match crate::host_keys::verify_server_key(&self.host, self.port, &key) {
            Ok(()) => Ok(true),
            Err(message) => {
                if let Ok(mut slot) = self.rejection.lock() {
                    *slot = Some(message);
                }
                Ok(false)
            }
        }
    }

    async fn server_channel_open_forwarded_tcpip(
        &mut self,
        channel: Channel<Msg>,
        connected_address: &str,
        connected_port: u32,
        _originator_address: &str,
        _originator_port: u32,
        reply: ChannelOpenHandle,
        _session: &mut client::Session,
    ) -> Result<(), Self::Error> {
        let Some(routes) = self.reverse_routes.as_ref() else {
            return Ok(());
        };
        let target = routes
            .lock()
            .ok()
            .and_then(|routes| lookup_reverse_route(&routes, connected_address, connected_port));
        let Some((target_host, target_port)) = target else {
            return Ok(());
        };
        reply.accept().await;
        tokio::spawn(async move {
            match tokio::net::TcpStream::connect((target_host.as_str(), target_port)).await {
                Ok(mut local) => {
                    let mut remote = channel.into_stream();
                    let _ = tokio::io::copy_bidirectional(&mut local, &mut remote).await;
                }
                Err(error) => {
                    log::warn!("remote forward to {target_host}:{target_port} failed: {error}");
                }
            }
        });
        Ok(())
    }
}

pub fn connect_ssh(
    params: &SshConnectParams,
    auth: ResolvedSshAuth,
    rows: u16,
    cols: u16,
) -> Result<ConnectionHandle, String> {
    Ok(connect_ssh_session(params, auth, rows, cols)?.handle)
}

/// Preferred entry: returns PTY handle, metrics bus, and shared-session SFTP.
pub fn connect_ssh_session(
    params: &SshConnectParams,
    auth: ResolvedSshAuth,
    rows: u16,
    cols: u16,
) -> Result<SshConnectOutcome, String> {
    if params.host.is_empty() {
        return Err("SSH host not configured".to_string());
    }
    if auth.username.is_empty() {
        return Err("SSH user not configured".to_string());
    }
    let host = params.host.clone();
    let port = params.port;
    let session_tag = params.session_tag.clone();
    let env_vars = params.env_vars.clone();
    let jump_hosts = params.jump_hosts.clone();
    let forwards = params.forwards.clone();

    let (to_conn_tx, to_conn_rx) = mpsc::channel::<ConnOut>();
    let (from_conn_tx, from_conn_rx) = conn_event_channel();

    let metrics = SessionMetrics::new();
    let metrics_thread = metrics.clone();

    let repaint = RepaintNotifier::default();
    let (sftp_endpoint, sftp_rx) = SftpEndpoint::new(repaint.clone());
    let sftp_status_thread = sftp_endpoint.status.clone();
    let auth_state = SshAuthState::new(auth.has_private_key());
    let auth_state_thread = auth_state.clone();

    let host_clone = host.clone();
    let from_tx = from_conn_tx.clone();
    let ssh_repaint = repaint.clone();
    let error_repaint = repaint.clone();

    let thread = std::thread::spawn(move || {
        // A small multi-thread runtime keeps the shared PTY read loop
        // independent from spawned SFTP/forward tasks so bulk file work does
        // not stall interactive terminal output on the same connection.
        let rt = match tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
        {
            Ok(rt) => rt,
            Err(error) => {
                let msg = format!("Failed to start SSH runtime: {error}");
                mark_error(&sftp_status_thread, msg.clone());
                auth_state_thread.fail(msg.clone());
                emit_conn_state(&from_tx, &ssh_repaint, ConnectionState::Error(msg));
                return;
            }
        };

        if let Err(msg) = rt.block_on(run_ssh_session(
            &host_clone,
            port,
            auth,
            rows,
            cols,
            &env_vars,
            &session_tag,
            to_conn_rx,
            from_tx,
            ssh_repaint,
            metrics_thread,
            sftp_rx,
            sftp_status_thread,
            auth_state_thread,
            jump_hosts,
            forwards,
        )) {
            emit_conn_state(&from_conn_tx, &error_repaint, ConnectionState::Error(msg));
        }
    });

    Ok(SshConnectOutcome {
        handle: ConnectionHandle::new(
            to_conn_tx,
            from_conn_rx,
            thread,
            std::thread::spawn(|| {}),
            repaint,
        ),
        metrics,
        sftp_endpoint,
        auth_state,
    })
}

async fn connect_hop<R>(
    stream: R,
    host: &str,
    port: u16,
    auth: &ResolvedSshAuth,
    ssh_config: Arc<client::Config>,
    reverse_routes: Option<ReverseRoutes>,
) -> Result<(Handle<SshClient>, SshAuthOutcome), String>
where
    R: tokio::io::AsyncRead + tokio::io::AsyncWrite + Unpin + Send + 'static,
{
    let rejection = Arc::new(Mutex::new(None));
    let ssh_client = SshClient {
        host: host.to_string(),
        port,
        rejection: Arc::clone(&rejection),
        reverse_routes,
    };
    let connect_result = timeout(
        Duration::from_secs(20),
        client::connect_stream(ssh_config, stream, ssh_client),
    )
    .await
    .map_err(|_| format!("SSH connection to {host}:{port} timed out (20s)"));
    let mut handle = match connect_result {
        Ok(Ok(handle)) => handle,
        Ok(Err(error)) => {
            let rejection = rejection.lock().ok().and_then(|mut slot| slot.take());
            return Err(rejection.unwrap_or_else(|| error.to_string()));
        }
        Err(error) => return Err(error),
    };
    match timeout(
        Duration::from_secs(30),
        authenticate_handle(&mut handle, auth),
    )
    .await
    {
        Ok(Ok(outcome)) => Ok((handle, outcome)),
        Ok(Err(error)) => Err(error),
        Err(_) => Err("SSH authentication timed out (30s)".to_string()),
    }
}

async fn start_port_forwards(
    handle: Arc<Handle<SshClient>>,
    forwards: &[PortForwardSpec],
    reverse_routes: &ReverseRoutes,
) -> Vec<tokio::task::JoinHandle<()>> {
    let mut tasks = Vec::new();
    for spec in forwards {
        match spec.kind {
            PortForwardKind::Local => {
                if spec.target_host.trim().is_empty() || spec.target_port == 0 {
                    log::warn!("skipping invalid local forward target");
                    continue;
                }
                match crate::forward::start_local_forward(Arc::clone(&handle), spec).await {
                    Ok(task) => {
                        log::info!(
                            "local forward {}:{} -> {}:{}",
                            crate::forward::bind_host_or_default(&spec.bind_host),
                            spec.bind_port,
                            spec.target_host,
                            spec.target_port
                        );
                        tasks.push(task);
                    }
                    Err(error) => log::warn!("{error}"),
                }
            }
            PortForwardKind::Dynamic => {
                match crate::forward::start_dynamic_forward(Arc::clone(&handle), spec).await {
                    Ok(task) => {
                        log::info!(
                            "dynamic SOCKS5 forward {}:{}",
                            crate::forward::bind_host_or_default(&spec.bind_host),
                            spec.bind_port
                        );
                        tasks.push(task);
                    }
                    Err(error) => log::warn!("{error}"),
                }
            }
            PortForwardKind::Remote => {
                if spec.target_host.trim().is_empty() || spec.target_port == 0 {
                    log::warn!("skipping invalid remote forward target");
                    continue;
                }
                let bind_host = crate::forward::bind_host_or_default(&spec.bind_host);
                match timeout(
                    Duration::from_secs(10),
                    handle.tcpip_forward(bind_host.to_string(), spec.bind_port as u32),
                )
                .await
                {
                    Ok(Ok(actual_port)) => {
                        let actual_port = if actual_port > 0 {
                            actual_port
                        } else {
                            spec.bind_port as u32
                        };
                        if actual_port == 0 {
                            log::warn!(
                                "remote forward requested dynamic port but server returned 0"
                            );
                            continue;
                        }
                        if let Ok(mut routes) = reverse_routes.lock() {
                            routes.insert(
                                (normalize_reverse_host(bind_host), actual_port),
                                (spec.target_host.clone(), spec.target_port),
                            );
                        }
                        log::info!(
                            "remote forward {}:{} -> {}:{}",
                            bind_host,
                            actual_port,
                            spec.target_host,
                            spec.target_port
                        );
                    }
                    Ok(Err(error)) => log::warn!(
                        "remote forward {}:{} denied or failed: {error}",
                        bind_host,
                        spec.bind_port
                    ),
                    Err(_) => {
                        log::warn!("remote forward {}:{} timed out", bind_host, spec.bind_port)
                    }
                }
            }
        }
    }
    tasks
}

#[allow(clippy::too_many_arguments)]
async fn run_ssh_session(
    host: &str,
    port: u16,
    auth: ResolvedSshAuth,
    rows: u16,
    cols: u16,
    env_vars: &HashMap<String, String>,
    session_tag: &str,
    to_conn_rx: mpsc::Receiver<ConnOut>,
    from_tx: ConnSender,
    repaint: RepaintNotifier,
    metrics: SessionMetrics,
    sftp_rx: mpsc::Receiver<SftpRequest>,
    sftp_status: Arc<Mutex<SftpStatus>>,
    auth_state: SshAuthState,
    jump_hosts: Vec<JumpHostSpec>,
    forwards: Vec<PortForwardSpec>,
) -> Result<(), String> {
    // Bridge sync SFTP requests into the async runtime.
    let (sftp_async_tx, mut sftp_async_rx) = tokio_mpsc::channel::<SftpRequest>(64);
    std::thread::spawn(move || {
        while let Ok(msg) = sftp_rx.recv() {
            if sftp_async_tx.blocking_send(msg).is_err() {
                break;
            }
        }
    });

    let (out_async_tx, mut out_async_rx) = tokio_mpsc::channel::<ConnOut>(256);
    std::thread::spawn(move || {
        while let Ok(msg) = to_conn_rx.recv() {
            if out_async_tx.blocking_send(msg).is_err() {
                break;
            }
        }
    });

    let mut config = client::Config::default();
    config.keepalive_interval = Some(Duration::from_secs(15));
    config.keepalive_max = 3;
    config.inactivity_timeout = Some(Duration::from_secs(180));
    config.nodelay = true;
    let ssh_config = Arc::new(config);

    let reverse_routes: ReverseRoutes = Arc::new(Mutex::new(HashMap::new()));
    type SshConnection = Result<
        (
            Handle<SshClient>,
            SshAuthOutcome,
            Vec<Arc<Handle<SshClient>>>,
        ),
        String,
    >;
    let connection: SshConnection = async {
        let mut jump_handles: Vec<Arc<Handle<SshClient>>> = Vec::new();
        let target = if jump_hosts.is_empty() {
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
            connect_hop(
                tcp,
                host,
                port,
                &auth,
                Arc::clone(&ssh_config),
                Some(Arc::clone(&reverse_routes)),
            )
            .await?
        } else {
            let first = &jump_hosts[0];
            let tcp = timeout(
                Duration::from_secs(20),
                tokio::net::TcpStream::connect((first.host.as_str(), first.port)),
            )
            .await
            .map_err(|_| {
                format!(
                    "ProxyJump connection to {}:{} timed out (20s)",
                    first.host, first.port
                )
            })?
            .map_err(|e| e.to_string())?;
            if ssh_config.nodelay {
                let _ = tcp.set_nodelay(true);
            }
            let (jump_handle, _) = connect_hop(
                tcp,
                &first.host,
                first.port,
                &first.auth,
                Arc::clone(&ssh_config),
                None,
            )
            .await?;
            jump_handles.push(Arc::new(jump_handle));
            for jump in jump_hosts.iter().skip(1) {
                let previous = jump_handles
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
                .map_err(|_| {
                    format!(
                        "ProxyJump channel to {}:{} timed out (10s)",
                        jump.host, jump.port
                    )
                })?
                .map_err(|e| format!("ProxyJump to {}:{} failed: {e}", jump.host, jump.port))?;
                let (jump_handle, _) = connect_hop(
                    channel.into_stream(),
                    &jump.host,
                    jump.port,
                    &jump.auth,
                    Arc::clone(&ssh_config),
                    None,
                )
                .await?;
                jump_handles.push(Arc::new(jump_handle));
            }
            let previous = jump_handles
                .last()
                .ok_or_else(|| "ProxyJump chain is empty".to_string())?;
            let channel = timeout(
                Duration::from_secs(10),
                previous.channel_open_direct_tcpip(host.to_string(), port as u32, "127.0.0.1", 0),
            )
            .await
            .map_err(|_| format!("ProxyJump channel to {host}:{port} timed out (10s)"))?
            .map_err(|e| format!("ProxyJump to {host}:{port} failed: {e}"))?;
            connect_hop(
                channel.into_stream(),
                host,
                port,
                &auth,
                Arc::clone(&ssh_config),
                Some(Arc::clone(&reverse_routes)),
            )
            .await?
        };
        Ok((target.0, target.1, jump_handles))
    }
    .await;
    let (handle, _outcome, jump_handles) = match connection {
        Ok(connection) => {
            auth_state.complete_ok(connection.1.clone());
            connection
        }
        Err(error) => {
            auth_state.fail(error.clone());
            return Err(error);
        }
    };
    let handle = Arc::new(handle);
    let forward_tasks = start_port_forwards(Arc::clone(&handle), &forwards, &reverse_routes).await;

    // Shared SFTP subsystem (sidebar listing + agent script upload).
    let sftp_streams = sftp_mux::new_read_streams();
    let sftp_session = match sftp_mux::open_sftp_on_handle(&handle).await {
        Ok(s) => {
            mark_connected(&sftp_status);
            repaint.request_repaint();
            Some(Arc::new(s))
        }
        Err(e) => {
            log::warn!("shared SFTP open failed: {e}");
            mark_error(&sftp_status, e);
            repaint.request_repaint();
            None
        }
    };

    // Detect supported shells and prepare temporary integration files.
    // The shell is started via exec with --rcfile/ZDOTDIR/-C so no visible
    // bootstrap line is typed into the PTY or recorded in shell history.
    let mut cleanup_files: Vec<String> = Vec::new();
    let mut cleanup_dir: Option<String> = None;
    let mut shell_exec: Option<String> = None;
    if let Some((kind, shell_path)) = detect_remote_shell(&handle).await {
        let supports_integration = if kind == crate::shell_integration::ShellKind::Fish {
            remote_fish_supports_init_command(&handle, &shell_path).await
        } else {
            true
        };
        if supports_integration && let Some(ref sftp) = sftp_session {
            let mut stable_tmux_default: Option<String> = None;
            let tmux_kind = matches!(
                kind,
                crate::shell_integration::ShellKind::Bash
                    | crate::shell_integration::ShellKind::Zsh
                    | crate::shell_integration::ShellKind::Fish
                    | crate::shell_integration::ShellKind::Posix
                    | crate::shell_integration::ShellKind::Xonsh
            );
            if tmux_kind
                && let Some(base) = exec_capture(
                    &handle,
                    crate::shell_integration::remote_runtime_base_command(),
                )
                .await
                .and_then(|base| {
                    crate::shell_integration::validate_remote_runtime_base(&base)
                        .map(str::to_string)
                })
                && let Some(runtime) =
                    crate::shell_integration::prepare_remote_tmux(&shell_path, &base)
            {
                match upload_remote_runtime(sftp, &base, &runtime.files).await {
                    Ok(()) => {
                        // Best effort: remove older runtime version dirs.
                        cleanup_remote_old_versions(sftp, &base).await;
                        stable_tmux_default = Some(runtime.entry_command);
                    }
                    Err(e) => {
                        log::warn!("persistent shell runtime upload failed: {e}");
                    }
                }
            }
            let token = uuid::Uuid::new_v4().simple().to_string();
            if let Some(plan) = crate::shell_integration::prepare_remote_with_tmux(
                &shell_path,
                &token,
                stable_tmux_default.as_deref(),
            ) {
                if let Err(e) = sftp.create_dir(&plan.dir).await {
                    log::warn!("shell integration mkdir failed: {e}");
                } else {
                    cleanup_dir = Some(plan.dir.clone());
                    let mut ok = true;
                    for file in &plan.files {
                        if let Err(e) =
                            sftp_mux::write_remote_bytes(sftp, &file.path, file.content.as_bytes())
                                .await
                        {
                            log::warn!("shell integration upload failed: {e}");
                            ok = false;
                            break;
                        }
                        cleanup_files.push(file.path.clone());
                    }
                    if ok {
                        shell_exec = Some(plan.shell_exec);
                    }
                }
            }
        }
    } else if let Some(command) = detect_remote_windows_command(&handle).await {
        shell_exec = Some(command);
    }

    let mut channel = timeout(Duration::from_secs(15), handle.channel_open_session())
        .await
        .map_err(|_| "Opening SSH channel timed out".to_string())?
        .map_err(|e| e.to_string())?;

    let cols_u = cols.max(1) as u32;
    let rows_u = rows.max(1) as u32;

    timeout(
        Duration::from_secs(10),
        channel.request_pty(false, "xterm-256color", cols_u, rows_u, 0, 0, &[]),
    )
    .await
    .map_err(|_| "PTY request timed out".to_string())?
    .map_err(|e| e.to_string())?;

    let mut has_prompt_command = false;
    for (key, value) in env_vars {
        if key == "PROMPT_COMMAND" {
            has_prompt_command = true;
        }
        let _ = channel.set_env(false, key, value).await;
    }
    if !has_prompt_command {
        let _ = channel
            .set_env(false, "PROMPT_COMMAND", SSH_OSC7_PROMPT_COMMAND)
            .await;
    }

    let mut shell_started = false;
    if let Some(command) = shell_exec.as_deref() {
        match timeout(Duration::from_secs(10), channel.exec(true, command)).await {
            Ok(Ok(())) => match wait_shell_start(&mut channel, &from_tx, &repaint).await {
                Ok(()) => shell_started = true,
                Err(e) => log::warn!("shell integration exec failed: {e}"),
            },
            Ok(Err(e)) => log::warn!("shell integration exec request failed: {e}"),
            Err(_) => log::warn!("shell integration exec timed out"),
        }
    }
    if !shell_started {
        timeout(Duration::from_secs(10), channel.request_shell(true))
            .await
            .map_err(|_| "Shell request timed out".to_string())?
            .map_err(|e| e.to_string())?;
    }

    // Status agent after the interactive shell is up. Deploy via stdin (`sh -s`) so we
    // do not depend on SFTP flush visibility or the login shell parsing `VAR=val cmd`
    // (fish/csh break that form and exit with zero stdout).
    let (mut agent_ch, mut agent_buf, agent_remote) =
        match start_status_agent(&handle, sftp_session.as_deref(), session_tag).await {
            Ok((ch, buf, path)) => {
                log::info!(
                    "status agent exec ok deploy={}",
                    path.as_deref().unwrap_or("stdin")
                );
                metrics.push_event(MetricsEvent::AgentStarted {
                    remote_path: path.clone().unwrap_or_else(|| "stdin:-".into()),
                });
                repaint.request_repaint();
                (Some(ch), buf, path)
            }
            Err(e) => {
                log::warn!("status agent start failed: {e}");
                metrics.push_event(MetricsEvent::AgentStartFailed { error: e.clone() });
                repaint.request_repaint();
                (None, Vec::new(), None)
            }
        };

    emit_conn_state(&from_tx, &repaint, ConnectionState::Connected);

    let mut clean_close = false;
    let mut shell_exit_status: Option<u32> = None;
    let mut sftp_session = sftp_session;
    let mut sftp_tasks: tokio::task::JoinSet<()> = tokio::task::JoinSet::new();
    let mut agent_exit: Option<u32> = None;
    loop {
        reap_finished_sftp_tasks(&mut sftp_tasks);
        tokio::select! {
            msg = channel.wait() => {
                match msg {
                    Some(ChannelMsg::Data { data }) => {
                        emit_conn_data(&from_tx, &repaint, data.to_vec());
                    }
                    Some(ChannelMsg::ExtendedData { data, .. }) => {
                        emit_conn_data(&from_tx, &repaint, data.to_vec());
                    }
                    Some(ChannelMsg::ExitStatus { exit_status }) => {
                        shell_exit_status = Some(exit_status);
                    }
                    Some(ChannelMsg::ExitSignal { signal_name, .. }) => {
                        log::warn!("remote shell terminated by signal: {signal_name:?}");
                        clean_close = true;
                        break;
                    }
                    Some(ChannelMsg::Eof) => {
                        clean_close = true;
                        break;
                    }
                    Some(ChannelMsg::Close) | None => {
                        clean_close = shell_exit_status.is_some();
                        break;
                    }
                    _ => {}
                }
            }
            msg = async {
                match agent_ch.as_mut() {
                    Some(ch) => ch.wait().await,
                    None => std::future::pending().await,
                }
            } => {
                match msg {
                    Some(ChannelMsg::Data { data }) => {
                        ingest_agent_bytes(&mut agent_buf, &data, &metrics, &repaint);
                    }
                    Some(ChannelMsg::ExtendedData { data, .. }) => {
                        // Agent stderr is diagnostic only — never feed it into the
                        // wire parser (it would corrupt the line buffer).
                        let preview: String =
                            String::from_utf8_lossy(&data).chars().take(400).collect();
                        log::warn!("status agent stderr: {}", preview.trim_end());
                    }
                    Some(ChannelMsg::ExitStatus { exit_status }) => {
                        log::warn!("status agent exit_status={exit_status}");
                        agent_exit = Some(exit_status);
                    }
                    Some(ChannelMsg::Failure) => {
                        log::warn!("status agent CHANNEL_FAILURE");
                        metrics.push_event(MetricsEvent::AgentClosed {
                            reason: "exec CHANNEL_FAILURE".into(),
                        });
                        repaint.request_repaint();
                        agent_ch = None;
                    }
                    Some(ChannelMsg::Success) => {
                        log::debug!("status agent late CHANNEL_SUCCESS");
                    }
                    Some(ChannelMsg::Eof) | Some(ChannelMsg::Close) | None => {
                        let reason = match agent_exit {
                            Some(code) => format!("exit {code}"),
                            None => "channel closed".into(),
                        };
                        log::warn!("status agent closed: {reason}");
                        metrics.push_event(MetricsEvent::AgentClosed { reason });
                        repaint.request_repaint();
                        agent_ch = None;
                    }
                    other => {
                        log::debug!("status agent msg: {other:?}");
                    }
                }
            }
            out = out_async_rx.recv() => {
                match out {
                    Some(ConnOut::Data(data)) | Some(ConnOut::PortData { port: 0, data }) => {
                        if channel.data(&data[..]).await.is_err() {
                            break;
                        }
                    }
                    Some(ConnOut::PortData { .. }) => {}
                    Some(ConnOut::Resize(rows, cols)) => {
                        let _ = channel
                            .window_change(cols.max(1) as u32, rows.max(1) as u32, 0, 0)
                            .await;
                    }
                    Some(ConnOut::Winch) => {}
                    Some(ConnOut::Close) => {
                        clean_close = true;
                        break;
                    }
                    None => break,
                }
            }
            req = sftp_async_rx.recv() => {
                match req {
                    Some(SftpRequest::Shutdown) | None => {
                        abort_and_drain_tasks(
                            &mut sftp_tasks,
                            Duration::from_millis(500),
                        )
                        .await;
                        if timeout(
                            Duration::from_millis(500),
                            sftp_mux::close_all_read_streams(&sftp_streams),
                        )
                        .await
                        .is_err()
                        {
                            log::warn!("closing SFTP read streams timed out");
                        }
                        sftp_session = None;
                    }
                    Some(req) => {
                        if let Some(sftp) = sftp_session.as_ref() {
                            let sftp = Arc::clone(sftp);
                            let streams = Arc::clone(&sftp_streams);
                            sftp_tasks.spawn(async move {
                                sftp_mux::apply_sftp_request(sftp.as_ref(), &streams, req).await;
                            });
                        } else {
                            reply_sftp_gone(req);
                        }
                    }
                }
            }
        }
    }

    // Publish the terminal state before best-effort network/SFTP cleanup so a
    // slow or unresponsive peer cannot hold the closed session open.
    let end = if clean_close {
        ConnectionState::Closed
    } else {
        ConnectionState::Lost("Connection lost.".into())
    };
    emit_conn_state(&from_tx, &repaint, end);

    for task in forward_tasks {
        task.abort();
    }
    abort_and_drain_tasks(&mut sftp_tasks, Duration::from_millis(800)).await;
    if let Some(ch) = agent_ch.take()
        && timeout(Duration::from_secs(1), ch.close()).await.is_err()
    {
        log::warn!("status agent channel close timed out");
    }
    if let Some(sftp) = sftp_session.as_ref() {
        let cleanup = async {
            if let Some(path) = agent_remote.as_ref() {
                let _ = sftp.remove_file(path).await;
            }
            for path in &cleanup_files {
                let _ = sftp.remove_file(path).await;
            }
            if let Some(dir) = cleanup_dir.as_deref() {
                let _ = sftp.remove_dir(dir).await;
            }
        };
        if timeout(Duration::from_secs(2), cleanup).await.is_err() {
            log::warn!("SFTP session cleanup timed out");
        }
    }

    if timeout(Duration::from_secs(1), channel.close())
        .await
        .is_err()
    {
        log::warn!("PTY channel close timed out");
    }
    if timeout(
        Duration::from_secs(1),
        handle.disconnect(Disconnect::ByApplication, "", "English"),
    )
    .await
    .is_err()
    {
        log::warn!("SSH disconnect timed out");
    }
    for jump in &jump_handles {
        if timeout(
            Duration::from_secs(1),
            jump.disconnect(Disconnect::ByApplication, "", "English"),
        )
        .await
        .is_err()
        {
            log::warn!("SSH jump host disconnect timed out");
        }
    }
    Ok(())
}

fn ingest_agent_bytes(
    line_buf: &mut Vec<u8>,
    data: &[u8],
    metrics: &SessionMetrics,
    repaint: &RepaintNotifier,
) {
    let mut frames = Vec::new();
    if let Err(e) = push_bytes(line_buf, data, &mut frames) {
        log::warn!("agent frame error: {e}");
        metrics.push_event(MetricsEvent::ParseError { error: e });
        repaint.request_repaint();
    }
    for frame in frames {
        let disk_present = frame.status_disk_present();
        if let Some(st) = frame.clone().into_remote_status() {
            log::debug!(
                "status agent patch ts={} host={:?} mem={} disk={}",
                st.ts_ms,
                st.hostname,
                st.mem.is_some(),
                disk_present
            );
            metrics.apply_agent_status_ex(st, disk_present);
            repaint.request_repaint();
            continue;
        }
        match frame {
            AgentToClient::Hello { agent, ver, .. } => {
                log::info!("remote agent hello: {agent} {ver}");
                metrics.push_event(MetricsEvent::Hello { agent, ver });
                repaint.request_repaint();
            }
            AgentToClient::Error { code, msg, .. } => {
                log::warn!("remote agent error {code}: {msg}");
                metrics.push_event(MetricsEvent::ParseError {
                    error: format!("{code}: {msg}"),
                });
                repaint.request_repaint();
            }
            AgentToClient::Pong { .. } | AgentToClient::Status { .. } => {}
        }
    }
}

/// Wait for the shell/exec request to be accepted while forwarding any early
/// banner/MOTD bytes so they are not lost.
async fn wait_shell_start(
    channel: &mut Channel<client::Msg>,
    from_tx: &ConnSender,
    repaint: &RepaintNotifier,
) -> Result<(), String> {
    loop {
        match timeout(Duration::from_secs(10), channel.wait()).await {
            Err(_) => return Err("timed out waiting for shell start".into()),
            Ok(None) => return Err("channel closed before shell start".into()),
            Ok(Some(ChannelMsg::Success)) => return Ok(()),
            Ok(Some(ChannelMsg::Failure)) => return Err("CHANNEL_FAILURE".into()),
            Ok(Some(ChannelMsg::Data { data }))
            | Ok(Some(ChannelMsg::ExtendedData { data, .. })) => {
                emit_conn_data(from_tx, repaint, data.to_vec());
            }
            Ok(Some(ChannelMsg::ExitStatus { exit_status })) => {
                return Err(format!("exited before shell start (status {exit_status})"));
            }
            Ok(Some(ChannelMsg::Eof)) | Ok(Some(ChannelMsg::Close)) => {
                return Err("closed before shell start".into());
            }
            Ok(Some(_)) => {}
        }
    }
}

async fn set_remote_mode(sftp: &russh_sftp::client::SftpSession, path: &str, mode: u32) {
    let attrs = russh_sftp::protocol::FileAttributes {
        permissions: Some(mode),
        ..Default::default()
    };
    if let Err(error) = sftp.set_metadata(path, attrs).await {
        log::debug!("setting mode on {path} failed: {error}");
    }
}

async fn upload_remote_runtime(
    sftp: &russh_sftp::client::SftpSession,
    base: &str,
    files: &[crate::shell_integration::RemoteFile],
) -> Result<(), String> {
    let base = crate::shell_integration::validate_remote_runtime_base(base)
        .ok_or_else(|| "invalid runtime base path".to_string())?
        .to_string();
    // Create all components leading to the private base (ignore "exists").
    let mut current = String::new();
    for part in base.split('/').filter(|part| !part.is_empty()) {
        current.push('/');
        current.push_str(part);
        let _ = sftp.create_dir(&current).await;
    }
    set_remote_mode(sftp, &base, 0o700).await;
    let mut dirs = std::collections::BTreeSet::new();
    for file in files {
        if let Some(parent) = std::path::Path::new(&file.path).parent()
            && let Some(parent) = parent.to_str()
        {
            dirs.insert(parent.to_string());
        }
    }
    for dir in dirs {
        let rel = dir
            .strip_prefix(&base)
            .ok_or_else(|| format!("runtime file outside base: {dir}"))?
            .trim_start_matches('/')
            .to_string();
        if rel.is_empty() {
            continue;
        }
        let mut current = base.clone();
        for part in rel.split('/').filter(|part| !part.is_empty()) {
            current.push('/');
            current.push_str(part);
            let _ = sftp.create_dir(&current).await;
            set_remote_mode(sftp, &current, 0o700).await;
        }
    }
    for file in files {
        sftp_mux::write_remote_bytes(sftp, &file.path, file.content.as_bytes())
            .await
            .map_err(|error| format!("{}: {error}", file.path))?;
        set_remote_mode(sftp, &file.path, 0o600).await;
    }
    Ok(())
}

async fn cleanup_remote_old_versions(sftp: &russh_sftp::client::SftpSession, base: &str) {
    let root = format!("{base}/shell-integration");
    let Ok(entries) = sftp.read_dir(&root).await else {
        return;
    };
    let current = crate::shell_integration::runtime_version_dir_name();
    for entry in entries {
        let name = entry.file_name();
        if name == current || !name.starts_with('v') || name.len() < 2 {
            continue;
        }
        if !name[1..].chars().all(|ch| ch.is_ascii_digit()) {
            continue;
        }
        let path = format!("{root}/{name}");
        if let Ok(meta) = sftp.metadata(&path).await
            && meta.is_dir()
        {
            remove_remote_dir_tree(sftp, path).await;
        }
    }
}

fn remove_remote_dir_tree<'a>(
    sftp: &'a russh_sftp::client::SftpSession,
    path: String,
) -> std::pin::Pin<Box<dyn std::future::Future<Output = ()> + Send + 'a>> {
    Box::pin(async move {
        let Ok(entries) = sftp.read_dir(&path).await else {
            return;
        };
        let mut children = Vec::new();
        for entry in entries {
            let child = format!("{path}/{}", entry.file_name());
            if let Ok(meta) = sftp.metadata(&child).await {
                if meta.is_dir() {
                    children.push(child);
                } else {
                    let _ = sftp.remove_file(&child).await;
                }
            }
        }
        for child in children {
            remove_remote_dir_tree(sftp, child).await;
        }
        let _ = sftp.remove_dir(&path).await;
    })
}

async fn detect_remote_shell(
    handle: &Handle<SshClient>,
) -> Option<(crate::shell_integration::ShellKind, String)> {
    let mut ch = timeout(Duration::from_secs(5), handle.channel_open_session())
        .await
        .ok()?
        .ok()?;
    let cmd = r#"/bin/sh -c 's="$SHELL"; if [ -z "$s" ]; then s=$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f7); fi; if [ -z "$s" ]; then s=$(awk -F: -v u="$(id -un)" '''$1==u{print $7;exit}''' /etc/passwd 2>/dev/null); fi; printf %s "$s"'"#;
    timeout(Duration::from_secs(5), ch.exec(true, cmd))
        .await
        .ok()?
        .ok()?;
    if wait_channel_success(&mut ch, "shell detect").await.is_err() {
        return None;
    }
    let mut out = Vec::new();
    loop {
        match timeout(Duration::from_secs(3), ch.wait()).await {
            Ok(Some(ChannelMsg::Data { data })) => out.extend_from_slice(&data),
            Ok(Some(ChannelMsg::Eof)) | Ok(Some(ChannelMsg::Close)) | Ok(None) | Err(_) => break,
            Ok(Some(ChannelMsg::ExitStatus { .. })) | Ok(Some(_)) => {}
        }
    }
    let shell = String::from_utf8_lossy(&out).trim().to_string();
    let kind = crate::shell_integration::ShellKind::detect(&shell);
    if kind == crate::shell_integration::ShellKind::Other {
        None
    } else {
        Some((kind, shell))
    }
}

async fn exec_capture(handle: &Handle<SshClient>, cmd: &str) -> Option<String> {
    let mut ch = timeout(Duration::from_secs(5), handle.channel_open_session())
        .await
        .ok()?
        .ok()?;
    timeout(Duration::from_secs(5), ch.exec(true, cmd))
        .await
        .ok()?
        .ok()?;
    if wait_channel_success(&mut ch, "remote probe").await.is_err() {
        return None;
    }
    let mut out = Vec::new();
    let mut exit_status = None;
    loop {
        match timeout(Duration::from_secs(3), ch.wait()).await {
            Ok(Some(ChannelMsg::Data { data })) => out.extend_from_slice(&data),
            Ok(Some(ChannelMsg::ExitStatus {
                exit_status: status,
            })) => {
                exit_status = Some(status);
            }
            Ok(Some(ChannelMsg::Eof)) | Ok(Some(ChannelMsg::Close)) | Ok(None) | Err(_) => break,
            Ok(Some(_)) => {}
        }
    }
    if exit_status.is_some_and(|status| status != 0) {
        return None;
    }
    let text = String::from_utf8_lossy(&out).trim().to_string();
    (!text.is_empty()).then_some(text)
}

fn fish_version_supports_init_command(version: &str) -> bool {
    let Some(token) = version
        .split_whitespace()
        .find(|part| part.chars().next().is_some_and(|c| c.is_ascii_digit()))
    else {
        return true;
    };
    let mut parts = token.split('.');
    let major = parts.next().and_then(|v| v.parse::<u32>().ok());
    let minor = parts.next().and_then(|v| v.parse::<u32>().ok());
    match (major, minor) {
        (Some(major), Some(minor)) => major > 2 || (major == 2 && minor >= 6),
        _ => true,
    }
}

async fn remote_fish_supports_init_command(handle: &Handle<SshClient>, shell_path: &str) -> bool {
    if shell_path.chars().any(|ch| ch.is_control()) || shell_path.contains('\0') {
        return false;
    }
    let command = format!(
        "{} --version",
        crate::shell_integration::posix_quote(shell_path)
    );
    let cmd = format!(
        "/bin/sh -c {}",
        crate::shell_integration::posix_quote(&command)
    );
    match exec_capture(handle, &cmd).await {
        Some(output) => fish_version_supports_init_command(&output),
        None => false,
    }
}

async fn detect_remote_windows_command(handle: &Handle<SshClient>) -> Option<String> {
    let comspec = exec_capture(handle, "cmd.exe /c echo %COMSPEC%").await?;
    if !comspec.to_ascii_lowercase().contains("cmd.exe") {
        return None;
    }
    let has = |output: Option<String>, executable: &str| {
        output.is_some_and(|text| text.to_ascii_lowercase().contains(executable))
    };
    let powershell = if has(
        exec_capture(handle, "cmd.exe /c where powershell.exe").await,
        "powershell.exe",
    ) {
        Some("powershell.exe")
    } else if has(
        exec_capture(handle, "cmd.exe /c where pwsh.exe").await,
        "pwsh.exe",
    ) {
        Some("pwsh.exe")
    } else {
        None
    };
    Some(crate::shell_integration::remote_windows_command(powershell))
}

async fn start_status_agent(
    handle: &Handle<SshClient>,
    _shared_sftp: Option<&russh_sftp::client::SftpSession>,
    _session_tag: &str,
) -> Result<(Channel<client::Msg>, Vec<u8>, Option<String>), String> {
    let mut ch = handle
        .channel_open_session()
        .await
        .map_err(|e| e.to_string())?;

    // OpenSSH always runs client commands as `$SHELL -c "<cmd>"`. Prefix env
    // assignments (`VAR=1 cmd`) are POSIX/bash-only — fish/csh reject them and
    // the channel closes with no stdout. Always wrap with `/bin/sh -c` so the
    // login shell only has to spawn an external command.
    //
    // Feed the script on stdin (`sh -s`) to avoid depending on SFTP write
    // visibility /tmp noexec edge cases. `sh -s` leaves `$0` as `sh`, so the
    // script cannot re-exec itself under stdbuf; prefix stdbuf here instead
    // (with a plain sh fallback when coreutils stdbuf is unavailable).
    let cmd = "/bin/sh -c 'export RSTERM_INTERVAL_MS=1000; if command -v stdbuf >/dev/null 2>&1; then exec stdbuf -oL -eL /bin/sh -s; else exec /bin/sh -s; fi'";
    log::info!("status agent exec cmd={cmd}");
    ch.exec(true, cmd).await.map_err(|e| e.to_string())?;
    wait_channel_success(&mut ch, "agent exec").await?;

    let script = agent_script_lf();
    ch.data(script.as_bytes())
        .await
        .map_err(|e| e.to_string())?;
    if !script.ends_with('\n') {
        ch.data(&b"\n"[..]).await.map_err(|e| e.to_string())?;
    }
    ch.eof().await.map_err(|e| e.to_string())?;

    Ok((ch, Vec::new(), None))
}

/// Drain channel messages until SSH `CHANNEL_SUCCESS` / `CHANNEL_FAILURE`.
async fn wait_channel_success(ch: &mut Channel<client::Msg>, what: &str) -> Result<(), String> {
    loop {
        match timeout(Duration::from_secs(10), ch.wait()).await {
            Err(_) => return Err(format!("{what}: timed out waiting for CHANNEL_SUCCESS")),
            Ok(None) => return Err(format!("{what}: channel closed before reply")),
            Ok(Some(ChannelMsg::Success)) => return Ok(()),
            Ok(Some(ChannelMsg::Failure)) => {
                return Err(format!("{what}: CHANNEL_FAILURE"));
            }
            Ok(Some(ChannelMsg::Eof)) | Ok(Some(ChannelMsg::Close)) => {
                return Err(format!("{what}: closed before reply"));
            }
            Ok(Some(ChannelMsg::ExitStatus { exit_status })) => {
                return Err(format!(
                    "{what}: exited before start (status {exit_status})"
                ));
            }
            Ok(Some(ChannelMsg::Data { data }))
            | Ok(Some(ChannelMsg::ExtendedData { data, .. })) => {
                // Extremely early output before SUCCESS — keep waiting, but log it.
                let preview = String::from_utf8_lossy(&data);
                log::warn!(
                    "{what}: early output before SUCCESS ({} bytes): {:?}",
                    data.len(),
                    preview.chars().take(200).collect::<String>()
                );
            }
            Ok(Some(other)) => {
                log::debug!("{what}: ignoring {other:?} while waiting for SUCCESS");
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reverse_routes_keep_distinct_bind_addresses_on_same_port() {
        let mut routes = HashMap::new();
        routes.insert(("127.0.0.1".to_string(), 9000), ("local-a".to_string(), 80));
        routes.insert(
            ("192.168.1.5".to_string(), 9000),
            ("local-b".to_string(), 81),
        );
        assert_eq!(
            lookup_reverse_route(&routes, "127.0.0.1", 9000),
            Some(("local-a".to_string(), 80))
        );
        assert_eq!(
            lookup_reverse_route(&routes, "192.168.1.5", 9000),
            Some(("local-b".to_string(), 81))
        );
        assert_eq!(lookup_reverse_route(&routes, "10.0.0.1", 9000), None);
    }

    #[tokio::test]
    async fn sftp_task_reaper_drains_completed_tasks() {
        let mut tasks = tokio::task::JoinSet::new();
        for _ in 0..64 {
            tasks.spawn(async {});
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
        assert!(!tasks.is_empty());
        reap_finished_sftp_tasks(&mut tasks);
        assert!(tasks.is_empty());
    }

    #[tokio::test]
    async fn shutdown_drain_returns_bounded_for_stuck_tasks() {
        let mut tasks = tokio::task::JoinSet::new();
        tasks.spawn(async {
            tokio::time::sleep(Duration::from_secs(30)).await;
        });
        let started = std::time::Instant::now();
        abort_and_drain_tasks(&mut tasks, Duration::from_millis(50)).await;
        assert!(
            started.elapsed() < Duration::from_secs(2),
            "shutdown must not wait for stuck background tasks"
        );
    }

    #[test]
    fn fish_version_fallback_threshold() {
        assert!(super::fish_version_supports_init_command(
            "fish, version 3.7.0"
        ));
        assert!(super::fish_version_supports_init_command(
            "fish, version 2.6.0"
        ));
        assert!(!super::fish_version_supports_init_command(
            "fish, version 2.5.0"
        ));
        assert!(!super::fish_version_supports_init_command(
            "fish, version 1.23.1"
        ));
    }
}
