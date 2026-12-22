use std::collections::HashMap;
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

use rust_lib_rsterm::api::engine::{Engine, create_engine};
use rust_lib_rsterm::api::types::{SessionInfo, TerminalFrame};
use serde_json::{Value, json};

const INDEX_HTML: &str = include_str!("../web/index.html");
const APP_JS: &str = include_str!("../web/app.js");
const STYLE_CSS: &str = include_str!("../web/style.css");

struct WebCache {
    sessions: Vec<SessionInfo>,
    frames: HashMap<String, TerminalFrame>,
    focused: Option<String>,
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
                     Serves the shared rsTerminal web client and session backend."
                );
                return;
            }
            other => {
                eprintln!("Unknown argument: {other}");
                std::process::exit(2);
            }
        }
    }

    let engine = Arc::new(create_engine());
    let cache = Arc::new(Mutex::new(WebCache {
        sessions: engine.sessions(),
        frames: HashMap::new(),
        focused: engine.focused_session_id(),
    }));
    refresh_cache(&engine, &cache);

    let tick_engine = Arc::clone(&engine);
    let tick_cache = Arc::clone(&cache);
    thread::spawn(move || {
        loop {
            let delta = tick_engine.tick();
            let mut cache = tick_cache.lock().unwrap();
            if delta.sessions_changed {
                cache.sessions = tick_engine.sessions();
            }
            cache.focused = tick_engine.focused_session_id();
            for id in &delta.changed_ids {
                if let Some(frame) = tick_engine.terminal_frame(id.clone()) {
                    cache.frames.insert(id.clone(), frame);
                }
            }
            let session_ids: Vec<String> = cache
                .sessions
                .iter()
                .filter(|s| s.kind == "terminal")
                .map(|s| s.id.clone())
                .collect();
            for id in &session_ids {
                if !cache.frames.contains_key(id)
                    && let Some(frame) = tick_engine.terminal_frame(id.clone())
                {
                    cache.frames.insert(id.clone(), frame);
                }
            }
            cache.frames.retain(|id, _| session_ids.contains(id));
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

fn refresh_cache(engine: &Engine, cache: &Mutex<WebCache>) {
    let sessions = engine.sessions();
    let mut cache = cache.lock().unwrap();
    cache.sessions = sessions.clone();
    cache.focused = engine.focused_session_id();
    for session in sessions.iter().filter(|s| s.kind == "terminal") {
        if let Some(frame) = engine.terminal_frame(session.id.clone()) {
            cache.frames.insert(session.id.clone(), frame);
        }
    }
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
    let path = request.path.split('?').next().unwrap_or("/");
    let query = request.path.split_once('?').map(|(_, q)| q).unwrap_or("");
    if path.starts_with("/api/") && !authorized(&request, query, ctx) {
        return write_response(
            &mut stream,
            403,
            "application/json",
            br#"{"ok":false,"error":"unauthorized"}"#,
        );
    }
    match (request.method.as_str(), path) {
        ("GET", "/") | ("GET", "/index.html") => {
            let html = load_asset(ctx, "index.html", INDEX_HTML);
            let html = if let Some(token) = &ctx.token {
                let token_json = serde_json::to_string(token).unwrap_or_else(|_| "\"\"".into());
                html.replace("__RSTERM_TOKEN__", &token_json)
            } else {
                html.replace("__RSTERM_TOKEN__", "\"\"")
            };
            write_response(
                &mut stream,
                200,
                "text/html; charset=utf-8",
                html.as_bytes(),
            )
        }
        ("GET", "/app.js") => {
            let js = load_asset(ctx, "app.js", APP_JS);
            write_response(
                &mut stream,
                200,
                "application/javascript; charset=utf-8",
                js.as_bytes(),
            )
        }
        ("GET", "/style.css") => {
            let css = load_asset(ctx, "style.css", STYLE_CSS);
            write_response(&mut stream, 200, "text/css; charset=utf-8", css.as_bytes())
        }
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
        _ => write_response(&mut stream, 404, "text/plain", b"not found"),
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

fn load_asset(ctx: &ServerContext, name: &str, embedded: &'static str) -> String {
    if let Some(dir) = &ctx.web_dir {
        let path = Path::new(dir).join(name);
        if let Ok(content) = std::fs::read_to_string(path) {
            return content;
        }
    }
    embedded.to_string()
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
        .min(2 * 1024 * 1024);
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

fn param_str(params: &Value, name: &str) -> Option<String> {
    params
        .get(name)
        .and_then(Value::as_str)
        .map(ToString::to_string)
        .filter(|s| !s.is_empty())
}

fn dispatch_rpc(ctx: &ServerContext, method: &str, params: &Value) -> Result<Value, String> {
    let engine = &ctx.engine;
    let result = match method {
        "bootstrap" => serde_json::to_value(engine.bootstrap()),
        "sessions" => serde_json::to_value(engine.sessions()),
        "focusedSession" => serde_json::to_value(engine.focused_session_id()),
        "openLocalTerminal" => serde_json::to_value(
            engine.open_local_terminal(param_str(params, "shell"), param_str(params, "workingDir")),
        ),
        "connect" => serde_json::to_value(
            engine.connect(param_str(params, "connectionId").ok_or("connectionId required")?),
        ),
        "focusSession" => {
            engine.focus_session(param_str(params, "id").ok_or("id required")?);
            Ok(json!(null))
        }
        "closeSession" => serde_json::to_value(
            engine.close_session(param_str(params, "id").ok_or("id required")?),
        ),
        "duplicateSession" => serde_json::to_value(
            engine.duplicate_session(param_str(params, "id").ok_or("id required")?),
        ),
        "sendText" => {
            engine.send_text(
                param_str(params, "id").ok_or("id required")?,
                params
                    .get("text")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string(),
            );
            Ok(json!(null))
        }
        "paste" => {
            engine.paste(
                param_str(params, "id").ok_or("id required")?,
                params
                    .get("text")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string(),
            );
            Ok(json!(null))
        }
        "sendBytes" => {
            let bytes: Vec<u8> = params
                .get("bytes")
                .and_then(Value::as_array)
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_u64().map(|n| n.min(255) as u8))
                        .collect()
                })
                .unwrap_or_default();
            engine.send_bytes(param_str(params, "id").ok_or("id required")?, bytes);
            Ok(json!(null))
        }
        "resize" => {
            let rows = params.get("rows").and_then(Value::as_u64).unwrap_or(24) as u32;
            let cols = params.get("cols").and_then(Value::as_u64).unwrap_or(80) as u32;
            engine.resize(param_str(params, "id").ok_or("id required")?, rows, cols);
            Ok(json!(null))
        }
        "scroll" => {
            let offset = params.get("offset").and_then(Value::as_u64).unwrap_or(0) as u32;
            let actual = engine.scroll(param_str(params, "id").ok_or("id required")?, offset);
            Ok(json!(actual))
        }
        "selectionText" => {
            let start_line = params.get("startLine").and_then(Value::as_u64).unwrap_or(0) as u32;
            let start_col = params.get("startCol").and_then(Value::as_u64).unwrap_or(0) as u32;
            let end_line = params.get("endLine").and_then(Value::as_u64).unwrap_or(0) as u32;
            let end_col = params.get("endCol").and_then(Value::as_u64).unwrap_or(0) as u32;
            Ok(json!(engine.selection_text(
                param_str(params, "id").ok_or("id required")?,
                start_line,
                start_col,
                end_line,
                end_col,
            )))
        }
        "openFileManager" => serde_json::to_value(engine.open_file_manager(
            param_str(params, "connectionId"),
            param_str(params, "initialPath"),
        )),
        "filesFrame" => {
            serde_json::to_value(engine.files_frame(param_str(params, "id").ok_or("id required")?))
        }
        "filesNavigate" => serde_json::to_value(engine.files_navigate(
            param_str(params, "id").ok_or("id required")?,
            param_str(params, "pane").ok_or("pane required")?,
            param_str(params, "path").ok_or("path required")?,
        )),
        "filesRefresh" => serde_json::to_value(
            engine.files_refresh(param_str(params, "id").ok_or("id required")?),
        ),
        _ => return Err(format!("unknown method: {method}")),
    };
    let result = result.map_err(|e| format!("serialize error: {e}"));
    if result.is_ok()
        && matches!(
            method,
            "openLocalTerminal"
                | "connect"
                | "closeSession"
                | "duplicateSession"
                | "openFileManager"
                | "filesNavigate"
                | "filesRefresh"
        )
    {
        refresh_cache(&ctx.engine, &ctx.cache);
    }
    result
}
