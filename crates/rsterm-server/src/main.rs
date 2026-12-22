use std::collections::{HashMap, HashSet};
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use rust_lib_rsterm::api::engine::{Engine, create_engine};
use rust_lib_rsterm::api::types::{
    CommandData, ConnectionData, FileManagerFrame, FileOpenJobData, MonitorData, RuntimeDelta,
    SessionFilesData, SessionInfo, TerminalFrame, TextEditEventData,
};
use serde::Serialize;
use serde::de::DeserializeOwned;
use serde_json::{Map, Value, json};

const INDEX_HTML: &str = include_str!("../web/index.html");
const APP_JS: &str = include_str!("../web/app.js");
const STYLE_CSS: &str = include_str!("../web/style.css");

#[derive(Default)]
struct ClientCursor {
    initialized: bool,
    session_version: u64,
    known_sessions: HashSet<String>,
    frame_revs: HashMap<String, u64>,
    terminal_file_revs: HashMap<String, u64>,
    files_revs: HashMap<String, u64>,
    monitor_revs: HashMap<String, u64>,
    event_seq: u64,
    last_seen: Option<Instant>,
}

struct WebCache {
    sessions: Vec<SessionInfo>,
    session_version: u64,
    focused: Option<String>,
    frames: HashMap<String, TerminalFrame>,
    terminal_files: HashMap<String, (u64, SessionFilesData)>,
    files_frames: HashMap<String, (u64, FileManagerFrame)>,
    monitors: HashMap<String, (u64, MonitorData)>,
    jobs: Vec<FileOpenJobData>,
    has_transfers: bool,
    text_events: Vec<(u64, TextEditEventData)>,
    next_event_seq: u64,
    clients: HashMap<String, ClientCursor>,
}

struct ServerContext {
    engine: Arc<Engine>,
    cache: Arc<Mutex<WebCache>>,
    web_dir: Option<PathBuf>,
    token: Option<String>,
}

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
    if web_dir.is_none() {
        web_dir = discover_web_dir();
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
        jobs: Vec::new(),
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
            cache.jobs = delta.file_open_jobs;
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
            std::process::exit(1);
        }
    };
    let url_suffix = if context.token.is_some() {
        "?token=<token>"
    } else {
        ""
    };
    println!("rsTerminal web server listening on http://{bind}/{url_suffix}");
    if let Some(dir) = &context.web_dir {
        println!("Serving Flutter web assets from {}", dir.display());
    }
    for stream in listener.incoming() {
        match stream {
            Ok(stream) => {
                let ctx = Arc::clone(&context);
                thread::spawn(move || {
                    if let Err(e) = handle_connection(stream, &ctx) {
                        eprintln!("HTTP connection error: {e}");
                    }
                });
            }
            Err(e) => eprintln!("Accept error: {e}"),
        }
    }
}

fn discover_web_dir() -> Option<PathBuf> {
    if let Ok(exe) = std::env::current_exe()
        && let Some(dir) = exe.parent()
    {
        let adjacent = dir.join("web");
        if adjacent.join("index.html").is_file() {
            return Some(adjacent);
        }
        if let Some(prefix) = dir.parent() {
            let share = prefix.join("share/rsterm-server/web");
            if share.join("index.html").is_file() {
                return Some(share);
            }
        }
    }
    let dev = PathBuf::from("flutter/build/web");
    if dev.join("index.html").is_file() {
        return Some(dev);
    }
    None
}

fn refresh_cache(engine: &Engine, cache: &Mutex<WebCache>) {
    let sessions = engine.sessions();
    let mut cache = cache.lock().unwrap();
    if cache.sessions.len() != sessions.len()
        || cache.sessions.iter().zip(sessions.iter()).any(|(a, b)| {
            a.id != b.id || a.state != b.state || a.title != b.title || a.label != b.label
        })
    {
        cache.session_version = cache.session_version.wrapping_add(1);
    }
    cache.sessions = sessions.clone();
    cache.focused = engine.focused_session_id();
    for session in sessions.iter().filter(|s| s.kind == "terminal") {
        if let Some(frame) = engine.terminal_frame(session.id.clone()) {
            cache.frames.insert(session.id.clone(), frame);
        }
    }
    refresh_slow_caches(engine, &mut cache);
}

fn refresh_slow_caches(engine: &Engine, cache: &mut WebCache) {
    let sessions = cache.sessions.clone();
    let terminal_ids: HashSet<String> = sessions
        .iter()
        .filter(|s| s.kind == "terminal")
        .map(|s| s.id.clone())
        .collect();
    let files_ids: HashSet<String> = sessions
        .iter()
        .filter(|s| s.kind == "files")
        .map(|s| s.id.clone())
        .collect();
    let all_ids: HashSet<String> = sessions.iter().map(|s| s.id.clone()).collect();
    for id in &terminal_ids {
        let revision = engine.terminal_files_revision(id.clone());
        if cache.terminal_files.get(id).map(|entry| entry.0) != Some(revision)
            && let Some(data) = engine.terminal_files(id.clone())
        {
            cache.terminal_files.insert(id.clone(), (revision, data));
        }
    }
    for id in &files_ids {
        let revision = engine.files_revision(id.clone());
        if cache.files_frames.get(id).map(|entry| entry.0) != Some(revision)
            && let Some(frame) = engine.files_frame(id.clone())
        {
            cache.files_frames.insert(id.clone(), (revision, frame));
        }
    }
    for id in &all_ids {
        let revision = engine.monitor_revision(id.clone());
        if cache.monitors.get(id).map(|entry| entry.0) != Some(revision) {
            cache
                .monitors
                .insert(id.clone(), (revision, engine.monitor(id.clone())));
        }
    }
    cache
        .terminal_files
        .retain(|id, _| terminal_ids.contains(id));
    cache.files_frames.retain(|id, _| files_ids.contains(id));
    cache.monitors.retain(|id, _| all_ids.contains(id));
}

struct Request {
    method: String,
    path: String,
    headers: HashMap<String, String>,
    body: Vec<u8>,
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
    if path.starts_with("/api/") && !authorized(&request, query, ctx) {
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
        ("GET", _) | ("HEAD", _) => serve_static(ctx, &mut stream, &path),
        _ => write_response(&mut stream, 404, "text/plain", b"not found"),
    }
}

fn serve_static(ctx: &ServerContext, stream: &mut TcpStream, path: &str) -> std::io::Result<()> {
    let relative = if path == "/" {
        "index.html"
    } else {
        path.trim_start_matches('/')
    };
    if relative.contains("..") {
        return write_response(stream, 400, "text/plain", b"bad path");
    }
    if let Some(dir) = &ctx.web_dir {
        let file_path = Path::new(dir).join(relative);
        if file_path.is_file() {
            return match std::fs::read(&file_path) {
                Ok(bytes) => write_response(stream, 200, content_type(relative), &bytes),
                Err(e) => write_response(
                    stream,
                    500,
                    "text/plain",
                    format!("read error: {e}").as_bytes(),
                ),
            };
        }
        if path != "/" && relative != "index.html" {
            let index = Path::new(dir).join("index.html");
            if index.is_file()
                && let Ok(bytes) = std::fs::read(index)
            {
                return write_response(stream, 200, "text/html; charset=utf-8", &bytes);
            }
        }
    }
    let embedded = match path {
        "/" | "/index.html" => Some(("text/html; charset=utf-8", INDEX_HTML)),
        "/app.js" => Some(("application/javascript; charset=utf-8", APP_JS)),
        "/style.css" => Some(("text/css; charset=utf-8", STYLE_CSS)),
        _ => None,
    };
    if let Some((content_type, body)) = embedded {
        let html = if path == "/" || path == "/index.html" {
            if let Some(token) = &ctx.token {
                let token_json = serde_json::to_string(token).unwrap_or_else(|_| "\"\"".into());
                body.replace("__RSTERM_TOKEN__", &token_json)
            } else {
                body.replace("__RSTERM_TOKEN__", "\"\"")
            }
        } else {
            body.to_string()
        };
        return write_response(stream, 200, content_type, html.as_bytes());
    }
    write_response(stream, 404, "text/plain", b"not found")
}

fn content_type(path: &str) -> &'static str {
    match Path::new(path)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
    {
        "html" => "text/html; charset=utf-8",
        "js" | "mjs" => "application/javascript; charset=utf-8",
        "css" => "text/css; charset=utf-8",
        "json" | "map" => "application/json",
        "wasm" => "application/wasm",
        "png" => "image/png",
        "svg" => "image/svg+xml",
        "ico" => "image/x-icon",
        "ttf" => "font/ttf",
        "otf" => "font/otf",
        "woff" => "font/woff",
        "woff2" => "font/woff2",
        "txt" => "text/plain; charset=utf-8",
        _ => "application/octet-stream",
    }
}

fn authorized(request: &Request, query: &str, ctx: &ServerContext) -> bool {
    let Some(token) = &ctx.token else {
        return true;
    };
    if request
        .headers
        .get("x-rsterm-token")
        .is_some_and(|value| value == token)
    {
        return true;
    }
    parse_query(query)
        .get("token")
        .is_some_and(|value| value == token)
}

fn read_request(stream: &mut TcpStream) -> std::io::Result<Option<Request>> {
    let mut data = Vec::new();
    let mut buf = [0u8; 4096];
    let header_end = loop {
        let n = stream.read(&mut buf)?;
        if n == 0 {
            return Ok(None);
        }
        data.extend_from_slice(&buf[..n]);
        if let Some(pos) = find_header_end(&data) {
            break pos;
        }
        if data.len() > 64 * 1024 {
            return Ok(None);
        }
    };
    let header_text = String::from_utf8_lossy(&data[..header_end]).to_string();
    let mut lines = header_text.split("\r\n");
    let request_line = lines.next().unwrap_or("");
    let mut parts = request_line.split_whitespace();
    let method = parts.next().unwrap_or("").to_string();
    let path = parts.next().unwrap_or("/").to_string();
    let mut headers = HashMap::new();
    for line in lines {
        if let Some((name, value)) = line.split_once(':') {
            headers.insert(name.trim().to_ascii_lowercase(), value.trim().to_string());
        }
    }
    let content_length = headers
        .get("content-length")
        .and_then(|v| v.parse::<usize>().ok())
        .unwrap_or(0)
        .min(16 * 1024 * 1024);
    let body_start = header_end + 4;
    let mut body = data[body_start..].to_vec();
    while body.len() < content_length {
        let n = stream.read(&mut buf)?;
        if n == 0 {
            break;
        }
        body.extend_from_slice(&buf[..n]);
    }
    body.truncate(content_length);
    Ok(Some(Request {
        method,
        path,
        headers,
        body,
    }))
}

fn find_header_end(data: &[u8]) -> Option<usize> {
    data.windows(4).position(|w| w == b"\r\n\r\n")
}

fn parse_query(query: &str) -> HashMap<String, String> {
    query
        .split('&')
        .filter_map(|pair| {
            let (key, value) = pair.split_once('=')?;
            Some((key.to_string(), url_decode(value)))
        })
        .collect()
}

fn url_decode(value: &str) -> String {
    let bytes = value.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'%' if i + 2 < bytes.len() => {
                if let Ok(byte) = u8::from_str_radix(&value[i + 1..i + 3], 16) {
                    out.push(byte);
                    i += 3;
                } else {
                    out.push(bytes[i]);
                    i += 1;
                }
            }
            b'+' => {
                out.push(b' ');
                i += 1;
            }
            other => {
                out.push(other);
                i += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn write_response(
    stream: &mut TcpStream,
    status: u16,
    content_type: &str,
    body: &[u8],
) -> std::io::Result<()> {
    let reason = match status {
        200 => "OK",
        204 => "No Content",
        400 => "Bad Request",
        403 => "Forbidden",
        404 => "Not Found",
        500 => "Internal Server Error",
        _ => "OK",
    };
    let header = format!(
        "HTTP/1.1 {status} {reason}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        body.len()
    );
    stream.write_all(header.as_bytes())?;
    if !body.is_empty() {
        stream.write_all(body)?;
    }
    stream.flush()
}

fn p_str(params: &Value, name: &str) -> Result<String, String> {
    params
        .get(name)
        .and_then(Value::as_str)
        .map(ToString::to_string)
        .ok_or_else(|| format!("missing string parameter: {name}"))
}

fn p_opt_str(params: &Value, name: &str) -> Option<String> {
    params
        .get(name)
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string)
}

fn p_bool(params: &Value, name: &str, default: bool) -> bool {
    params.get(name).and_then(Value::as_bool).unwrap_or(default)
}

fn p_u32(params: &Value, name: &str) -> Result<u32, String> {
    p_u64(params, name).map(|v| v as u32)
}

fn p_u64(params: &Value, name: &str) -> Result<u64, String> {
    match params.get(name) {
        Some(Value::Number(n)) => n
            .as_u64()
            .or_else(|| n.as_f64().map(|v| v.max(0.0) as u64))
            .ok_or_else(|| format!("invalid number parameter: {name}")),
        Some(Value::String(s)) => s
            .parse::<u64>()
            .map_err(|_| format!("invalid number parameter: {name}")),
        Some(Value::Null) | None => Ok(0),
        _ => Err(format!("invalid number parameter: {name}")),
    }
}

fn p_i32(params: &Value, name: &str) -> i32 {
    params
        .get(name)
        .and_then(Value::as_i64)
        .unwrap_or(0)
        .clamp(i32::MIN as i64, i32::MAX as i64) as i32
}

fn p_vec_str(params: &Value, name: &str) -> Vec<String> {
    params
        .get(name)
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(ToString::to_string))
                .collect()
        })
        .unwrap_or_default()
}

fn p_bytes(params: &Value, name: &str) -> Vec<u8> {
    params
        .get(name)
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_u64().map(|n| n.min(255) as u8))
                .collect()
        })
        .unwrap_or_default()
}

fn p_json<T: DeserializeOwned>(params: &Value, name: &str) -> Result<T, String> {
    let value = params
        .get(name)
        .cloned()
        .ok_or_else(|| format!("missing parameter: {name}"))?;
    serde_json::from_value(value).map_err(|e| format!("invalid parameter {name}: {e}"))
}

fn to_value<T: Serialize>(value: T) -> Result<Value, String> {
    serde_json::to_value(value).map_err(|e| format!("serialize error: {e}"))
}

fn dispatch_rpc(ctx: &ServerContext, method: &str, params: &Value) -> Result<Value, String> {
    let engine = &ctx.engine;
    let result: Result<Value, String> = match method {
        "bootstrap" => to_value(engine.bootstrap()),
        "savePrefs" => to_value(engine.save_prefs(p_json(params, "prefs")?)),
        "saveConnection" => to_value(engine.save_connection(p_json(params, "data")?)),
        "deleteConnection" => to_value(engine.delete_connection(p_str(params, "id")?)),
        "toggleConnectionFavorite" => {
            to_value(engine.toggle_connection_favorite(p_str(params, "id")?))
        }
        "saveProfile" => to_value(engine.save_profile(p_json(params, "data")?)),
        "deleteProfile" => to_value(engine.delete_profile(p_str(params, "id")?)),
        "setDefaultProfile" => to_value(engine.set_default_profile(p_str(params, "id")?)),
        "saveUser" => to_value(engine.save_user(p_json(params, "data")?)),
        "deleteUser" => to_value(engine.delete_user(p_str(params, "id")?)),
        "enableDatabaseEncryption" => {
            to_value(engine.enable_database_encryption(p_str(params, "password")?))
        }
        "changeDatabasePassword" => to_value(engine.change_database_password(
            p_str(params, "currentPassword")?,
            p_str(params, "newPassword")?,
        )),
        "disableDatabaseEncryption" => {
            to_value(engine.disable_database_encryption(p_str(params, "password")?))
        }
        "generateSshKey" => to_value(engine.generate_ssh_key(
            p_str(params, "name")?,
            p_str(params, "algorithm")?,
            p_opt_str(params, "passphrase"),
            p_bool(params, "savePassphrase", false),
        )),
        "importSshKey" => to_value(engine.import_ssh_key(
            p_str(params, "name")?,
            p_str(params, "path")?,
            p_opt_str(params, "passphrase"),
            p_bool(params, "savePassphrase", false),
        )),
        "unlockSshKey" => to_value(engine.unlock_ssh_key(
            p_str(params, "id")?,
            p_str(params, "passphrase")?,
            p_bool(params, "save", false),
        )),
        "clearSshKeyPassphrase" => to_value(engine.clear_ssh_key_passphrase(p_str(params, "id")?)),
        "listSystemSshKeys" => to_value(engine.list_system_ssh_keys()),
        "renameSshKey" => {
            to_value(engine.rename_ssh_key(p_str(params, "id")?, p_str(params, "name")?))
        }
        "deleteSshKey" => to_value(engine.delete_ssh_key(p_str(params, "id")?)),
        "exportSshKey" => to_value(engine.export_ssh_key(
            p_str(params, "id")?,
            p_str(params, "path")?,
            p_bool(params, "overwrite", false),
        )),
        "exportSshKeyToSystem" => to_value(engine.export_ssh_key_to_system(
            p_str(params, "id")?,
            p_str(params, "filename")?,
            p_bool(params, "overwrite", false),
        )),
        "saveCommand" => to_value(engine.save_command(p_json::<CommandData>(params, "data")?)),
        "deleteCommand" => to_value(engine.delete_command(p_str(params, "id")?)),
        "connect" => to_value(engine.connect(p_str(params, "connectionId")?)),
        "connectTemporary" => {
            to_value(engine.connect_temporary(p_json::<ConnectionData>(params, "data")?))
        }
        "openLocalTerminal" => to_value(
            engine.open_local_terminal(p_opt_str(params, "shell"), p_opt_str(params, "workingDir")),
        ),
        "sessions" => to_value(engine.sessions()),
        "focusSession" => {
            engine.focus_session(p_str(params, "id")?);
            Ok(json!(null))
        }
        "focusedSessionId" => to_value(engine.focused_session_id()),
        "closeSession" => to_value(engine.close_session(p_str(params, "id")?)),
        "duplicateSession" => to_value(engine.duplicate_session(p_str(params, "id")?)),
        "tick" => to_value(engine.tick()),
        "terminalFrame" => to_value(engine.terminal_frame(p_str(params, "id")?)),
        "terminalFilesRevision" => to_value(engine.terminal_files_revision(p_str(params, "id")?)),
        "sendBytes" => {
            engine.send_bytes(p_str(params, "id")?, p_bytes(params, "bytes"));
            Ok(json!(null))
        }
        "sendText" => {
            engine.send_text(p_str(params, "id")?, p_str(params, "text")?);
            Ok(json!(null))
        }
        "paste" => {
            engine.paste(p_str(params, "id")?, p_str(params, "text")?);
            Ok(json!(null))
        }
        "resize" => {
            engine.resize(
                p_str(params, "id")?,
                p_u32(params, "rows")?,
                p_u32(params, "cols")?,
            );
            Ok(json!(null))
        }
        "scroll" => to_value(engine.scroll(p_str(params, "id")?, p_u32(params, "offset")?)),
        "switchPort" => {
            engine.switch_port(p_str(params, "id")?, p_u32(params, "port")?);
            Ok(json!(null))
        }
        "selectionText" => to_value(engine.selection_text(
            p_str(params, "id")?,
            p_u32(params, "startLine")?,
            p_u32(params, "startCol")?,
            p_u32(params, "endLine")?,
            p_u32(params, "endCol")?,
        )),
        "sendMouse" => {
            engine.send_mouse(
                p_str(params, "id")?,
                p_u32(params, "button")?,
                p_u32(params, "col")?,
                p_u32(params, "row")?,
                p_bool(params, "release", false),
                p_bool(params, "motion", false),
            );
            Ok(json!(null))
        }
        "sendWheel" => {
            engine.send_wheel(p_str(params, "id")?, p_i32(params, "delta"));
            Ok(json!(null))
        }
        "editorSnapshot" => to_value(engine.editor_snapshot()),
        "beginTerminalFileOpen" => to_value(engine.begin_terminal_file_open(
            p_str(params, "id")?,
            p_str(params, "name")?,
            p_str(params, "openMode")?,
        )),
        "beginFilesOpen" => to_value(engine.begin_files_open(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
            p_str(params, "openMode")?,
        )),
        "takeFileOpenResult" => to_value(engine.take_file_open_result(
            p_str(params, "jobId")?,
            p_bool(params, "includeContent", true),
        )),
        "cancelFileOpen" => to_value(engine.cancel_file_open(p_str(params, "jobId")?)),
        "muteTextEditMonitor" => to_value(
            engine.mute_text_edit_monitor(p_str(params, "sessionId")?, p_str(params, "editId")?),
        ),
        "terminalFiles" => to_value(engine.terminal_files(p_str(params, "id")?)),
        "terminalFilesOpen" => to_value(engine.terminal_files_open(
            p_str(params, "id")?,
            p_str(params, "name")?,
            p_bool(params, "withChooser", false),
        )),
        "terminalFilesEnter" => {
            to_value(engine.terminal_files_enter(p_str(params, "id")?, p_str(params, "name")?))
        }
        "terminalFilesUp" => to_value(engine.terminal_files_up(p_str(params, "id")?)),
        "terminalFilesInfo" => {
            to_value(engine.terminal_files_info(p_str(params, "id")?, p_str(params, "name")?))
        }
        "terminalFilesSetPermissions" => to_value(engine.terminal_files_set_permissions(
            p_str(params, "id")?,
            p_str(params, "name")?,
            p_u32(params, "mode")?,
        )),
        "terminalFilesDirSize" => {
            to_value(engine.terminal_files_dir_size(p_str(params, "id")?, p_str(params, "name")?))
        }
        "terminalFilesPrepareDrag" => to_value(
            engine.terminal_files_prepare_drag(p_str(params, "id")?, p_vec_str(params, "names")),
        ),
        "terminalFilesImportExternal" => to_value(engine.terminal_files_import_external(
            p_str(params, "id")?,
            p_str(params, "destDir")?,
            p_vec_str(params, "paths"),
            p_bool(params, "cut", false),
            p_str(params, "conflict")?,
        )),
        "terminalFilesMoveCopy" => to_value(engine.terminal_files_move_copy(
            p_str(params, "id")?,
            p_vec_str(params, "names"),
            p_str(params, "destDir")?,
            p_bool(params, "cut", false),
            p_str(params, "conflict")?,
        )),
        "terminalFilesSetOwner" => to_value(engine.terminal_files_set_owner(
            p_str(params, "id")?,
            p_str(params, "name")?,
            p_str(params, "owner")?,
            p_str(params, "group")?,
        )),
        "openFileManager" => to_value(engine.open_file_manager(
            p_opt_str(params, "connectionId"),
            p_opt_str(params, "initialPath"),
        )),
        "filesFrame" => to_value(engine.files_frame(p_str(params, "id")?)),
        "filesRevision" => to_value(engine.files_revision(p_str(params, "id")?)),
        "filesNavigate" => to_value(engine.files_navigate(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "path")?,
        )),
        "filesRefresh" => to_value(engine.files_refresh(p_str(params, "id")?)),
        "filesAutocomplete" => to_value(engine.files_autocomplete(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "input")?,
        )),
        "filesSearch" => to_value(engine.files_search(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "query")?,
            p_bool(params, "regex", false),
            p_bool(params, "caseSensitive", false),
            p_bool(params, "showHidden", false),
            p_bool(params, "recursive", true),
        )),
        "filesSearchCancel" => to_value(engine.files_search_cancel(p_str(params, "id")?)),
        "filesListChildren" => to_value(engine.files_list_children(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "path")?,
        )),
        "filesCheckConflicts" => to_value(engine.files_check_conflicts(
            p_str(params, "id")?,
            p_str(params, "targetPane")?,
            p_str(params, "destDir")?,
            p_vec_str(params, "names"),
        )),
        "filesCheckClipboardConflicts" => to_value(engine.files_check_clipboard_conflicts(
            p_str(params, "id")?,
            p_str(params, "targetPane")?,
            p_str(params, "destDir")?,
        )),
        "filesImportExternal" => to_value(engine.files_import_external(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "destDir")?,
            p_vec_str(params, "paths"),
            p_bool(params, "cut", false),
            p_str(params, "conflict")?,
        )),
        "filesPrepareDrag" => to_value(engine.files_prepare_drag(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_vec_str(params, "names"),
        )),
        "filesCleanupTempDir" => to_value(engine.files_cleanup_temp_dir(p_str(params, "dir")?)),
        "filesSetOptions" => to_value(engine.files_set_options(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "sortKey")?,
            p_bool(params, "sortAsc", true),
            p_bool(params, "showHidden", false),
            p_str(params, "filter")?,
        )),
        "filesCreateDir" => to_value(engine.files_create_dir(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
        )),
        "filesRename" => to_value(engine.files_rename(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "oldName")?,
            p_str(params, "newName")?,
        )),
        "filesDelete" => to_value(engine.files_delete(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_vec_str(params, "names"),
        )),
        "filesSetClipboard" => to_value(engine.files_set_clipboard(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_vec_str(params, "names"),
            p_bool(params, "cut", false),
        )),
        "filesPaste" => to_value(engine.files_paste(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "conflict")?,
        )),
        "filesPasteInto" => to_value(engine.files_paste_into(
            p_str(params, "id")?,
            p_str(params, "sourcePane")?,
            p_vec_str(params, "names"),
            p_str(params, "targetPane")?,
            p_str(params, "destDir")?,
            p_bool(params, "cut", false),
            p_str(params, "conflict")?,
        )),
        "filesInfo" => to_value(engine.files_info(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
        )),
        "filesDirSize" => to_value(engine.files_dir_size(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
        )),
        "filesSetPermissions" => to_value(engine.files_set_permissions(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
            p_u32(params, "mode")?,
        )),
        "filesSetOwner" => to_value(engine.files_set_owner(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
            p_str(params, "owner")?,
            p_str(params, "group")?,
        )),
        "filesOpen" => to_value(engine.files_open(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
            p_bool(params, "withChooser", false),
        )),
        "filesSaveText" => to_value(engine.files_save_text(
            p_str(params, "id")?,
            p_str(params, "pane")?,
            p_str(params, "name")?,
            p_str(params, "content")?,
            p_u64(params, "expectedSize")?,
            p_str(params, "expectedModified")?,
            p_bool(params, "force", false),
        )),
        "filesPollExternal" => to_value(engine.files_poll_external(p_str(params, "id")?)),
        "filesCommitExternal" => to_value(engine.files_commit_external(
            p_str(params, "id")?,
            p_str(params, "openId")?,
            p_bool(params, "force", false),
        )),
        "filesTextPage" => to_value(engine.files_text_page(
            p_str(params, "id")?,
            p_str(params, "editId")?,
            p_u32(params, "pageIndex")?,
        )),
        "filesTextUpdatePage" => to_value(engine.files_text_update_page(
            p_str(params, "id")?,
            p_str(params, "editId")?,
            p_u32(params, "pageIndex")?,
            p_str(params, "content")?,
        )),
        "filesTextSave" => to_value(engine.files_text_save(
            p_str(params, "id")?,
            p_str(params, "editId")?,
            p_u64(params, "expectedSize")?,
            p_str(params, "expectedModified")?,
            p_bool(params, "force", false),
        )),
        "filesTextClose" => {
            to_value(engine.files_text_close(p_str(params, "id")?, p_str(params, "editId")?))
        }
        "filesTextSearch" => to_value(engine.files_text_search(
            p_str(params, "id")?,
            p_str(params, "editId")?,
            p_str(params, "query")?,
            p_bool(params, "caseSensitive", false),
            p_bool(params, "wholeWord", false),
            p_bool(params, "useRegex", false),
            p_bool(params, "allPages", false),
            p_u32(params, "pageIndex")?,
            p_u32(params, "offset")?,
            p_u32(params, "limit")?,
        )),
        "filesTextReload" => {
            to_value(engine.files_text_reload(p_str(params, "id")?, p_str(params, "editId")?))
        }
        "filesTransferCancel" => to_value(engine.files_transfer_cancel(p_str(params, "id")?)),
        "filesTransferClear" => to_value(engine.files_transfer_clear(p_str(params, "id")?)),
        "filesTransferRetry" => to_value(engine.files_transfer_retry(p_str(params, "id")?)),
        "monitor" => to_value(engine.monitor(p_str(params, "id")?)),
        "monitorRevision" => to_value(engine.monitor_revision(p_str(params, "id")?)),
        "serialPorts" => to_value(engine.serial_ports()),
        "scanBle" => to_value(engine.scan_ble()),
        "webPoll" => web_poll(ctx, params),
        _ => return Err(format!("unknown method: {method}")),
    };
    let result = result?;
    if matches!(
        method,
        "openLocalTerminal"
            | "connect"
            | "connectTemporary"
            | "closeSession"
            | "duplicateSession"
            | "openFileManager"
            | "filesNavigate"
            | "filesRefresh"
            | "savePrefs"
    ) {
        refresh_cache(&ctx.engine, &ctx.cache);
    }
    Ok(result)
}

fn web_poll(ctx: &ServerContext, params: &Value) -> Result<Value, String> {
    let client_id = p_opt_str(params, "clientId").unwrap_or_else(|| "default".into());
    let mut cache = ctx.cache.lock().unwrap();
    let mut cursor = cache.clients.remove(&client_id).unwrap_or_default();
    let current_ids: HashSet<String> = cache.sessions.iter().map(|s| s.id.clone()).collect();
    let session_changed = !cursor.initialized || cursor.session_version != cache.session_version;
    let mut closed_ids: Vec<String> = cursor
        .known_sessions
        .difference(&current_ids)
        .cloned()
        .collect();
    closed_ids.sort();
    let mut changed_ids = Vec::new();
    let mut frame_values = Map::new();
    for session in cache.sessions.iter().filter(|s| s.kind == "terminal") {
        let Some(frame) = cache.frames.get(&session.id).cloned() else {
            continue;
        };
        let previous = cursor.frame_revs.get(&session.id).copied();
        if previous != Some(frame.revision) {
            cursor.frame_revs.insert(session.id.clone(), frame.revision);
            changed_ids.push(session.id.clone());
            frame_values.insert(session.id.clone(), to_value(frame)?);
        }
    }
    let terminal_ids: HashSet<String> = cache
        .sessions
        .iter()
        .filter(|s| s.kind == "terminal")
        .map(|s| s.id.clone())
        .collect();
    cursor.frame_revs.retain(|id, _| terminal_ids.contains(id));
    let mut terminal_files_values = Map::new();
    for (id, (revision, data)) in &cache.terminal_files {
        if cursor.terminal_file_revs.get(id) != Some(revision) {
            cursor.terminal_file_revs.insert(id.clone(), *revision);
            terminal_files_values.insert(
                id.clone(),
                json!({"revision": revision, "data": to_value(data)?}),
            );
        }
    }
    cursor
        .terminal_file_revs
        .retain(|id, _| terminal_ids.contains(id));
    let mut files_frame_values = Map::new();
    for (id, (revision, frame)) in &cache.files_frames {
        if cursor.files_revs.get(id) != Some(revision) {
            cursor.files_revs.insert(id.clone(), *revision);
            files_frame_values.insert(
                id.clone(),
                json!({"revision": revision, "frame": to_value(frame)?}),
            );
        }
    }
    let files_ids: HashSet<String> = cache
        .sessions
        .iter()
        .filter(|s| s.kind == "files")
        .map(|s| s.id.clone())
        .collect();
    cursor.files_revs.retain(|id, _| files_ids.contains(id));
    let mut monitor_values = Map::new();
    for (id, (revision, data)) in &cache.monitors {
        if cursor.monitor_revs.get(id) != Some(revision) {
            cursor.monitor_revs.insert(id.clone(), *revision);
            monitor_values.insert(
                id.clone(),
                json!({"revision": revision, "data": to_value(data)?}),
            );
        }
    }
    cursor.monitor_revs.retain(|id, _| current_ids.contains(id));
    if !cursor.initialized {
        cursor.event_seq = cache.next_event_seq;
    }
    let events: Vec<TextEditEventData> = cache
        .text_events
        .iter()
        .filter(|(seq, _)| *seq > cursor.event_seq)
        .map(|(_, event)| event.clone())
        .collect();
    if let Some((last, _)) = cache.text_events.last() {
        cursor.event_seq = *last;
    }
    let sessions_changed = session_changed;
    let delta = RuntimeDelta {
        sessions: if sessions_changed {
            cache.sessions.clone()
        } else {
            Vec::new()
        },
        sessions_changed,
        closed_ids,
        changed_ids,
        has_transfers: cache.has_transfers,
        command_completions: Vec::new(),
        file_open_jobs: cache.jobs.clone(),
        text_edit_events: events,
    };
    let mut result = to_value(delta)?;
    if let Some(obj) = result.as_object_mut() {
        obj.insert("frames".into(), Value::Object(frame_values));
        obj.insert("terminalFiles".into(), Value::Object(terminal_files_values));
        obj.insert("filesFrames".into(), Value::Object(files_frame_values));
        obj.insert("monitors".into(), Value::Object(monitor_values));
    }
    cursor.initialized = true;
    cursor.session_version = cache.session_version;
    cursor.known_sessions = current_ids;
    cursor.last_seen = Some(Instant::now());
    cache.clients.insert(client_id, cursor);
    Ok(result)
}
