//! Static asset routing for the Flutter web build.
//!
//! The server serves the compiled Flutter web bundle only; there is no second
//! hand-written client. Flutter's `/editor` entry point is a client-side route,
//! so unknown asset paths fall back to `index.html` like a standard SPA host.

use std::fs;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

pub struct StaticResponse {
    pub status: u16,
    pub content_type: &'static str,
    pub body: Vec<u8>,
    /// Strong-ish validator derived from size + modified time for 304 handling.
    pub etag: Option<String>,
}

fn text(status: u16, body: impl Into<Vec<u8>>) -> StaticResponse {
    StaticResponse {
        status,
        content_type: "text/plain",
        body: body.into(),
        etag: None,
    }
}

fn etag_for(metadata: &fs::Metadata) -> String {
    let len = metadata.len();
    let stamp = metadata
        .modified()
        .ok()
        .and_then(|time| time.duration_since(UNIX_EPOCH).ok())
        .map(|duration| duration.as_nanos())
        .unwrap_or(0);
    format!("\"{len:x}-{stamp:x}\"")
}

fn serve_file(
    file_path: &Path,
    content_type: &'static str,
    if_none_match: Option<&str>,
) -> StaticResponse {
    let Ok(metadata) = fs::metadata(file_path) else {
        return text(404, "not found");
    };
    let etag = etag_for(&metadata);
    if if_none_match.is_some_and(|value| {
        value.trim() == etag || value.trim().strip_prefix("W/") == Some(etag.as_str())
    }) {
        return StaticResponse {
            status: 304,
            content_type,
            body: Vec::new(),
            etag: Some(etag),
        };
    }
    match fs::read(file_path) {
        Ok(bytes) => StaticResponse {
            status: 200,
            content_type,
            body: bytes,
            etag: Some(etag),
        },
        Err(e) => text(500, format!("read error: {e}")),
    }
}

/// Resolve a request path against the Flutter web bundle.
///
/// `if_none_match` enables cheap conditional GETs (304) so browser refreshes
/// do not re-download the full Flutter JS/WASM bundle.
fn resolve_under_root(
    root: &Path,
    relative: &str,
    content_type: &'static str,
    if_none_match: Option<&str>,
) -> Option<StaticResponse> {
    let candidate = root.join(relative);
    let canonical = fs::canonicalize(&candidate).ok()?;
    if !canonical.starts_with(root) {
        return Some(text(403, "forbidden"));
    }
    if canonical.is_file() {
        Some(serve_file(&canonical, content_type, if_none_match))
    } else {
        None
    }
}

pub fn resolve_static(web_dir: &Path, path: &str, if_none_match: Option<&str>) -> StaticResponse {
    let is_index_route = matches!(path, "/" | "/index.html" | "/editor" | "/editor/");
    let relative = if is_index_route {
        "index.html"
    } else {
        path.trim_start_matches('/')
    };
    if relative.contains("..")
        || relative.contains('\0')
        || relative.contains('\\')
        || relative.starts_with('/')
    {
        return text(400, "bad path");
    }
    let root = fs::canonicalize(web_dir).unwrap_or_else(|_| web_dir.to_path_buf());
    if let Some(response) =
        resolve_under_root(&root, relative, content_type(relative), if_none_match)
    {
        return response;
    }
    if !is_index_route
        && let Some(response) = resolve_under_root(
            &root,
            "index.html",
            "text/html; charset=utf-8",
            if_none_match,
        )
    {
        return response;
    }
    if !root.join("index.html").is_file() {
        return text(404, "Flutter web assets not found (missing index.html)");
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
        let root = resolve_static(&dir, "/", None);
        assert_eq!(root.status, 200);
        assert_eq!(root.body, b"<html>flutter index</html>");
        assert!(root.content_type.starts_with("text/html"));

        let editor = resolve_static(&dir, "/editor", None);
        assert_eq!(editor.status, 200);
        assert_eq!(editor.body, b"<html>flutter index</html>");

        let trailing = resolve_static(&dir, "/editor/", None);
        assert_eq!(trailing.status, 200);
        assert_eq!(trailing.body, b"<html>flutter index</html>");

        let script = resolve_static(&dir, "/main.dart.js", None);
        assert_eq!(script.status, 200);
        assert_eq!(script.content_type, "application/javascript; charset=utf-8");
        assert_eq!(script.body, b"console.log('app')");

        let wasm = resolve_static(&dir, "/canvaskit/canvaskit.wasm", None);
        assert_eq!(wasm.content_type, "application/wasm");
        assert_eq!(wasm.body, b"wasm");

        let fallback = resolve_static(&dir, "/some/deep/route", None);
        assert_eq!(fallback.status, 200);
        assert_eq!(fallback.body, b"<html>flutter index</html>");

        let etag = script.etag.as_deref().expect("asset etag");
        let not_modified = resolve_static(&dir, "/main.dart.js", Some(etag));
        assert_eq!(not_modified.status, 304);
        assert!(not_modified.body.is_empty());
        let stale = resolve_static(&dir, "/main.dart.js", Some("\"old\""));
        assert_eq!(stale.status, 200);

        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn rejects_traversal_and_reports_missing_bundle() {
        let dir = temp_web_dir();
        assert_eq!(resolve_static(&dir, "/../secret", None).status, 400);
        let empty = std::env::temp_dir().join(format!(
            "rsterm-server-empty-{}-{}",
            std::process::id(),
            NEXT_TEMP.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir_all(&empty).unwrap();
        let missing = resolve_static(&empty, "/missing", None);
        assert_eq!(missing.status, 404);
        let body = String::from_utf8(missing.body).unwrap();
        assert!(body.contains("missing index.html"), "{body}");
        let _ = fs::remove_dir_all(empty);
        let _ = fs::remove_dir_all(dir);
    }

    #[cfg(unix)]
    #[test]
    fn rejects_symlink_escape() {
        use std::os::unix::fs::symlink;
        let base = temp_web_dir();
        let outside = temp_web_dir();
        let secret = outside.join("secret.txt");
        fs::write(&secret, b"secret").unwrap();
        symlink(&secret, base.join("leak.txt")).unwrap();
        let response = resolve_static(&base, "/leak.txt", None);
        assert_eq!(response.status, 403);
        assert!(response.body != b"secret");
        let _ = fs::remove_dir_all(base);
        let _ = fs::remove_dir_all(outside);
    }

    #[test]
    fn maps_common_asset_types() {
        assert_eq!(content_type("index.html"), "text/html; charset=utf-8");
        assert_eq!(content_type("assets/a.json"), "application/json");
        assert_eq!(content_type("font.woff2"), "font/woff2");
        assert_eq!(content_type("blob.bin"), "application/octet-stream");
    }
}
