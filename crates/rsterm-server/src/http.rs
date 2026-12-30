//! Minimal HTTP/1.1 helpers shared by the Rust web server.
//!
//! Requests are small JSON RPC envelopes or static asset reads, so a tiny
//! single-request-per-connection parser is enough and keeps the server free of
//! extra runtime dependencies.

use std::collections::{HashMap, HashSet};
use std::fs::File;
use std::io::{Read, Write};
use std::net::{IpAddr, TcpStream};
use std::time::{Duration, Instant};

pub const MAX_HEADER_BYTES: usize = 64 * 1024;
pub const MAX_RPC_BODY_BYTES: usize = 4 * 1024 * 1024;
pub const MAX_OTHER_BODY_BYTES: usize = 64 * 1024;
pub const AUTH_COOKIE_NAME: &str = "rsterm_token";

pub struct Request {
    pub method: String,
    pub path: String,
    pub http11: bool,
    pub headers: HashMap<String, String>,
    pub body: Vec<u8>,
}

#[derive(Debug)]
pub enum RequestError {
    Io(std::io::Error),
    BadRequest(&'static str),
    PayloadTooLarge,
}

impl From<std::io::Error> for RequestError {
    fn from(error: std::io::Error) -> Self {
        Self::Io(error)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct ResponseOptions {
    pub include_body: bool,
    pub keep_alive: bool,
}

fn constant_time_eq(left: &[u8], right: &[u8]) -> bool {
    let max = left.len().max(right.len());
    let mut diff = left.len() ^ right.len();
    for index in 0..max {
        let a = left.get(index).copied().unwrap_or(0);
        let b = right.get(index).copied().unwrap_or(0);
        diff |= usize::from(a ^ b);
    }
    diff == 0
}

pub fn token_matches(candidate: &str, expected: &str) -> bool {
    !expected.is_empty() && constant_time_eq(candidate.as_bytes(), expected.as_bytes())
}

pub fn cookie_token(request: &Request) -> Option<String> {
    let cookie = request.headers.get("cookie")?;
    for pair in cookie.split(';') {
        let Some((name, value)) = pair.trim().split_once('=') else {
            continue;
        };
        if name.trim() == AUTH_COOKIE_NAME {
            return Some(value.trim().to_string());
        }
    }
    None
}

pub fn auth_cookie_header_with_secure(token: &str, secure: bool) -> String {
    let secure_suffix = if secure { "; Secure" } else { "" };
    format!("{AUTH_COOKIE_NAME}={token}; HttpOnly; SameSite=Strict; Path=/{secure_suffix}")
}

pub fn login_authorized(request: &Request, query: &str, expected: Option<&str>) -> bool {
    let Some(token) = expected else {
        return true;
    };
    if token.is_empty() {
        return false;
    }
    if request
        .headers
        .get("x-rsterm-token")
        .is_some_and(|value| token_matches(value, token))
    {
        return true;
    }
    if let Ok(value) = serde_json::from_slice::<serde_json::Value>(&request.body)
        && value
            .get("token")
            .and_then(serde_json::Value::as_str)
            .is_some_and(|value| token_matches(value, token))
    {
        return true;
    }
    if parse_query(query)
        .remove("token")
        .as_deref()
        .is_some_and(|value| token_matches(value, token))
    {
        return true;
    }
    cookie_token(request).is_some_and(|value| token_matches(&value, token))
}

/// Authorize a post-login `/api/*` request. Query-string tokens are reserved
/// for the initial login compatibility path only.
pub fn authorized(request: &Request, _query: &str, expected: Option<&str>) -> bool {
    let Some(token) = expected else {
        return true;
    };
    if token.is_empty() {
        return false;
    }
    let header_ok = request
        .headers
        .get("x-rsterm-token")
        .is_some_and(|value| token_matches(value, token));
    let cookie_ok = cookie_token(request).is_some_and(|value| token_matches(&value, token));
    header_ok || cookie_ok
}

fn request_host(value: &str) -> Option<String> {
    let value = value.trim();
    if value.is_empty()
        || value
            .chars()
            .any(|ch| ch.is_whitespace() || ch.is_control() || matches!(ch, '/' | '\\' | '@'))
    {
        return None;
    }
    if let Some(rest) = value.strip_prefix('[') {
        let end = rest.find(']')?;
        let host = &rest[..end];
        let after = &rest[end + 1..];
        if !after.is_empty()
            && !(after.starts_with(':')
                && after[1..].chars().all(|ch| ch.is_ascii_digit())
                && after.len() > 1)
        {
            return None;
        }
        if host.parse::<std::net::Ipv6Addr>().is_err() {
            return None;
        }
        return Some(host.to_ascii_lowercase());
    }
    if let Some((host, port)) = value.rsplit_once(':') {
        if host.contains(':') {
            return None;
        }
        if port.is_empty() || !port.chars().all(|ch| ch.is_ascii_digit()) {
            return None;
        }
        if host.is_empty() {
            return None;
        }
        return Some(host.to_ascii_lowercase());
    }
    Some(value.to_ascii_lowercase())
}

fn origin_authority(origin: &str) -> Option<(String, u16)> {
    let origin = origin.trim();
    let (rest, default_port) = if let Some(rest) = origin.strip_prefix("http://") {
        (rest, 80)
    } else {
        (origin.strip_prefix("https://")?, 443)
    };
    if rest.is_empty() || rest.contains('/') {
        return None;
    }
    let (host, port) = split_authority(rest)?;
    Some((host, port.unwrap_or(default_port)))
}

fn split_authority(value: &str) -> Option<(String, Option<u16>)> {
    let value = value.trim();
    if value.is_empty()
        || value
            .chars()
            .any(|ch| ch.is_whitespace() || ch.is_control() || matches!(ch, '/' | '\\' | '@'))
    {
        return None;
    }
    if let Some(rest) = value.strip_prefix('[') {
        let end = rest.find(']')?;
        let host = &rest[..end];
        if host.parse::<std::net::Ipv6Addr>().is_err() {
            return None;
        }
        let after = &rest[end + 1..];
        let port = if after.is_empty() {
            None
        } else {
            let port = after.strip_prefix(':')?;
            if port.is_empty() || !port.chars().all(|ch| ch.is_ascii_digit()) {
                return None;
            }
            Some(port.parse::<u16>().ok()?)
        };
        return Some((host.to_ascii_lowercase(), port));
    }
    if let Some((host, port)) = value.rsplit_once(':') {
        if host.is_empty()
            || host.contains(':')
            || port.is_empty()
            || !port.chars().all(|ch| ch.is_ascii_digit())
        {
            return None;
        }
        return Some((host.to_ascii_lowercase(), Some(port.parse::<u16>().ok()?)));
    }
    if value.contains(':') {
        return None;
    }
    Some((value.to_ascii_lowercase(), None))
}

/// Allowed Host/Origin names used to block DNS-rebinding requests.
#[derive(Clone, Debug, Default)]
pub struct HostPolicy {
    pub allowed_hosts: HashSet<String>,
    pub allow_ip_literals: bool,
}

impl HostPolicy {
    pub fn new(allowed_hosts: impl IntoIterator<Item = String>, allow_ip_literals: bool) -> Self {
        Self {
            allowed_hosts: allowed_hosts
                .into_iter()
                .filter_map(|host| request_host(&host))
                .collect(),
            allow_ip_literals,
        }
    }

    pub fn allows_host(&self, value: &str) -> bool {
        let Some(host) = request_host(value) else {
            return false;
        };
        if self.allowed_hosts.contains(&host) {
            return true;
        }
        self.allow_ip_literals && host.parse::<IpAddr>().is_ok()
    }

    pub fn allows_request(&self, request: &Request) -> bool {
        let Some(host) = request.headers.get("host") else {
            return false;
        };
        if !self.allows_host(host) {
            return false;
        }
        if let Some(origin) = request.headers.get("origin") {
            let Some((origin_host, origin_port)) = origin_authority(origin) else {
                return false;
            };
            if !self.allows_host(&origin_host) {
                return false;
            }
            let Some((host_name, host_port)) = split_authority(host) else {
                return false;
            };
            if host_name != origin_host {
                return false;
            }
            // A Host header without a port only matches the origin's default
            // port for http/https; an explicit port must match exactly.
            let default_host_port = if origin_port == 443 || origin_port == 80 {
                origin_port
            } else {
                0
            };
            let host_port = host_port.unwrap_or(default_host_port);
            if host_port != origin_port {
                return false;
            }
        }
        true
    }
}

pub fn normalize_host_input(value: &str) -> Option<String> {
    request_host(value)
}

#[cfg(test)]
pub fn read_request(stream: &mut TcpStream) -> Result<Option<Request>, RequestError> {
    let mut pending = Vec::new();
    read_request_buffered(stream, &mut pending)
}

/// Read one HTTP request while preserving pipelined bytes in `pending` for the
/// next keep-alive request on the same connection.
pub fn read_request_buffered(
    stream: &mut TcpStream,
    pending: &mut Vec<u8>,
) -> Result<Option<Request>, RequestError> {
    read_request_buffered_with_idle_timeout(stream, pending, Duration::from_secs(30))
}

fn read_request_buffered_with_idle_timeout(
    stream: &mut TcpStream,
    pending: &mut Vec<u8>,
    idle_timeout: Duration,
) -> Result<Option<Request>, RequestError> {
    let mut last_progress = Instant::now();
    let mut data = std::mem::take(pending);
    let mut buf = [0u8; 4096];
    let header_end = loop {
        if let Some(pos) = find_header_end(&data) {
            break pos;
        }
        if data.len() > MAX_HEADER_BYTES {
            return Err(RequestError::BadRequest("request headers too large"));
        }
        let n = stream.read(&mut buf)?;
        if n == 0 {
            if data.is_empty() {
                return Ok(None);
            }
            return Err(RequestError::BadRequest("incomplete request headers"));
        }
        if last_progress.elapsed() >= idle_timeout {
            return Err(RequestError::BadRequest("request headers timed out"));
        }
        last_progress = Instant::now();
        data.extend_from_slice(&buf[..n]);
    };
    if header_end + 4 > MAX_HEADER_BYTES {
        return Err(RequestError::BadRequest("request headers too large"));
    }
    let header_text = String::from_utf8_lossy(&data[..header_end]).to_string();
    let mut lines = header_text.split("\r\n");
    let request_line = lines.next().unwrap_or("");
    let mut parts = request_line.split_whitespace();
    let method = parts.next().unwrap_or("").to_string();
    let path = parts.next().unwrap_or("/").to_string();
    let version = parts.next().unwrap_or("");
    if method.is_empty() || !path.starts_with('/') {
        return Err(RequestError::BadRequest("invalid request line"));
    }
    let http11 = version.starts_with("HTTP/1.1");
    let mut headers = HashMap::new();
    for line in lines {
        if let Some((name, value)) = line.split_once(':') {
            headers.insert(name.trim().to_ascii_lowercase(), value.trim().to_string());
        }
    }
    if headers
        .get("transfer-encoding")
        .is_some_and(|value| !value.eq_ignore_ascii_case("identity"))
    {
        return Err(RequestError::BadRequest(
            "transfer-encoding is not supported",
        ));
    }
    let raw_path = path.split('?').next().unwrap_or("/");
    let max_body = if raw_path.starts_with("/api/rpc") || raw_path.starts_with("/api/") {
        MAX_RPC_BODY_BYTES
    } else {
        MAX_OTHER_BODY_BYTES
    };
    let content_length = match headers.get("content-length") {
        Some(value) => value
            .parse::<usize>()
            .map_err(|_| RequestError::BadRequest("invalid content-length"))?,
        None => 0,
    };
    if content_length > max_body {
        return Err(RequestError::PayloadTooLarge);
    }
    let body_start = header_end + 4;
    let body_end = body_start + content_length;
    while data.len() < body_end {
        let n = stream.read(&mut buf)?;
        if n == 0 {
            return Err(RequestError::BadRequest("incomplete request body"));
        }
        if last_progress.elapsed() >= idle_timeout {
            return Err(RequestError::BadRequest("request body timed out"));
        }
        last_progress = Instant::now();
        data.extend_from_slice(&buf[..n]);
        if data.len() > body_end && data.len() - body_end > MAX_HEADER_BYTES + MAX_OTHER_BODY_BYTES
        {
            return Err(RequestError::BadRequest("pipelined request data too large"));
        }
    }
    let body = data[body_start..body_end].to_vec();
    *pending = data[body_end..].to_vec();
    Ok(Some(Request {
        method,
        path,
        http11,
        headers,
        body,
    }))
}

fn find_header_end(data: &[u8]) -> Option<usize> {
    data.windows(4).position(|w| w == b"\r\n\r\n")
}

pub fn parse_query(query: &str) -> HashMap<String, String> {
    query
        .split('&')
        .filter_map(|pair| {
            let (key, value) = pair.split_once('=')?;
            Some((key.to_string(), url_decode(value)))
        })
        .collect()
}

pub fn url_decode(value: &str) -> String {
    url_decode_impl(value, true)
}

/// Decode a URL path: percent escapes are decoded, but `+` stays literal.
pub fn url_decode_path(value: &str) -> String {
    url_decode_impl(value, false)
}

fn url_decode_impl(value: &str, plus_as_space: bool) -> String {
    let bytes = value.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'%' if i + 2 < bytes.len() => {
                let high = (bytes[i + 1] as char).to_digit(16);
                let low = (bytes[i + 2] as char).to_digit(16);
                if let (Some(high), Some(low)) = (high, low) {
                    out.push(((high << 4) | low) as u8);
                    i += 3;
                } else {
                    out.push(bytes[i]);
                    i += 1;
                }
            }
            b'+' if plus_as_space => {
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

pub fn write_response(
    stream: &mut TcpStream,
    status: u16,
    content_type: &str,
    body: &[u8],
) -> std::io::Result<()> {
    write_response_with_headers(stream, status, content_type, body, &[])
}

/// Write a response with caller-supplied extra headers. `Cache-Control: no-store`
/// is used by default unless the caller provides its own cache policy.
pub fn write_response_with_headers(
    stream: &mut TcpStream,
    status: u16,
    content_type: &str,
    body: &[u8],
    extra_headers: &[(&str, &str)],
) -> std::io::Result<()> {
    write_response_with_headers_mode(stream, status, content_type, body, extra_headers, true)
}

/// Write a response; `include_body` is false for `HEAD` responses, which keep
/// the matching `Content-Length` but must not send body bytes.
pub fn write_response_with_headers_mode(
    stream: &mut TcpStream,
    status: u16,
    content_type: &str,
    body: &[u8],
    extra_headers: &[(&str, &str)],
    include_body: bool,
) -> std::io::Result<()> {
    write_response_with_headers_opts(
        stream,
        status,
        content_type,
        body,
        extra_headers,
        ResponseOptions {
            include_body,
            keep_alive: false,
        },
    )
}

pub fn write_response_opts(
    stream: &mut TcpStream,
    status: u16,
    content_type: &str,
    body: &[u8],
    options: ResponseOptions,
) -> std::io::Result<()> {
    write_response_with_headers_opts(stream, status, content_type, body, &[], options)
}

pub fn write_response_with_headers_opts(
    stream: &mut TcpStream,
    status: u16,
    content_type: &str,
    body: &[u8],
    extra_headers: &[(&str, &str)],
    options: ResponseOptions,
) -> std::io::Result<()> {
    let header = response_head(
        status,
        content_type,
        body.len() as u64,
        extra_headers,
        options,
    );
    stream.write_all(header.as_bytes())?;
    if options.include_body && !body.is_empty() {
        stream.write_all(body)?;
    }
    stream.flush()
}

/// Write a response whose body is streamed from an already positioned file.
/// `length` is both the advertised `Content-Length` and the exact byte count
/// copied from `file`; memory use stays constant regardless of asset size.
pub fn write_file_response_opts(
    stream: &mut TcpStream,
    status: u16,
    content_type: &str,
    file: &mut File,
    length: u64,
    extra_headers: &[(&str, &str)],
    options: ResponseOptions,
) -> std::io::Result<()> {
    let header = response_head(status, content_type, length, extra_headers, options);
    stream.write_all(header.as_bytes())?;
    if options.include_body && length > 0 {
        let mut remaining = length;
        let mut buf = [0u8; 64 * 1024];
        while remaining > 0 {
            let want = remaining.min(buf.len() as u64) as usize;
            let read = file.read(&mut buf[..want])?;
            if read == 0 {
                return Err(std::io::Error::new(
                    std::io::ErrorKind::UnexpectedEof,
                    "static file ended before advertised range length",
                ));
            }
            stream.write_all(&buf[..read])?;
            remaining -= read as u64;
        }
    }
    stream.flush()
}

fn response_head(
    status: u16,
    content_type: &str,
    content_length: u64,
    extra_headers: &[(&str, &str)],
    options: ResponseOptions,
) -> String {
    let reason = match status {
        200 => "OK",
        204 => "No Content",
        206 => "Partial Content",
        304 => "Not Modified",
        400 => "Bad Request",
        403 => "Forbidden",
        429 => "Too Many Requests",
        404 => "Not Found",
        413 => "Payload Too Large",
        416 => "Range Not Satisfiable",
        500 => "Internal Server Error",
        503 => "Service Unavailable",
        _ => "OK",
    };
    let mut headers = String::new();
    let has_header = |wanted: &str| {
        extra_headers
            .iter()
            .any(|(name, _)| name.eq_ignore_ascii_case(wanted))
    };
    if !has_header("cache-control") {
        headers.push_str("Cache-Control: no-store\r\n");
    }
    if !has_header("x-content-type-options") {
        headers.push_str("X-Content-Type-Options: nosniff\r\n");
    }
    if !has_header("referrer-policy") {
        headers.push_str("Referrer-Policy: no-referrer\r\n");
    }
    if !has_header("x-frame-options") {
        headers.push_str("X-Frame-Options: DENY\r\n");
    }
    if !has_header("permissions-policy") {
        headers.push_str("Permissions-Policy: camera=(), microphone=(), geolocation=()\r\n");
    }
    if content_type.starts_with("text/html") && !has_header("content-security-policy") {
        headers.push_str(
            "Content-Security-Policy: default-src 'self' data: blob:; script-src 'self' 'unsafe-inline' 'unsafe-eval' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self' http: https: ws: wss:\r\n",
        );
    }
    for (name, value) in extra_headers {
        headers.push_str(name);
        headers.push_str(": ");
        headers.push_str(value);
        headers.push_str("\r\n");
    }
    let connection = if options.keep_alive {
        "keep-alive"
    } else {
        "close"
    };
    format!(
        "HTTP/1.1 {status} {reason}\r\nContent-Type: {content_type}\r\nContent-Length: {content_length}\r\n{headers}Connection: {connection}\r\n\r\n"
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::TcpListener;
    use std::thread;

    #[test]
    fn decodes_query_values() {
        let params = parse_query("token=a%20b&id=42&flag");
        assert_eq!(params.get("token").map(String::as_str), Some("a b"));
        assert_eq!(params.get("id").map(String::as_str), Some("42"));
        assert!(!params.contains_key("flag"));
        assert_eq!(url_decode("a+b%2Fc"), "a b/c");
        assert_eq!(url_decode("%ZZ"), "%ZZ");
        assert_eq!(url_decode_path("a+b%2Fc%E4%B8%AD"), "a+b/c中");
        assert_eq!(url_decode("%E4%B8%AD"), "中");
        assert_eq!(url_decode("%"), "%");
        assert_eq!(url_decode("%你"), "%你");
    }

    #[test]
    fn token_auth_accepts_header_or_query() {
        let mut headers = HashMap::new();
        headers.insert("x-rsterm-token".to_string(), "secret".to_string());
        let with_header = Request {
            method: "GET".into(),
            path: "/".into(),
            http11: true,
            headers,
            body: Vec::new(),
        };
        let without_header = Request {
            method: "GET".into(),
            path: "/".into(),
            http11: true,
            headers: HashMap::new(),
            body: Vec::new(),
        };
        assert!(authorized(&with_header, "", Some("secret")));
        assert!(!authorized(&with_header, "", Some("other")));
        assert!(!authorized(&without_header, "token=secret", Some("secret")));
        assert!(login_authorized(
            &without_header,
            "token=secret",
            Some("secret")
        ));
        assert!(!login_authorized(
            &without_header,
            "token=nope",
            Some("secret")
        ));
        assert!(!authorized(&without_header, "token=", Some("")));
        assert!(authorized(&without_header, "", None));
        let mut cookie_headers = HashMap::new();
        cookie_headers.insert(
            "cookie".to_string(),
            format!("invalid; theme=dark; {}={}", AUTH_COOKIE_NAME, "secret"),
        );
        let with_cookie = Request {
            method: "GET".into(),
            path: "/api/state".into(),
            http11: true,
            headers: cookie_headers,
            body: Vec::new(),
        };
        assert!(authorized(&with_cookie, "", Some("secret")));
        assert!(!authorized(&with_cookie, "", Some("other")));
        assert!(auth_cookie_header_with_secure("secret", false).contains("HttpOnly"));
        assert!(auth_cookie_header_with_secure("secret", false).contains("SameSite=Strict"));
        assert!(!auth_cookie_header_with_secure("secret", false).contains("Secure"));
        assert!(auth_cookie_header_with_secure("secret", true).contains("Secure"));
        let login = Request {
            method: "POST".into(),
            path: "/api/login".into(),
            http11: true,
            headers: HashMap::new(),
            body: br#"{"token":"secret"}"#.to_vec(),
        };
        assert!(login_authorized(&login, "", Some("secret")));
        assert!(!login_authorized(&login, "", Some("other")));
        let empty_login = Request {
            method: "POST".into(),
            path: "/api/login".into(),
            http11: true,
            headers: HashMap::new(),
            body: b"{}".to_vec(),
        };
        assert!(login_authorized(&empty_login, "", None));
    }

    #[test]
    fn host_policy_blocks_rebinding_hosts_and_origins() {
        let policy = HostPolicy::new(["localhost".into()], false);
        let request = |host: Option<&str>, origin: Option<&str>| {
            let mut headers = HashMap::new();
            if let Some(host) = host {
                headers.insert("host".into(), host.into());
            }
            if let Some(origin) = origin {
                headers.insert("origin".into(), origin.into());
            }
            Request {
                method: "POST".into(),
                path: "/api/rpc".into(),
                http11: true,
                headers,
                body: Vec::new(),
            }
        };
        assert!(policy.allows_request(&request(Some("localhost:7337"), None)));
        assert!(policy.allows_request(&request(
            Some("LOCALHOST:7337"),
            Some("http://localhost:7337")
        )));
        assert!(!policy.allows_request(&request(Some("evil.example:7337"), None)));
        assert!(!policy.allows_request(&request(
            Some("localhost:7337"),
            Some("https://evil.example")
        )));
        assert!(!policy.allows_request(&request(None, None)));
        assert!(!policy.allows_request(&request(
            Some("localhost:7337"),
            Some("http://localhost:9999")
        )));
        assert!(!policy.allows_request(&request(Some("localhost:7337"), Some("http://localhost"))));
        assert!(policy.allows_request(&request(Some("localhost"), Some("https://localhost"))));
        assert!(policy.allows_request(&request(Some("localhost:443"), Some("https://localhost"))));
        assert!(!policy.allows_request(&request(Some("localhost:7337"), Some("null"))));
        let ip_policy = HostPolicy::new(["localhost".into()], true);
        assert!(ip_policy.allows_host("192.168.1.10:7337"));
        assert!(!ip_policy.allows_host("evil.example:7337"));
    }

    #[test]
    fn rejects_oversized_rpc_body() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            read_request(&mut stream)
        });
        let mut client = TcpStream::connect(addr).unwrap();
        client
            .write_all(
                format!(
                    "POST /api/rpc HTTP/1.1\r\nContent-Length: {}\r\n\r\n",
                    MAX_RPC_BODY_BYTES + 1
                )
                .as_bytes(),
            )
            .unwrap();
        let result = server.join().unwrap();
        assert!(matches!(result, Err(RequestError::PayloadTooLarge)));
    }

    #[test]
    fn reads_request_and_writes_response() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let request = read_request(&mut stream).unwrap().unwrap();
            write_response(&mut stream, 200, "text/plain", b"ok").unwrap();
            request
        });
        let mut client = TcpStream::connect(addr).unwrap();
        client
            .write_all(
                b"POST /api/rpc?token=x HTTP/1.1\r\nContent-Length: 5\r\nX-Rsterm-Token: abc\r\n\r\nhello",
            )
            .unwrap();
        let mut response = String::new();
        client.read_to_string(&mut response).unwrap();
        let request = server.join().unwrap();
        assert_eq!(request.method, "POST");
        assert_eq!(request.path, "/api/rpc?token=x");
        assert_eq!(request.headers.get("x-rsterm-token").unwrap(), "abc");
        assert_eq!(request.body, b"hello");
        assert!(response.starts_with("HTTP/1.1 200 OK"));
        assert!(response.ends_with("\r\n\r\nok"));
    }
    #[test]
    fn head_response_keeps_content_length_without_body() {
        use std::io::Read;
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            write_response_with_headers_mode(
                &mut stream,
                200,
                "text/plain",
                b"hello world",
                &[("ETag", "\"abc\"")],
                false,
            )
            .unwrap();
        });
        let mut client = std::net::TcpStream::connect(addr).unwrap();
        let mut raw = Vec::new();
        client.read_to_end(&mut raw).unwrap();
        server.join().unwrap();
        let text = String::from_utf8_lossy(&raw);
        assert!(text.starts_with("HTTP/1.1 200 OK\r\n"));
        assert!(text.contains("Content-Length: 11\r\n"));
        assert!(text.contains("ETag: \"abc\"\r\n"));
        assert!(text.ends_with("\r\n\r\n"));
        assert!(!text.contains("hello world"));

        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            write_response(&mut stream, 404, "text/plain", b"not found").unwrap();
        });
        let mut client = std::net::TcpStream::connect(addr).unwrap();
        let mut raw = Vec::new();
        client.read_to_end(&mut raw).unwrap();
        server.join().unwrap();
        let text = String::from_utf8_lossy(&raw);
        assert!(text.starts_with("HTTP/1.1 404 Not Found\r\n"));
        assert!(text.ends_with("not found"));
    }

    #[test]
    fn keep_alive_connection_serves_sequential_requests() {
        use std::io::Write;
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut pending = Vec::new();
            let first = read_request_buffered(&mut stream, &mut pending)
                .unwrap()
                .unwrap();
            write_response_opts(
                &mut stream,
                200,
                "text/plain",
                b"one",
                ResponseOptions {
                    include_body: true,
                    keep_alive: true,
                },
            )
            .unwrap();
            let second = read_request_buffered(&mut stream, &mut pending)
                .unwrap()
                .unwrap();
            write_response_opts(
                &mut stream,
                200,
                "text/plain",
                b"two",
                ResponseOptions {
                    include_body: true,
                    keep_alive: false,
                },
            )
            .unwrap();
            (first, second)
        });
        fn read_response(stream: &mut TcpStream) -> String {
            let mut raw = Vec::new();
            let mut buf = [0u8; 512];
            let header_end = loop {
                let n = stream.read(&mut buf).unwrap();
                assert!(n > 0);
                raw.extend_from_slice(&buf[..n]);
                if let Some(pos) = find_header_end(&raw) {
                    break pos;
                }
            };
            let headers = String::from_utf8_lossy(&raw[..header_end]).to_string();
            let content_length = headers
                .lines()
                .find_map(|line| line.strip_prefix("Content-Length: "))
                .and_then(|value| value.trim().parse::<usize>().ok())
                .unwrap_or(0);
            let body_start = header_end + 4;
            while raw.len() < body_start + content_length {
                let n = stream.read(&mut buf).unwrap();
                assert!(n > 0);
                raw.extend_from_slice(&buf[..n]);
            }
            String::from_utf8_lossy(&raw).to_string()
        }
        let mut client = TcpStream::connect(addr).unwrap();
        client
            .write_all(b"GET /one HTTP/1.1\r\nHost: localhost\r\n\r\n")
            .unwrap();
        let first = read_response(&mut client);
        assert!(first.contains("Connection: keep-alive\r\n"), "{first}");
        assert!(first.ends_with("\r\n\r\none"), "{first}");
        client
            .write_all(b"GET /two HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
            .unwrap();
        let second = read_response(&mut client);
        assert!(second.contains("Connection: close\r\n"), "{second}");
        assert!(second.ends_with("\r\n\r\ntwo"), "{second}");
        let (first, second) = server.join().unwrap();
        assert_eq!(first.path, "/one");
        assert_eq!(second.path, "/two");
    }

    #[test]
    fn buffered_reader_preserves_pipelined_request() {
        use std::io::Write;
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut pending = Vec::new();
            let first = read_request_buffered(&mut stream, &mut pending)
                .unwrap()
                .unwrap();
            let second = read_request_buffered(&mut stream, &mut pending)
                .unwrap()
                .unwrap();
            (first.path, second.path)
        });
        let mut client = TcpStream::connect(addr).unwrap();
        client
            .write_all(b"GET /a HTTP/1.1\r\nHost: x\r\n\r\nGET /b HTTP/1.1\r\nHost: x\r\n\r\n")
            .unwrap();
        let (a, b) = server.join().unwrap();
        assert_eq!(a, "/a");
        assert_eq!(b, "/b");
    }

    #[test]
    fn responses_include_security_headers_and_html_csp() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            write_response(&mut stream, 200, "text/html; charset=utf-8", b"<html>").unwrap();
        });
        let mut client = TcpStream::connect(addr).unwrap();
        let mut raw = Vec::new();
        client.read_to_end(&mut raw).unwrap();
        server.join().unwrap();
        let text = String::from_utf8_lossy(&raw);
        assert!(text.contains("X-Content-Type-Options: nosniff\r\n"));
        assert!(text.contains("Referrer-Policy: no-referrer\r\n"));
        assert!(text.contains("X-Frame-Options: DENY\r\n"));
        assert!(text.contains("Content-Security-Policy:"));
    }

    #[test]
    fn request_body_uses_idle_timeout_instead_of_total_age() {
        use std::io::Write;
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut pending = Vec::new();
            read_request_buffered_with_idle_timeout(
                &mut stream,
                &mut pending,
                Duration::from_millis(300),
            )
        });
        let mut client = TcpStream::connect(addr).unwrap();
        client
            .write_all(b"POST /api/rpc HTTP/1.1\r\nHost: x\r\nContent-Length: 6\r\n\r\n")
            .unwrap();
        // Total transfer time (3 * 120 ms) exceeds the 300 ms idle timeout,
        // but no individual gap between chunks does, so the request succeeds.
        for chunk in [b"ab".as_slice(), b"cd".as_slice(), b"ef".as_slice()] {
            thread::sleep(Duration::from_millis(120));
            client.write_all(chunk).unwrap();
            client.flush().unwrap();
        }
        let request = server.join().unwrap().unwrap().unwrap();
        assert_eq!(request.body, b"abcdef");
    }

    #[test]
    fn stalled_request_body_hits_idle_timeout() {
        use std::io::Write;
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let server = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut pending = Vec::new();
            read_request_buffered_with_idle_timeout(
                &mut stream,
                &mut pending,
                Duration::from_millis(120),
            )
        });
        let mut client = TcpStream::connect(addr).unwrap();
        client
            .write_all(b"POST /api/rpc HTTP/1.1\r\nHost: x\r\nContent-Length: 6\r\n\r\nab")
            .unwrap();
        client.flush().unwrap();
        thread::sleep(Duration::from_millis(220));
        let _ = client.write_all(b"cdef");
        let result = server.join().unwrap();
        assert!(matches!(
            result,
            Err(RequestError::BadRequest("request body timed out"))
        ));
    }
}
