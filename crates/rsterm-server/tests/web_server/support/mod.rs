//! Shared process, HTTP and JSON-RPC primitives for `rsterm-server` black-box
//! integration tests.
//!
//! Design goals:
//! - one isolated config/home/web/log tree per test environment;
//! - one real `rsterm-server` child process per server instance;
//! - ephemeral loopback port discovered from the server's startup line;
//! - automatic child cleanup and captured stdout/stderr on startup failure.

use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{Read, Write};
use std::net::TcpStream;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;
use std::time::{Duration, Instant};

use serde_json::{Value, json};

static NEXT_RUN: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(tag: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "rsterm-web-it-{tag}-{}-{}",
            std::process::id(),
            NEXT_RUN.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir_all(&path).expect("create test temp directory");
        Self(path)
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

/// Isolated filesystem environment shared by all server processes in one case.
pub(crate) struct TestEnv {
    root: TempDir,
    home: PathBuf,
    config_root: PathBuf,
    web_dir: PathBuf,
}

impl TestEnv {
    pub(crate) fn new(tag: &str) -> Self {
        let root = TempDir::new(tag);
        let home = root.path().join("home");
        let config_root = root.path().join("config-root");
        let web_dir = root.path().join("web");
        fs::create_dir_all(&home).unwrap();
        fs::create_dir_all(&config_root).unwrap();
        fs::create_dir_all(&web_dir).unwrap();
        fs::write(
            web_dir.join("index.html"),
            "<!doctype html><title>integration</title><div>integration-index</div>",
        )
        .unwrap();
        fs::write(web_dir.join("app.js"), "console.log('integration');").unwrap();
        Self {
            root,
            home,
            config_root,
            web_dir,
        }
    }

    pub(crate) fn root_path(&self) -> &Path {
        self.root.path()
    }

    pub(crate) fn config_root_display(&self) -> String {
        self.config_root.display().to_string()
    }

    /// Spawn a server process pointing at this environment's isolated paths.
    pub(crate) fn start_server(&self, extra_args: &[&str]) -> TestServer {
        TestServer::start(self, extra_args, &[])
    }

    /// Spawn a server process with additional explicit environment variables.
    pub(crate) fn start_server_with_env(
        &self,
        extra_args: &[&str],
        extra_env: &[(&str, &str)],
    ) -> TestServer {
        TestServer::start(self, extra_args, extra_env)
    }
}

/// Running `rsterm-server` child process; killed and reaped on drop.
pub(crate) struct TestServer {
    child: Child,
    pub(crate) base: String,
}

impl TestServer {
    fn start(env: &TestEnv, extra_args: &[&str], extra_env: &[(&str, &str)]) -> Self {
        let run_dir = env
            .root
            .path()
            .join(format!("run-{}", NEXT_RUN.fetch_add(1, Ordering::Relaxed)));
        let log_dir = run_dir.join("logs");
        fs::create_dir_all(&log_dir).unwrap();
        let stdout_path = run_dir.join("stdout.log");
        let stderr_path = run_dir.join("stderr.log");

        let mut command = Command::new(env!("CARGO_BIN_EXE_rsterm-server"));
        command
            .arg("--bind")
            .arg("127.0.0.1:0")
            .arg("--web-dir")
            .arg(&env.web_dir)
            .args(extra_args)
            .env("HOME", &env.home)
            .env("USERPROFILE", &env.home)
            .env("XDG_CONFIG_HOME", &env.config_root)
            .env("APPDATA", &env.config_root)
            .env("LOCALAPPDATA", &env.config_root)
            .env("RSTERM_LOG_DIR", &log_dir)
            .env("RSTERM_LOG_LEVEL", "error")
            .env("RSTERM_LOG_CONSOLE", "0")
            .stdout(Stdio::from(File::create(&stdout_path).unwrap()))
            .stderr(Stdio::from(File::create(&stderr_path).unwrap()));
        clear_inherited_server_env(&mut command);
        command.envs(extra_env.iter().copied());

        let mut child = command.spawn().expect("spawn rsterm-server");
        let deadline = Instant::now() + Duration::from_secs(15);
        loop {
            let stdout = fs::read_to_string(&stdout_path).unwrap_or_default();
            if let Some(base) = parse_server_base(&stdout) {
                return Self { child, base };
            }
            if let Some(status) = child.try_wait().expect("poll server child") {
                let stderr = fs::read_to_string(&stderr_path).unwrap_or_default();
                panic!(
                    "rsterm-server exited early with {status}\nstdout:\n{stdout}\nstderr:\n{stderr}"
                );
            }
            if Instant::now() >= deadline {
                let _ = child.kill();
                let _ = child.wait();
                let stderr = fs::read_to_string(&stderr_path).unwrap_or_default();
                panic!(
                    "rsterm-server did not start within 15s\nstdout:\n{stdout}\nstderr:\n{stderr}"
                );
            }
            thread::sleep(Duration::from_millis(15));
        }
    }
}

impl Drop for TestServer {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn clear_inherited_server_env(command: &mut Command) {
    for key in [
        "RSTERM_WEB_BIND",
        "RSTERM_WEB_TOKEN",
        "RSTERM_WEB_DIR",
        "RSTERM_WEB_ALLOWED_HOSTS",
        "RSTERM_WEB_MAX_CONNECTIONS",
        "RSTERM_WEB_MAX_LONG_POLLS",
        "RSTERM_WEB_MAX_POLL_WAIT_MS",
        "RSTERM_WEB_SECURE_COOKIE",
        "RSTERM_DB_PASSWORD",
        "RSTERM_LOG_MAX_BYTES",
        "RSTERM_LOG_MAX_FILES",
        "RSTERM_LOG_MAX_AGE_DAYS",
    ] {
        command.env_remove(key);
    }
}

fn parse_server_base(stdout: &str) -> Option<String> {
    const PREFIX: &str = "rsTerminal web server listening on http://";
    stdout.lines().find_map(|line| {
        let rest = line.strip_prefix(PREFIX)?;
        let authority = rest.split('/').next().unwrap_or(rest);
        Some(format!("http://{authority}"))
    })
}

pub(crate) struct HttpResponse {
    pub(crate) status: u16,
    pub(crate) headers: HashMap<String, String>,
    pub(crate) body: Vec<u8>,
}

impl HttpResponse {
    pub(crate) fn json(&self) -> Value {
        serde_json::from_slice(&self.body).unwrap_or_else(|error| {
            panic!(
                "response body is not JSON ({error}): {}",
                String::from_utf8_lossy(&self.body)
            )
        })
    }
}

/// Send one HTTP/1.1 request with `Connection: close` and parse the response.
pub(crate) fn http_request(
    base: &str,
    method: &str,
    path: &str,
    headers: &[(&str, &str)],
    body: Option<&[u8]>,
) -> HttpResponse {
    let authority = base.strip_prefix("http://").unwrap_or(base);
    let mut stream = TcpStream::connect(authority).expect("connect to test server");
    stream
        .set_read_timeout(Some(Duration::from_secs(10)))
        .unwrap();
    stream
        .set_write_timeout(Some(Duration::from_secs(5)))
        .unwrap();

    let mut request = format!("{method} {path} HTTP/1.1\r\n");
    if !headers
        .iter()
        .any(|(name, _)| name.eq_ignore_ascii_case("host"))
    {
        request.push_str(&format!("Host: {authority}\r\n"));
    }
    if !headers
        .iter()
        .any(|(name, _)| name.eq_ignore_ascii_case("connection"))
    {
        request.push_str("Connection: close\r\n");
    }
    for (name, value) in headers {
        request.push_str(&format!("{name}: {value}\r\n"));
    }
    if let Some(body) = body {
        request.push_str(&format!("Content-Length: {}\r\n", body.len()));
    }
    request.push_str("\r\n");

    stream.write_all(request.as_bytes()).unwrap();
    if let Some(body) = body {
        stream.write_all(body).unwrap();
    }
    stream.flush().unwrap();

    let mut raw = Vec::new();
    stream.read_to_end(&mut raw).expect("read response");
    let header_end = raw
        .windows(4)
        .position(|window| window == b"\r\n\r\n")
        .unwrap_or_else(|| panic!("malformed HTTP response: {raw:?}"));
    let head = String::from_utf8_lossy(&raw[..header_end]);
    let mut lines = head.split("\r\n");
    let status_line = lines.next().unwrap_or_default();
    let status = status_line
        .split_whitespace()
        .nth(1)
        .and_then(|value| value.parse::<u16>().ok())
        .unwrap_or_else(|| panic!("invalid status line: {status_line:?}"));
    let mut response_headers = HashMap::new();
    for line in lines {
        if let Some((name, value)) = line.split_once(':') {
            response_headers.insert(name.trim().to_ascii_lowercase(), value.trim().to_string());
        }
    }
    let body = raw[header_end + 4..].to_vec();
    HttpResponse {
        status,
        headers: response_headers,
        body,
    }
}

/// Send an unauthenticated JSON-RPC request and return the raw HTTP response.
pub(crate) fn rpc_raw(base: &str, method: &str, params: Value) -> HttpResponse {
    let body = serde_json::to_vec(&json!({ "method": method, "params": params })).unwrap();
    http_request(
        base,
        "POST",
        "/api/rpc",
        &[("Content-Type", "application/json")],
        Some(&body),
    )
}

/// Send a JSON-RPC request and assert the HTTP/JSON envelopes succeeded.
pub(crate) fn rpc_ok(base: &str, method: &str, params: Value) -> Value {
    let response = rpc_raw(base, method, params);
    assert_eq!(
        response.status,
        200,
        "{method} HTTP {}: {}",
        response.status,
        String::from_utf8_lossy(&response.body)
    );
    let envelope = response.json();
    assert_eq!(
        envelope.get("ok"),
        Some(&Value::Bool(true)),
        "{method} failed: {envelope}"
    );
    envelope["result"].clone()
}

/// Canonical `ConnectionData` payload for local saved connections.
pub(crate) fn connection_payload(id: &str, name: &str) -> Value {
    json!({
        "id": id,
        "name": name,
        "connType": "local",
        "favorite": false,
        "lastConnected": null,
        "shell": "/bin/sh",
        "workingDir": null,
        "sshHost": null,
        "sshPort": null,
        "sshUser": null,
        "proxyJump": null,
        "portForwards": [],
        "sshPassword": null,
        "hasSshPassword": false,
        "authUserId": null,
        "profileId": null,
        "envVars": [],
        "serialPort": null,
        "serialBaud": null,
        "bleDevice": null
    })
}
