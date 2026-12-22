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
use std::net::{TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use rust_lib_rsterm::api::engine::create_engine;
use serde_json::{Value, json};

mod http;
mod rpc;
mod state;
mod static_files;

use http::{parse_query, read_request, url_decode, write_response, write_response_with_headers};
use rpc::dispatch_rpc;
use state::{ServerContext, WebCache, refresh_cache, refresh_slow_caches};
use static_files::{discover_web_dir, resolve_static};

fn main() {
    let mut bind = std::env::var("RSTERM_WEB_BIND").unwrap_or_else(|_| "127.0.0.1:7337".into());
    let mut token = std::env::var("RSTERM_WEB_TOKEN")
        .ok()
        .filter(|s| !s.is_empty());
    let mut web_dir: Option<PathBuf> = std::env::var("RSTERM_WEB_DIR")
        .ok()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from);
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
            "--help" | "-h" => {
                println!(
                    "rsterm-server [--bind 127.0.0.1:7337] [--token TOKEN] [--web-dir DIR]\n\
                     Serves the shared rsTerminal Flutter web client and session backend."
                );
                return;
            }
            other => {
                eprintln!("Unknown argument: {other}");
                std::process::exit(2);
            }
        }
    }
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

    let engine = Arc::new(create_engine());
    let cache = Arc::new(Mutex::new(WebCache {
        sessions: engine.sessions(),
        session_version: 1,
        focused: engine.focused_session_id(),
        frames: HashMap::new(),
        terminal_files: HashMap::new(),
        files_frames: HashMap::new(),
        monitors: HashMap::new(),
        has_transfers: false,
        text_events: Vec::new(),
        next_event_seq: 0,
        clients: HashMap::new(),
    }));
    refresh_cache(&engine, &cache);

    let tick_engine = Arc::clone(&engine);
    let tick_cache = Arc::clone(&cache);
    thread::spawn(move || {
        let mut tick_count: u64 = 0;
        loop {
            let delta = tick_engine.tick();
            let mut cache = tick_cache.lock().unwrap();
            if delta.sessions_changed {
                cache.sessions = tick_engine.sessions();
                cache.session_version = cache.session_version.wrapping_add(1);
            }
            cache.focused = tick_engine.focused_session_id();
            for id in &delta.changed_ids {
                if let Some(frame) = tick_engine.terminal_frame(id.clone()) {
                    cache.frames.insert(id.clone(), frame);
                }
            }
            let terminal_ids: Vec<String> = cache
                .sessions
                .iter()
                .filter(|s| s.kind == "terminal")
                .map(|s| s.id.clone())
                .collect();
            for id in &terminal_ids {
                if !cache.frames.contains_key(id)
                    && let Some(frame) = tick_engine.terminal_frame(id.clone())
                {
                    cache.frames.insert(id.clone(), frame);
                }
            }
            cache.frames.retain(|id, _| terminal_ids.contains(id));
            cache.has_transfers = delta.has_transfers;
            for event in delta.text_edit_events {
                let seq = cache.next_event_seq.wrapping_add(1);
                cache.next_event_seq = seq;
                cache.text_events.push((seq, event));
            }
            if cache.text_events.len() > 256 {
                let remove = cache.text_events.len() - 256;
                cache.text_events.drain(0..remove);
            }
            if tick_count.is_multiple_of(10) {
                refresh_slow_caches(&tick_engine, &mut cache);
            }
            if tick_count.is_multiple_of(1200) {
                let cutoff = Instant::now() - Duration::from_secs(300);
                cache
                    .clients
                    .retain(|_, cursor| cursor.last_seen.is_none_or(|seen| seen >= cutoff));
            }
            tick_count = tick_count.wrapping_add(1);
            drop(cache);
            thread::sleep(Duration::from_millis(16));
        }
    });

    let context = Arc::new(ServerContext {
        engine,
        cache,
        web_dir,
        token,
    });

    let listener = match TcpListener::bind(&bind) {
        Ok(l) => l,
        Err(e) => {
            eprintln!("Failed to bind {bind}: {e}");
            log::error!("failed to bind {bind}: {e}");
            std::process::exit(1);
        }
    };
    let url_suffix = if context.token.is_some() {
        "?token=<token>"
    } else {
        ""
    };
    println!("rsTerminal web server listening on http://{bind}/{url_suffix}");
    log::info!("web server listening on http://{bind}/{url_suffix}");
    println!(
        "Serving Flutter web assets from {}",
        context.web_dir.display()
    );
    for stream in listener.incoming() {
        match stream {
            Ok(stream) => {
                let ctx = Arc::clone(&context);
                thread::spawn(move || {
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
            }
            Err(e) => log::warn!("accept error: {e}"),
        }
    }
}

fn handle_connection(mut stream: TcpStream, ctx: &ServerContext) -> std::io::Result<()> {
    stream.set_read_timeout(Some(Duration::from_secs(5)))?;
    stream.set_write_timeout(Some(Duration::from_secs(5)))?;
    let Some(request) = read_request(&mut stream)? else {
        return Ok(());
    };
    let raw_path = request.path.split('?').next().unwrap_or("/");
    let path = url_decode(raw_path);
    let query = request.path.split_once('?').map(|(_, q)| q).unwrap_or("");
    if path.starts_with("/api/") && !http::authorized(&request, query, ctx.token.as_deref()) {
        return write_response(
            &mut stream,
            403,
            "application/json",
            br#"{"ok":false,"error":"unauthorized"}"#,
        );
    }
    match (request.method.as_str(), path.as_str()) {
        ("GET", "/api/state") => {
            let cache = ctx.cache.lock().unwrap();
            let body = serde_json::to_vec(&json!({
                "ok": true,
                "sessions": cache.sessions,
                "focused": cache.focused,
            }))
            .unwrap_or_default();
            drop(cache);
            write_response(&mut stream, 200, "application/json", &body)
        }
        ("GET", "/api/frame") => {
            let params = parse_query(query);
            let id = params.get("id").cloned().unwrap_or_default();
            let revision: u64 = params
                .get("rev")
                .and_then(|v| v.parse().ok())
                .unwrap_or(u64::MAX);
            let cache = ctx.cache.lock().unwrap();
            let response = if let Some(frame) = cache.frames.get(&id) {
                if frame.revision == revision {
                    json!({"ok": true, "unchanged": true, "revision": frame.revision})
                } else {
                    json!({"ok": true, "unchanged": false, "frame": frame})
                }
            } else {
                json!({"ok": true, "unchanged": true, "revision": 0})
            };
            drop(cache);
            let body = serde_json::to_vec(&response).unwrap_or_default();
            write_response(&mut stream, 200, "application/json", &body)
        }
        ("POST", "/api/rpc") => {
            let value: Value = match serde_json::from_slice(&request.body) {
                Ok(v) => v,
                Err(e) => {
                    return write_response(
                        &mut stream,
                        400,
                        "application/json",
                        format!(r#"{{"ok":false,"error":"invalid json: {e}"}}"#).as_bytes(),
                    );
                }
            };
            let method = value.get("method").and_then(Value::as_str).unwrap_or("");
            let params = value
                .get("params")
                .filter(|p| p.is_object())
                .cloned()
                .unwrap_or_else(|| json!({}));
            let body =
                match dispatch_rpc(ctx, method, &params) {
                    Ok(result) => serde_json::to_vec(&json!({"ok": true, "result": result}))
                        .unwrap_or_default(),
                    Err(error) => serde_json::to_vec(&json!({"ok": false, "error": error}))
                        .unwrap_or_default(),
                };
            write_response(&mut stream, 200, "application/json", &body)
        }
        ("OPTIONS", _) => write_response(&mut stream, 204, "text/plain", &[]),
        ("GET", _) | ("HEAD", _) => serve_static(
            ctx,
            &mut stream,
            &path,
            request.headers.get("if-none-match").map(String::as_str),
        ),
        _ => write_response(&mut stream, 404, "text/plain", b"not found"),
    }
}

fn serve_static(
    ctx: &ServerContext,
    stream: &mut TcpStream,
    path: &str,
    if_none_match: Option<&str>,
) -> std::io::Result<()> {
    let response = resolve_static(&ctx.web_dir, path, if_none_match);
    let mut headers: Vec<(&str, &str)> = vec![("Cache-Control", "no-cache")];
    if let Some(etag) = response.etag.as_deref() {
        headers.push(("ETag", etag));
    }
    write_response_with_headers(
        stream,
        response.status,
        response.content_type,
        &response.body,
        &headers,
    )
}
