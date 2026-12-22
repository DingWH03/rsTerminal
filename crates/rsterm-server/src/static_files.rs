//! Static asset routing for the embedded legacy fallback and Flutter web build.
//!
//! Flutter's `/editor` entry point is a client-side route, so unknown paths
//! fall back to `index.html` just like a standard SPA host.

use std::fs;
use std::path::{Path, PathBuf};

const INDEX_HTML: &str = include_str!("../web/index.html");
const APP_JS: &str = include_str!("../web/app.js");
const STYLE_CSS: &str = include_str!("../web/style.css");

pub struct StaticResponse {
    pub status: u16,
    pub content_type: &'static str,
    pub body: Vec<u8>,
}

fn text(status: u16, body: impl Into<Vec<u8>>) -> StaticResponse {
    StaticResponse {
        status,
        content_type: "text/plain",
        body: body.into(),
    }
}

pub fn resolve_static(web_dir: Option<&Path>, path: &str, token: Option<&str>) -> StaticResponse {
    let is_index_route = matches!(path, "/" | "/index.html" | "/editor" | "/editor/");
    let relative = if is_index_route {
        "index.html"
    } else {
        path.trim_start_matches('/')
    };
    if relative.contains("..") {
        return text(400, "bad path");
    }
    if let Some(dir) = web_dir {
        let file_path = dir.join(relative);
        if file_path.is_file() {
            return match fs::read(&file_path) {
                Ok(bytes) => StaticResponse {
                    status: 200,
                    content_type: content_type(relative),
                    body: bytes,
                },
                Err(e) => text(500, format!("read error: {e}")),
            };
        }
        if !is_index_route {
            let index = dir.join("index.html");
            if index.is_file()
                && let Ok(bytes) = fs::read(index)
            {
                return StaticResponse {
                    status: 200,
                    content_type: "text/html; charset=utf-8",
                    body: bytes,
                };
            }
        }
    }
    let embedded = match path {
        "/" | "/index.html" | "/editor" | "/editor/" => {
            Some(("text/html; charset=utf-8", INDEX_HTML))
        }
        "/app.js" => Some(("application/javascript; charset=utf-8", APP_JS)),
        "/style.css" => Some(("text/css; charset=utf-8", STYLE_CSS)),
        _ => None,
    };
    if let Some((content_type, body)) = embedded {
        let body = if matches!(path, "/" | "/index.html" | "/editor" | "/editor/") {
            let token_json = token
                .map(|value| serde_json::to_string(value).unwrap_or_else(|_| "\"\"".into()))
                .unwrap_or_else(|| "\"\"".into());
            body.replace("__RSTERM_TOKEN__", &token_json)
        } else {
            body.to_string()
        };
        return StaticResponse {
            status: 200,
            content_type,
            body: body.into_bytes(),
        };
    }
    text(404, "not found")
}

pub fn content_type(path: &str) -> &'static str {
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

/// Locate bundled Flutter web assets next to the executable, inside an
/// AppImage-style share prefix, or in the local development build directory.
pub fn discover_web_dir() -> Option<PathBuf> {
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

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicU64, Ordering};

    static NEXT_TEMP: AtomicU64 = AtomicU64::new(0);

    fn temp_web_dir() -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-server-web-{}-{}",
            std::process::id(),
            NEXT_TEMP.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir_all(dir.join("canvaskit")).unwrap();
        fs::write(dir.join("index.html"), "<html>flutter index</html>").unwrap();
        fs::write(dir.join("main.dart.js"), "console.log('app')").unwrap();
        fs::write(dir.join("canvaskit/canvaskit.wasm"), b"wasm").unwrap();
        dir
    }

    #[test]
    fn serves_flutter_assets_and_spa_routes() {
        let dir = temp_web_dir();
        let root = resolve_static(Some(&dir), "/", None);
        assert_eq!(root.status, 200);
        assert_eq!(root.body, b"<html>flutter index</html>");
        assert!(root.content_type.starts_with("text/html"));

        let editor = resolve_static(Some(&dir), "/editor", None);
        assert_eq!(editor.status, 200);
        assert_eq!(editor.body, b"<html>flutter index</html>");

        let unknown = resolve_static(Some(&dir), "/editor/", None);
        assert_eq!(unknown.status, 200);
        assert_eq!(unknown.body, b"<html>flutter index</html>");

        let script = resolve_static(Some(&dir), "/main.dart.js", None);
        assert_eq!(script.status, 200);
        assert_eq!(script.content_type, "application/javascript; charset=utf-8");
        assert_eq!(script.body, b"console.log('app')");

        let wasm = resolve_static(Some(&dir), "/canvaskit/canvaskit.wasm", None);
        assert_eq!(wasm.content_type, "application/wasm");
        assert_eq!(wasm.body, b"wasm");

        let fallback = resolve_static(Some(&dir), "/some/deep/route", None);
        assert_eq!(fallback.status, 200);
        assert_eq!(fallback.body, b"<html>flutter index</html>");

        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn rejects_traversal_and_supports_embedded_fallback() {
        let dir = temp_web_dir();
        assert_eq!(resolve_static(Some(&dir), "/../secret", None).status, 400);
        let empty = std::env::temp_dir().join(format!(
            "rsterm-server-empty-{}-{}",
            std::process::id(),
            NEXT_TEMP.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir_all(&empty).unwrap();
        let missing = resolve_static(Some(&empty), "/missing", None);
        assert_eq!(missing.status, 404);
        let _ = fs::remove_dir_all(empty);
        let index = resolve_static(None, "/editor", Some("tok\"en"));
        assert_eq!(index.status, 200);
        let body = String::from_utf8(index.body).unwrap();
        assert!(body.contains("tok\\\"en"), "token should be JSON-encoded");
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn maps_common_asset_types() {
        assert_eq!(content_type("index.html"), "text/html; charset=utf-8");
        assert_eq!(content_type("assets/a.json"), "application/json");
        assert_eq!(content_type("font.woff2"), "font/woff2");
        assert_eq!(content_type("blob.bin"), "application/octet-stream");
    }
}
