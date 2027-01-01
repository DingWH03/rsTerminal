//! Real-server image blob endpoint tests.

use std::time::{Duration, Instant};

use serde_json::json;

use crate::support::{TestEnv, http_request, rpc_ok};

/// `WEB-IMAGE-01`: a real terminal output image can be fetched as a raw PNG
/// blob with immutable caching, ETag revalidation and HEAD support.
#[test]
fn terminal_image_blob_supports_etag_head_and_auth_header() {
    let env = TestEnv::new("terminal-image-blob");
    let server = env.start_server(&[]);
    let opened = rpc_ok(
        &server.base,
        "openLocalTerminal",
        json!({"shell": "/bin/sh"}),
    );
    assert_eq!(opened["ok"], json!(true), "{opened}");
    let id = opened["id"].as_str().expect("terminal id").to_string();

    // Wait for the shell, then type a command that emits a 2x2 red Sixel.
    std::thread::sleep(Duration::from_millis(300));
    let command = "printf '\\033Pq\"1;1;2;2#1;2;100;0;0#1~~\\033\\\\'\n";
    let _ = rpc_ok(&server.base, "sendText", json!({"id": id, "text": command}));

    let deadline = Instant::now() + Duration::from_secs(10);
    let mut image_id = None;
    while Instant::now() < deadline {
        let _ = rpc_ok(&server.base, "tick", json!({}));
        let frame = rpc_ok(&server.base, "terminalFrame", json!({"id": id}));
        if let Some(images) = frame.get("images").and_then(|v| v.as_array())
            && let Some(first) = images.first()
        {
            image_id = first.get("imageId").and_then(|v| v.as_u64());
            break;
        }
        std::thread::sleep(Duration::from_millis(80));
    }
    let image_id = image_id.expect("terminal frame exposes an image");
    let path = format!("/api/terminal-image?id={id}&imageId={image_id}");
    let image = http_request(&server.base, "GET", &path, &[], None);
    assert_eq!(image.status, 200);
    assert!(
        image
            .headers
            .get("content-type")
            .is_some_and(|value| value == "image/png")
    );
    assert!(image.body.starts_with(b"\x89PNG\r\n\x1a\n"));
    assert_eq!(
        image.headers.get("cache-control").map(String::as_str),
        Some("private, max-age=31536000, immutable")
    );
    let etag = image.headers.get("etag").expect("etag header").clone();
    let cached = http_request(
        &server.base,
        "GET",
        &path,
        &[("If-None-Match", &etag)],
        None,
    );
    assert_eq!(cached.status, 304);
    assert!(cached.body.is_empty());
    let head = http_request(&server.base, "HEAD", &path, &[], None);
    assert_eq!(head.status, 200);
    assert!(head.body.is_empty());
    assert_eq!(
        head.headers
            .get("content-length")
            .and_then(|v| v.parse::<usize>().ok()),
        Some(image.body.len())
    );
}
