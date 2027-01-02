//! Headless HTTP server that serves the shared Flutter web client and exposes
//! the Rust engine over a compact JSON-RPC protocol.
//!
//! Module layout:
//! - [`http`]: minimal HTTP/1.1 parsing, auth and response writing.
//! - [`static_files`]: Flutter web bundle discovery and SPA routing.
//! - [`state`]: shared projection cache and server context.
//! - [`rpc`]: JSON-RPC dispatch and incremental poll payload projection.
//! - this module: CLI startup, background tick and connection routing.

use std::collections::HashMap;
use std::fs::File;
use std::io::{Seek, SeekFrom};
use std::net::{IpAddr, SocketAddr, TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use rust_lib_rsterm::api::engine::{create_engine, set_direct_file_drag_enabled};
use rust_lib_rsterm::server_support::{subscribe_runtime_wake, terminal_frame_if_changed};
use serde::Serialize;
use serde_json::value::RawValue;
use serde_json::{Value, json};

mod http;
mod rpc;
mod state;
mod static_files;
mod wire;

use http::{
    HostPolicy, Request, RequestError, ResponseOptions, normalize_host_input, parse_query,
    read_request_buffered, url_decode_path, write_response, write_response_opts,
    write_response_with_headers_opts,
};
use rpc::{RpcReply, dispatch_rpc};
use state::{
    AuthLimiter, LongPollLimiter, ServerContext, WebCache, install_encoded_terminal_frame,
    lock_cache, refresh_cache, refresh_slow_caches_unlocked, sessions_metadata_changed,
};
use static_files::{discover_web_dir, resolve_static_range};

/// Wake signal interrupting the Web server tick thread's idle wait.
#[derive(Default)]
struct TickWake {
    generation: Mutex<u64>,
    signal: Condvar,
}

impl TickWake {
    fn current(&self) -> u64 {
        let guard = self
            .generation
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        *guard
    }

    fn notify(&self) {
        let mut guard = self
            .generation
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        *guard = guard.wrapping_add(1);
        self.signal.notify_all();
    }

    fn wait(&self, seen: u64, timeout: Duration) {
        let guard = self
            .generation
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if *guard == seen {
            let _ = self.signal.wait_timeout(guard, timeout);
        }
    }
}

fn main() {
    // Keep the headless server's config/database/logs in a sibling directory
    // so it can run alongside the desktop application without sharing locks or
    // data.
    rsterm_data::set_config_dir_suffix("-server");
    // Browser clients cannot consume native virtual-file streams; keep the
    // headless server on the materialized temporary-path fallback.
    set_direct_file_drag_enabled(false);
    let mut bind = std::env::var("RSTERM_WEB_BIND").unwrap_or_else(|_| "127.0.0.1:7337".into());
    let mut token = std::env::var("RSTERM_WEB_TOKEN")
        .ok()
        .filter(|s| !s.is_empty());
    let mut web_dir: Option<PathBuf> = std::env::var("RSTERM_WEB_DIR")
        .ok()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from);
    let mut allow_hosts: Vec<String> = std::env::var("RSTERM_WEB_ALLOWED_HOSTS")
        .ok()
        .map(|value| {
            value
                .split(',')
                .map(str::trim)
                .filter(|v| !v.is_empty())
                .map(ToString::to_string)
                .collect()
        })
        .unwrap_or_default();
    let mut max_connections = std::env::var("RSTERM_WEB_MAX_CONNECTIONS")
        .ok()
        .and_then(|value| value.parse::<usize>().ok())
        .unwrap_or(128);
    let mut max_long_polls = std::env::var("RSTERM_WEB_MAX_LONG_POLLS")
        .ok()
        .and_then(|value| value.parse::<usize>().ok())
        .unwrap_or(32);
    let mut max_poll_wait_ms = std::env::var("RSTERM_WEB_MAX_POLL_WAIT_MS")
        .ok()
        .and_then(|value| value.parse::<u64>().ok())
        .unwrap_or(30_000);
    let mut secure_cookie = std::env::var("RSTERM_WEB_SECURE_COOKIE")
        .ok()
        .is_some_and(|value| {
            matches!(
                value.trim().to_ascii_lowercase().as_str(),
                "1" | "true" | "yes" | "on"
            )
        });
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--bind" | "-b" => {
                if let Some(value) = args.next() {
                    bind = value;
                }
            }
            "--token" | "-t" => {
                if let Some(value) = args.next() {
                    token = Some(value);
                }
            }
            "--web-dir" => {
                if let Some(value) = args.next() {
                    web_dir = Some(PathBuf::from(value));
                }
            }
            "--allow-host" => {
                if let Some(value) = args.next() {
                    allow_hosts.push(value);
                }
            }
            "--max-connections" => {
                if let Some(value) = args.next() {
                    match value.parse::<usize>() {
                        Ok(parsed) if parsed > 0 => max_connections = parsed,
                        _ => {
                            eprintln!("error: --max-connections must be a positive integer");
                            std::process::exit(2);
                        }
                    }
                }
            }
            "--max-long-polls" => {
                if let Some(value) = args.next() {
                    match value.parse::<usize>() {
                        Ok(parsed) if parsed > 0 => max_long_polls = parsed,
                        _ => {
                            eprintln!("error: --max-long-polls must be a positive integer");
                            std::process::exit(2);
                        }
                    }
                }
            }
            "--max-poll-wait-ms" => {
                if let Some(value) = args.next() {
                    match value.parse::<u64>() {
                        Ok(parsed) if parsed > 0 => max_poll_wait_ms = parsed,
                        _ => {
                            eprintln!("error: --max-poll-wait-ms must be a positive integer");
                            std::process::exit(2);
                        }
                    }
                }
            }
            "--secure-cookie" => {
                secure_cookie = true;
            }
            "--help" | "-h" => {
                println!(
                    "rsterm-server [--bind 127.0.0.1:7337] [--token TOKEN] [--web-dir DIR]\n\
                     [--allow-host HOST]... [--max-connections N] [--max-long-polls N]\n\
                     [--max-poll-wait-ms MS] [--secure-cookie]\n\
                     Serves the shared rsTerminal Flutter web client and session backend.\n\
                     Binding a non-loopback address requires --token (or RSTERM_WEB_TOKEN).\n\
                     Use --secure-cookie (or RSTERM_WEB_SECURE_COOKIE=1) behind HTTPS."
                );
                return;
            }
            other => {
                eprintln!("Unknown argument: {other}");
                std::process::exit(2);
            }
        }
    }
    if max_connections == 0 {
        eprintln!("error: max connections must be positive");
        std::process::exit(2);
    }
    let max_long_polls = max_long_polls.min(max_connections).max(1);
    let max_poll_wait_ms = max_poll_wait_ms.min(300_000);
    if token.as_deref().is_some_and(str::is_empty) {
        eprintln!("error: token must not be empty");
        std::process::exit(2);
    }
    let loopback = bind_is_loopback(&bind);
    if !loopback && token.is_none() {
        eprintln!(
            "error: refusing to bind non-loopback address {bind} without authentication; \
             pass --token TOKEN or set RSTERM_WEB_TOKEN"
        );
        std::process::exit(2);
    }
    let mut allowed_hosts = vec![
        "localhost".to_string(),
        "127.0.0.1".to_string(),
        "::1".to_string(),
    ];
    if let Some(host) = bind_host_name(&bind)
        && !is_wildcard_host(&host)
    {
        allowed_hosts.push(host);
    }
    for host in allow_hosts {
        if let Some(normalized) = normalize_host_input(&host) {
            allowed_hosts.push(normalized);
        } else {
            eprintln!("error: invalid --allow-host value: {host}");
            std::process::exit(2);
        }
    }
    let host_policy = HostPolicy::new(allowed_hosts, false);
    let Some(web_dir) = web_dir.or_else(discover_web_dir) else {
        eprintln!(
            "error: Flutter web assets not found. Build them with `flutter build web -t lib/main_web.dart --release --no-web-resources-cdn` or pass --web-dir DIR."
        );
        std::process::exit(2);
    };
    let config_dir = rust_lib_rsterm::api::engine::config_dir_path();
    let log_dir = if config_dir.is_empty() {
        None
    } else {
        Some(PathBuf::from(config_dir).join("logs"))
    };
    let default_level = if cfg!(debug_assertions) {
        rsterm_logging::LogLevel::Debug
    } else {
        rsterm_logging::LogLevel::Info
    };
    if let Err(err) = rsterm_logging::init_from_env(log_dir, default_level, true) {
        eprintln!("[log] initialization failed: {err}");
    }

    if rust_lib_rsterm::api::engine::database_needs_unlock() {
        let Some(password) = std::env::var("RSTERM_DB_PASSWORD")
            .ok()
            .filter(|value| !value.is_empty())
        else {
            eprintln!(
                "error: database is encrypted and locked; set RSTERM_DB_PASSWORD or unlock it from the desktop app first"
            );
            std::process::exit(2);
        };
        let result = rust_lib_rsterm::api::engine::unlock_database(password);
        if !result.ok {
            eprintln!(
                "error: failed to unlock encrypted database: {}",
                result
                    .message
                    .unwrap_or_else(|| "unknown error".to_string())
            );
            std::process::exit(2);
        }
    }

    let engine = Arc::new(create_engine());
    let cache = Arc::new(Mutex::new(WebCache {
        sessions: engine.sessions(),
        session_version: 1,
        focused: engine.focused_session_id(),
        frames: HashMap::new(),
        frame_revisions: HashMap::new(),
        frames_bytes: 0,
        frame_clock: 0,
        max_frame_bytes: 0,
        terminal_files: HashMap::new(),
        files_frames: HashMap::new(),
        monitors: HashMap::new(),
        has_transfers: false,
        text_events: Vec::new(),
        next_event_seq: 0,
        clients: HashMap::new(),
        generations: Default::default(),
    }));
    let poll_wake = Arc::new(Condvar::new());
    let update_lock = Arc::new(Mutex::new(()));
    if let Err(error) = refresh_cache(&engine, &cache, &poll_wake, &update_lock) {
        log::error!("initial web cache refresh failed: {error}");
    }

    let tick_signal = Arc::new(TickWake::default());
    {
        let signal = Arc::clone(&tick_signal);
        subscribe_runtime_wake(&engine, move || signal.notify());
    }

    let tick_engine = Arc::clone(&engine);
    let tick_cache = Arc::clone(&cache);
    let tick_poll_wake = Arc::clone(&poll_wake);
    let tick_engine_wake = Arc::clone(&tick_signal);
    let tick_update_lock = Arc::clone(&update_lock);
    thread::spawn(move || {
        let mut tick_count: u64 = 0;
        let mut last_prompt_ids: Vec<String> = Vec::new();
        let mut last_jobs_signature = String::new();
        let mut last_slow_refresh = Instant::now();
        loop {
            let seen = tick_engine_wake.current();
            let apply_guard = match tick_update_lock.lock() {
                Ok(guard) => guard,
                Err(poisoned) => {
                    log::error!("web update lock poisoned in tick thread; recovering");
                    poisoned.into_inner()
                }
            };
            let delta = tick_engine.tick();
            let mut changed = false;
            let mut slow_refresh = false;
            let mut frame_requests: Vec<(String, Option<u64>)> = Vec::new();
            let active;
            let has_transfers;
            {
                let mut cache = match tick_cache.lock() {
                    Ok(guard) => guard,
                    Err(poisoned) => {
                        log::error!("web cache lock poisoned in tick thread; recovering");
                        poisoned.into_inner()
                    }
                };
                let metadata_changed = delta.sessions_changed
                    && sessions_metadata_changed(&cache.sessions, &delta.sessions);
                if delta.sessions_changed {
                    cache.sessions = delta.sessions.clone();
                }
                let focused_changed = cache.focused != delta.focused_session_id;
                if focused_changed {
                    cache.focused = delta.focused_session_id.clone();
                }
                if metadata_changed || focused_changed {
                    changed = true;
                    cache.session_version = cache.session_version.wrapping_add(1);
                    cache.bump_sessions();
                    if metadata_changed {
                        let terminal_ids: std::collections::HashSet<String> = cache
                            .sessions
                            .iter()
                            .filter(|s| s.kind == "terminal")
                            .map(|s| s.id.clone())
                            .collect();
                        cache.retain_frames(&terminal_ids);
                        slow_refresh = true;
                    }
                }
                let jobs_signature = if delta.file_open_jobs.is_empty() {
                    if last_jobs_signature == "[]" {
                        None
                    } else {
                        Some("[]".to_string())
                    }
                } else {
                    Some(serde_json::to_string(&delta.file_open_jobs).unwrap_or_default())
                };
                if let Some(jobs_signature) = jobs_signature
                    && jobs_signature != last_jobs_signature
                {
                    last_jobs_signature = jobs_signature;
                    cache.bump_events();
                    changed = true;
                }
                for id in &delta.changed_ids {
                    let since = cache.frames.get(id).map(|frame| frame.revision);
                    frame_requests.push((id.clone(), since));
                }
                if cache.has_transfers != delta.has_transfers {
                    cache.has_transfers = delta.has_transfers;
                    cache.bump_transfers();
                    changed = true;
                }
                let has_text_events = !delta.text_edit_events.is_empty();
                if has_text_events {
                    cache.bump_events();
                    changed = true;
                }
                for event in delta.text_edit_events {
                    let seq = cache.next_event_seq.wrapping_add(1);
                    cache.next_event_seq = seq;
                    cache.text_events.push((seq, event));
                }
                if cache.text_events.len() > 256 {
                    let remove = cache.text_events.len() - 256;
                    cache.text_events.drain(0..remove);
                }
                active = !cache.sessions.is_empty() || cache.has_transfers || has_text_events;
                has_transfers = cache.has_transfers;
            }
            let mut encoded_frames = Vec::new();
            for (id, since) in frame_requests {
                if let Some(frame) = terminal_frame_if_changed(&tick_engine, &id, since) {
                    encoded_frames.push((
                        id,
                        frame.revision,
                        crate::wire::encode_terminal_frame(&frame),
                    ));
                }
            }
            let has_sessions = match tick_cache.lock() {
                Ok(cache) => !cache.sessions.is_empty(),
                Err(poisoned) => !poisoned.into_inner().sessions.is_empty(),
            };
            let slow_due = last_slow_refresh.elapsed() >= Duration::from_millis(500);
            let slow = if slow_refresh || (slow_due && has_sessions) {
                last_slow_refresh = Instant::now();
                match refresh_slow_caches_unlocked(&tick_engine, &tick_cache) {
                    Ok(slow) => Some(slow),
                    Err(error) => {
                        log::error!("web slow cache refresh failed: {error}");
                        None
                    }
                }
            } else {
                None
            };
            {
                let mut cache = match tick_cache.lock() {
                    Ok(guard) => guard,
                    Err(poisoned) => {
                        log::error!("web cache lock poisoned in tick thread; recovering");
                        poisoned.into_inner()
                    }
                };
                for (id, revision, encoded) in encoded_frames {
                    if install_encoded_terminal_frame(&mut cache, id, revision, encoded) {
                        changed = true;
                    }
                }
                if let Some(slow) = slow {
                    if slow.terminal_files {
                        cache.bump_terminal_files();
                        changed = true;
                    }
                    if slow.files_frames {
                        cache.bump_files_frames();
                        changed = true;
                    }
                    if slow.monitors {
                        cache.bump_monitors();
                        changed = true;
                    }
                }
                let prompt_ids: Vec<String> = tick_engine
                    .host_key_prompts()
                    .into_iter()
                    .map(|prompt| prompt.id)
                    .collect();
                if prompt_ids != last_prompt_ids {
                    last_prompt_ids = prompt_ids;
                    cache.bump_prompts();
                    changed = true;
                }
                if tick_count.is_multiple_of(1200) {
                    let cutoff = Instant::now() - Duration::from_secs(300);
                    cache
                        .clients
                        .retain(|_, cursor| cursor.last_seen.is_none_or(|seen| seen >= cutoff));
                }
                tick_count = tick_count.wrapping_add(1);
                if changed {
                    tick_poll_wake.notify_all();
                }
            }
            drop(apply_guard);
            tick_engine_wake.wait(seen, tick_sleep(active, has_transfers));
        }
    });

    let context = Arc::new(ServerContext {
        engine,
        cache,
        web_dir,
        token,
        secure_cookie,
        host_policy,
        poll_wake,
        long_polls: LongPollLimiter::new(max_long_polls),
        max_poll_wait_ms,
        update_lock,
        auth_limiter: AuthLimiter::new(),
    });

    let listener = match TcpListener::bind(&bind) {
        Ok(l) => l,
        Err(e) => {
            eprintln!("Failed to bind {bind}: {e}");
            log::error!("failed to bind {bind}: {e}");
            std::process::exit(1);
        }
    };
    let local_addr = match listener.local_addr() {
        Ok(addr) => addr,
        Err(e) => {
            eprintln!("Failed to inspect bound address: {e}");
            log::error!("failed to inspect bound address: {e}");
            std::process::exit(1);
        }
    };
    let url_suffix = if context.token.is_some() {
        "?token=<token>"
    } else {
        ""
    };
    println!("rsTerminal web server listening on http://{local_addr}/{url_suffix}");
    log::info!("web server listening on http://{local_addr}/{url_suffix}");
    println!(
        "Serving Flutter web assets from {}",
        context.web_dir.display()
    );
    use std::io::Write as _;
    let _ = std::io::stdout().flush();
    let active_connections = Arc::new(AtomicUsize::new(0));
    for stream in listener.incoming() {
        match stream {
            Ok(mut stream) => {
                let current = active_connections.fetch_add(1, Ordering::AcqRel) + 1;
                if current > max_connections {
                    active_connections.fetch_sub(1, Ordering::AcqRel);
                    let _ = write_response(
                        &mut stream,
                        503,
                        "application/json",
                        br#"{"ok":false,"error":"server busy"}"#,
                    );
                    continue;
                }
                let ctx = Arc::clone(&context);
                let guard = ActiveConnection(Arc::clone(&active_connections));
                let spawn = thread::Builder::new()
                    .name("rsterm-http".into())
                    .spawn(move || {
                        let _guard = guard;
                        if let Err(e) = handle_connection(stream, &ctx) {
                            if matches!(
                                e.kind(),
                                std::io::ErrorKind::ConnectionReset
                                    | std::io::ErrorKind::BrokenPipe
                                    | std::io::ErrorKind::UnexpectedEof
                            ) {
                                log::debug!("HTTP client disconnected early: {e}");
                            } else {
                                log::warn!("HTTP connection error: {e}");
                            }
                        }
                    });
                if let Err(e) = spawn {
                    log::warn!("failed to spawn HTTP worker: {e}");
                }
            }
            Err(e) => log::warn!("accept error: {e}"),
        }
    }
}

fn tick_sleep(active: bool, has_transfers: bool) -> Duration {
    if has_transfers {
        Duration::from_millis(50)
    } else if active {
        Duration::from_millis(200)
    } else {
        Duration::from_millis(1000)
    }
}

struct ActiveConnection(Arc<AtomicUsize>);

impl Drop for ActiveConnection {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::AcqRel);
    }
}

fn bind_host_name(bind: &str) -> Option<String> {
    if let Ok(addr) = bind.parse::<SocketAddr>() {
        return Some(addr.ip().to_string());
    }
    let bind = bind.trim();
    if let Some(rest) = bind.strip_prefix('[') {
        return rest.find(']').map(|end| rest[..end].to_ascii_lowercase());
    }
    let host = bind
        .rsplit_once(':')
        .map(|(host, _)| host)
        .unwrap_or(bind)
        .trim();
    if host.is_empty() {
        None
    } else {
        Some(host.to_ascii_lowercase())
    }
}

fn is_wildcard_host(host: &str) -> bool {
    matches!(host, "0.0.0.0" | "::" | "[::]")
}

fn bind_is_loopback(bind: &str) -> bool {
    if let Ok(addr) = bind.parse::<SocketAddr>() {
        return addr.ip().is_loopback();
    }
    let Some(host) = bind_host_name(bind) else {
        return false;
    };
    host.eq_ignore_ascii_case("localhost")
        || host
            .parse::<IpAddr>()
            .map(|ip| ip.is_loopback())
            .unwrap_or(false)
}

fn write_json(
    stream: &mut TcpStream,
    status: u16,
    value: &Value,
    options: ResponseOptions,
) -> std::io::Result<()> {
    match serde_json::to_vec(value) {
        Ok(body) => write_response_opts(stream, status, "application/json", &body, options),
        Err(e) => {
            log::error!("JSON serialization failed: {e}");
            write_response_opts(
                stream,
                500,
                "application/json",
                br#"{"ok":false,"error":"serialization failed"}"#,
                options,
            )
        }
    }
}

fn write_serialized_json<T: Serialize>(
    stream: &mut TcpStream,
    status: u16,
    value: &T,
    options: ResponseOptions,
) -> std::io::Result<()> {
    match serde_json::to_vec(value) {
        Ok(body) => write_response_opts(stream, status, "application/json", &body, options),
        Err(e) => {
            log::error!("JSON serialization failed: {e}");
            write_response_opts(
                stream,
                500,
                "application/json",
                br#"{"ok":false,"error":"serialization failed"}"#,
                options,
            )
        }
    }
}

fn request_keep_alive(request: &Request) -> bool {
    let connection = request
        .headers
        .get("connection")
        .map(|value| value.to_ascii_lowercase())
        .unwrap_or_default();
    let tokens: Vec<&str> = connection.split(',').map(str::trim).collect();
    if tokens.contains(&"close") {
        return false;
    }
    if tokens.contains(&"keep-alive") {
        return true;
    }
    request.http11
}

const MAX_CONNECTION_REQUESTS: u32 = 4096;
const MAX_CONNECTION_LIFETIME: Duration = Duration::from_secs(30 * 60);

fn keep_alive_within_limits(request: &Request, requests: u32, elapsed: Duration) -> bool {
    request_keep_alive(request)
        && requests < MAX_CONNECTION_REQUESTS
        && elapsed < MAX_CONNECTION_LIFETIME
}

fn handle_connection(mut stream: TcpStream, ctx: &ServerContext) -> std::io::Result<()> {
    stream.set_read_timeout(Some(Duration::from_secs(30)))?;
    stream.set_write_timeout(Some(Duration::from_secs(5)))?;
    let mut pending = Vec::new();
    let started = Instant::now();
    let mut requests = 0u32;
    loop {
        let request = match read_request_buffered(&mut stream, &mut pending) {
            Ok(Some(request)) => request,
            Ok(None) => return Ok(()),
            Err(RequestError::PayloadTooLarge) => {
                return write_response(
                    &mut stream,
                    413,
                    "application/json",
                    br#"{"ok":false,"error":"request body too large"}"#,
                );
            }
            Err(RequestError::BadRequest(message)) => {
                return write_response(
                    &mut stream,
                    400,
                    "application/json",
                    format!(r#"{{"ok":false,"error":"{message}"}}"#).as_bytes(),
                );
            }
            Err(RequestError::Io(error)) => return Err(error),
        };
        requests = requests.saturating_add(1);
        let keep_alive = keep_alive_within_limits(&request, requests, started.elapsed());
        let options = ResponseOptions {
            include_body: true,
            keep_alive,
        };
        handle_request(&mut stream, ctx, &request, options)?;
        if !keep_alive {
            return Ok(());
        }
    }
}

fn handle_request(
    stream: &mut TcpStream,
    ctx: &ServerContext,
    request: &Request,
    options: ResponseOptions,
) -> std::io::Result<()> {
    let raw_path = request.path.split('?').next().unwrap_or("/");
    let path = url_decode_path(raw_path);
    let query = request.path.split_once('?').map(|(_, q)| q).unwrap_or("");
    if path.starts_with("/api/") {
        if !ctx.host_policy.allows_request(request) {
            return write_response_opts(
                stream,
                403,
                "application/json",
                br#"{"ok":false,"error":"forbidden host or origin"}"#,
                options,
            );
        }
        if path != "/api/login" {
            if !http::authorized(request, query, ctx.token.as_deref()) {
                let now = Instant::now();
                if ctx.auth_limiter.is_limited(now) {
                    return write_response_opts(
                        stream,
                        429,
                        "application/json",
                        br#"{"ok":false,"error":"too many failed authentication attempts"}"#,
                        options,
                    );
                }
                ctx.auth_limiter.record_failure(now);
                return write_response_opts(
                    stream,
                    403,
                    "application/json",
                    br#"{"ok":false,"error":"unauthorized"}"#,
                    options,
                );
            }
            ctx.auth_limiter.record_success();
        }
    }
    if request.method == "POST" && matches!(path.as_str(), "/api/rpc" | "/api/login") {
        let content_type = request
            .headers
            .get("content-type")
            .map(|value| value.trim().to_ascii_lowercase())
            .unwrap_or_default();
        if !content_type.starts_with("application/json") {
            return write_response_opts(
                stream,
                415,
                "application/json",
                br#"{"ok":false,"error":"Content-Type must be application/json"}"#,
                options,
            );
        }
    }
    match (request.method.as_str(), path.as_str()) {
        ("GET", "/healthz") | ("HEAD", "/healthz") => {
            let body = br#"{"ok":true}"#;
            let headers = [("Content-Type", "application/json")];
            let response = ResponseOptions {
                include_body: request.method == "GET",
                keep_alive: options.keep_alive,
            };
            write_response_with_headers_opts(
                stream,
                200,
                "application/json",
                body,
                &headers,
                response,
            )
        }
        ("POST", "/api/login") => {
            if !http::login_authorized(request, query, ctx.token.as_deref()) {
                let now = Instant::now();
                if ctx.auth_limiter.is_limited(now) {
                    return write_response_opts(
                        stream,
                        429,
                        "application/json",
                        br#"{"ok":false,"error":"too many failed authentication attempts"}"#,
                        options,
                    );
                }
                ctx.auth_limiter.record_failure(now);
                return write_response_opts(
                    stream,
                    403,
                    "application/json",
                    br#"{"ok":false,"error":"unauthorized"}"#,
                    options,
                );
            }
            ctx.auth_limiter.record_success();
            if let Some(token) = ctx.token.as_deref() {
                let cookie = http::auth_cookie_header_with_secure(token, ctx.secure_cookie);
                return write_response_with_headers_opts(
                    stream,
                    200,
                    "application/json",
                    br#"{"ok":true}"#,
                    &[("Set-Cookie", cookie.as_str())],
                    options,
                );
            }
            write_response_opts(stream, 200, "application/json", br#"{"ok":true}"#, options)
        }
        ("GET", "/api/state") => {
            let cache = match lock_cache(&ctx.cache) {
                Ok(cache) => cache,
                Err(error) => {
                    log::error!("{error}");
                    return write_response_opts(
                        stream,
                        500,
                        "application/json",
                        br#"{"ok":false,"error":"cache unavailable"}"#,
                        options,
                    );
                }
            };
            let body = json!({
                "ok": true,
                "sessions": cache.sessions,
                "focused": cache.focused,
            });
            drop(cache);
            write_json(stream, 200, &body, options)
        }
        ("GET", "/api/frame") => {
            let params = parse_query(query);
            let id = params.get("id").cloned().unwrap_or_default();
            let revision: u64 = params
                .get("rev")
                .and_then(|v| v.parse().ok())
                .unwrap_or(u64::MAX);
            let cache = match lock_cache(&ctx.cache) {
                Ok(cache) => cache,
                Err(error) => {
                    log::error!("{error}");
                    return write_response_opts(
                        stream,
                        500,
                        "application/json",
                        br#"{"ok":false,"error":"cache unavailable"}"#,
                        options,
                    );
                }
            };
            #[derive(Serialize)]
            struct FrameResponse<'a> {
                ok: bool,
                unchanged: bool,
                #[serde(skip_serializing_if = "Option::is_none")]
                revision: Option<u64>,
                #[serde(skip_serializing_if = "Option::is_none")]
                frame: Option<&'a RawValue>,
            }
            let changed_frame = match cache.frames.get(&id) {
                Some(frame) if frame.revision != revision => Some(Arc::clone(&frame.value)),
                _ => None,
            };
            if let Some(frame) = changed_frame {
                drop(cache);
                let response = FrameResponse {
                    ok: true,
                    unchanged: false,
                    revision: None,
                    frame: Some(frame.as_ref()),
                };
                return write_serialized_json(stream, 200, &response, options);
            }
            let response = if let Some(frame) = cache.frames.get(&id) {
                FrameResponse {
                    ok: true,
                    unchanged: true,
                    revision: Some(frame.revision),
                    frame: None,
                }
            } else {
                FrameResponse {
                    ok: true,
                    unchanged: true,
                    revision: Some(0),
                    frame: None,
                }
            };
            drop(cache);
            write_serialized_json(stream, 200, &response, options)
        }
        ("GET", "/api/terminal-image") | ("HEAD", "/api/terminal-image") => serve_terminal_image(
            stream,
            ctx,
            query,
            request.headers.get("if-none-match").map(String::as_str),
            request.method == "HEAD",
            options,
        ),

        ("POST", "/api/rpc") => {
            let value: Value = match serde_json::from_slice(&request.body) {
                Ok(v) => v,
                Err(e) => {
                    return write_response_opts(
                        stream,
                        400,
                        "application/json",
                        format!(r#"{{"ok":false,"error":"invalid json: {e}"}}"#).as_bytes(),
                        options,
                    );
                }
            };
            let method = value.get("method").and_then(Value::as_str).unwrap_or("");
            let params = value
                .get("params")
                .filter(|p| p.is_object())
                .cloned()
                .unwrap_or_else(|| json!({}));
            let requested_wait_ms = if method == "webPoll" {
                rpc::parse_wait_ms(&params).unwrap_or(0)
            } else {
                0
            };
            let _long_poll_guard = if requested_wait_ms > 0 {
                match ctx.long_polls.try_acquire() {
                    Some(guard) => Some(guard),
                    None => {
                        return write_json(
                            stream,
                            503,
                            &json!({"ok": false, "error": "server busy: too many long polls"}),
                            options,
                        );
                    }
                }
            } else {
                None
            };
            match dispatch_rpc(ctx, method, &params) {
                Ok(RpcReply::Value(result)) => {
                    let body = json!({"ok": true, "result": result});
                    write_json(stream, 200, &body, options)
                }
                Ok(RpcReply::WebPoll(result)) => {
                    #[derive(Serialize)]
                    struct RpcOk<'a, T: Serialize> {
                        ok: bool,
                        result: &'a T,
                    }
                    let body = RpcOk {
                        ok: true,
                        result: &result,
                    };
                    write_serialized_json(stream, 200, &body, options)
                }
                Err(error) => {
                    let body = json!({"ok": false, "error": error});
                    write_json(stream, 200, &body, options)
                }
            }
        }
        ("OPTIONS", _) => write_response_opts(stream, 204, "text/plain", &[], options),
        ("GET", _) | ("HEAD", _) => serve_static(
            ctx,
            stream,
            &path,
            request.headers.get("if-none-match").map(String::as_str),
            request.headers.get("range").map(String::as_str),
            request.method == "HEAD",
            options.keep_alive,
        ),
        _ => write_response_opts(stream, 404, "text/plain", b"not found", options),
    }
}

fn terminal_image_etag(bytes: &[u8]) -> String {
    let mut hash = 0xcbf2_9ce4_8422_2325u64;
    for byte in bytes {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    format!("\"img-{hash:016x}-{}\"", bytes.len())
}

fn serve_terminal_image(
    stream: &mut TcpStream,
    ctx: &ServerContext,
    query: &str,
    if_none_match: Option<&str>,
    head: bool,
    options: ResponseOptions,
) -> std::io::Result<()> {
    let params = http::parse_query(query);
    let Some(id) = params.get("id").cloned() else {
        return write_response_opts(
            stream,
            400,
            "application/json",
            br#"{"ok":false,"error":"missing terminal session id"}"#,
            options,
        );
    };
    let Some(image_id) = params
        .get("imageId")
        .and_then(|value| value.parse::<u32>().ok())
    else {
        return write_response_opts(
            stream,
            400,
            "application/json",
            br#"{"ok":false,"error":"missing or invalid imageId"}"#,
            options,
        );
    };
    let Some(bytes) = ctx.engine.terminal_image(id, image_id) else {
        return write_response_opts(
            stream,
            404,
            "application/json",
            br#"{"ok":false,"error":"terminal image not found"}"#,
            options,
        );
    };
    let etag = terminal_image_etag(&bytes);
    let cache_control = "private, max-age=31536000, immutable";
    if if_none_match.is_some_and(|value| value.trim() == etag) {
        return write_response_with_headers_opts(
            stream,
            304,
            "image/png",
            &[],
            &[("ETag", etag.as_str()), ("Cache-Control", cache_control)],
            ResponseOptions {
                include_body: false,
                keep_alive: options.keep_alive,
            },
        );
    }
    write_response_with_headers_opts(
        stream,
        200,
        "image/png",
        &bytes,
        &[("ETag", etag.as_str()), ("Cache-Control", cache_control)],
        ResponseOptions {
            include_body: !head,
            keep_alive: options.keep_alive,
        },
    )
}

fn serve_static(
    ctx: &ServerContext,
    stream: &mut TcpStream,
    path: &str,
    if_none_match: Option<&str>,
    range: Option<&str>,
    head: bool,
    keep_alive: bool,
) -> std::io::Result<()> {
    let response = resolve_static_range(&ctx.web_dir, path, if_none_match, range);
    write_static_response(stream, &response, head, keep_alive)
}

fn write_static_response(
    stream: &mut TcpStream,
    response: &static_files::StaticResponse,
    head: bool,
    keep_alive: bool,
) -> std::io::Result<()> {
    let mut headers: Vec<(&str, &str)> = vec![("Cache-Control", "no-cache")];
    if let Some(etag) = response.etag.as_deref() {
        headers.push(("ETag", etag));
    }
    if response.file.is_some() || response.status == 416 {
        headers.push(("Accept-Ranges", "bytes"));
    }
    if let Some(content_range) = response.content_range.as_deref() {
        headers.push(("Content-Range", content_range));
    }
    if let Some(file) = &response.file {
        let mut handle = match File::open(&file.path) {
            Ok(handle) => handle,
            Err(error) => {
                log::warn!(
                    "failed to open static asset {}: {error}",
                    file.path.display()
                );
                return write_response_opts(
                    stream,
                    500,
                    "application/json",
                    br#"{"ok":false,"error":"static asset unavailable"}"#,
                    ResponseOptions {
                        include_body: !head,
                        keep_alive,
                    },
                );
            }
        };
        if let Err(error) = handle.seek(SeekFrom::Start(file.offset)) {
            log::warn!(
                "failed to seek static asset {}: {error}",
                file.path.display()
            );
            return write_response_opts(
                stream,
                500,
                "application/json",
                br#"{"ok":false,"error":"static asset unavailable"}"#,
                ResponseOptions {
                    include_body: !head,
                    keep_alive,
                },
            );
        }
        return http::write_file_response_opts(
            stream,
            response.status,
            response.content_type,
            &mut handle,
            file.length,
            &headers,
            ResponseOptions {
                include_body: !head,
                keep_alive,
            },
        );
    }
    write_response_with_headers_opts(
        stream,
        response.status,
        response.content_type,
        &response.body,
        &headers,
        ResponseOptions {
            include_body: !head,
            keep_alive,
        },
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_loopback_binds() {
        assert!(bind_is_loopback("127.0.0.1:7337"));
        assert!(bind_is_loopback("localhost:7337"));
        assert!(bind_is_loopback("[::1]:7337"));
        assert!(!bind_is_loopback("0.0.0.0:7337"));
        assert!(!bind_is_loopback("[::]:7337"));
        assert!(!bind_is_loopback("192.168.1.5:7337"));
    }

    #[test]
    fn idle_tick_backs_off_when_no_sessions_are_active() {
        assert_eq!(tick_sleep(true, false), Duration::from_millis(200));
        assert_eq!(tick_sleep(false, false), Duration::from_millis(1000));
        assert_eq!(tick_sleep(true, true), Duration::from_millis(50));
    }

    #[test]
    fn engine_wake_interrupts_tick_wait() {
        let wake = TickWake::default();
        let seen = wake.current();
        wake.notify();
        let started = Instant::now();
        wake.wait(seen, Duration::from_secs(2));
        assert!(
            started.elapsed() < Duration::from_millis(500),
            "tick wait did not observe a pending wake notification"
        );
    }

    #[test]
    fn static_head_omits_body_but_keeps_headers() {
        use std::io::Read;
        let response = static_files::StaticResponse {
            status: 200,
            content_type: "text/html; charset=utf-8",
            body: b"<html>hello</html>".to_vec(),
            etag: Some("\"v1\"".into()),
            file: None,
            content_range: None,
        };
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            write_static_response(&mut stream, &response, true, false).unwrap();
        });
        let mut client = std::net::TcpStream::connect(addr).unwrap();
        let mut raw = Vec::new();
        client.read_to_end(&mut raw).unwrap();
        server.join().unwrap();
        let text = String::from_utf8_lossy(&raw);
        assert!(text.contains("Content-Length: 18\r\n"));
        assert!(text.contains("ETag: \"v1\"\r\n"));
        assert!(text.ends_with("\r\n\r\n"));
        assert!(!text.contains("<html>"));
    }

    #[test]
    fn keep_alive_respects_request_count_and_lifetime_caps() {
        let request = Request {
            method: "GET".into(),
            path: "/healthz".into(),
            http11: true,
            headers: HashMap::new(),
            body: Vec::new(),
        };
        assert!(keep_alive_within_limits(
            &request,
            1,
            Duration::from_secs(1)
        ));
        assert!(!keep_alive_within_limits(
            &request,
            MAX_CONNECTION_REQUESTS,
            Duration::from_secs(1)
        ));
        assert!(!keep_alive_within_limits(
            &request,
            1,
            MAX_CONNECTION_LIFETIME
        ));
    }

    #[test]
    fn terminal_image_etag_changes_with_content() {
        let a = terminal_image_etag(b"\x89PNG-aaa");
        let b = terminal_image_etag(b"\x89PNG-bbb");
        assert_ne!(a, b);
        assert!(a.starts_with("\"img-"));
        assert!(a.ends_with("\""));
        assert!(a.contains("-8\""));
    }

    #[test]
    fn extracts_bind_hosts_and_wildcards() {
        assert_eq!(
            bind_host_name("127.0.0.1:7337").as_deref(),
            Some("127.0.0.1")
        );
        assert_eq!(bind_host_name("[::1]:7337").as_deref(), Some("::1"));
        assert_eq!(
            bind_host_name("example.local:7337").as_deref(),
            Some("example.local")
        );
        assert!(is_wildcard_host("0.0.0.0"));
        assert!(is_wildcard_host("::"));
        assert!(!is_wildcard_host("127.0.0.1"));
    }
}
