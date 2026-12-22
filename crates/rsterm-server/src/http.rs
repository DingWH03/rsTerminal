//! Minimal HTTP/1.1 helpers shared by the Rust web server.
//!
//! Requests are small JSON RPC envelopes or static asset reads, so a tiny
//! single-request-per-connection parser is enough and keeps the server free of
//! extra runtime dependencies.

use std::collections::HashMap;
use std::io::{Read, Write};
use std::net::TcpStream;

pub struct Request {
    pub method: String,
    pub path: String,
    pub headers: HashMap<String, String>,
    pub body: Vec<u8>,
}

pub fn authorized(request: &Request, query: &str, expected: Option<&str>) -> bool {
    let Some(token) = expected else {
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

pub fn read_request(stream: &mut TcpStream) -> std::io::Result<Option<Request>> {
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
    let reason = match status {
        200 => "OK",
        204 => "No Content",
        304 => "Not Modified",
        400 => "Bad Request",
        403 => "Forbidden",
        404 => "Not Found",
        500 => "Internal Server Error",
        _ => "OK",
    };
    let mut headers = String::new();
    let has_cache_control = extra_headers
        .iter()
        .any(|(name, _)| name.eq_ignore_ascii_case("cache-control"));
    if !has_cache_control {
        headers.push_str("Cache-Control: no-store\r\n");
    }
    for (name, value) in extra_headers {
        headers.push_str(name);
        headers.push_str(": ");
        headers.push_str(value);
        headers.push_str("\r\n");
    }
    let header = format!(
        "HTTP/1.1 {status} {reason}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\n{headers}Connection: close\r\n\r\n",
        body.len()
    );
    stream.write_all(header.as_bytes())?;
    if !body.is_empty() {
        stream.write_all(body)?;
    }
    stream.flush()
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
    }

    #[test]
    fn token_auth_accepts_header_or_query() {
        let mut headers = HashMap::new();
        headers.insert("x-rsterm-token".to_string(), "secret".to_string());
        let with_header = Request {
            method: "GET".into(),
            path: "/".into(),
            headers,
            body: Vec::new(),
        };
        let without_header = Request {
            method: "GET".into(),
            path: "/".into(),
            headers: HashMap::new(),
            body: Vec::new(),
        };
        assert!(authorized(&with_header, "", Some("secret")));
        assert!(!authorized(&with_header, "", Some("other")));
        assert!(authorized(&without_header, "token=secret", Some("secret")));
        assert!(!authorized(&without_header, "token=nope", Some("secret")));
        assert!(authorized(&without_header, "", None));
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
}
