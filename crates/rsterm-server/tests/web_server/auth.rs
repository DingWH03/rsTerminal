//! `WEB-AUTH-*`: authentication, host/origin checks and static asset security.

use crate::support::{TestEnv, http_request};

/// `WEB-AUTH-01`: token login issues an HttpOnly cookie; subsequent APIs accept
/// header/cookie credentials, reject query-string tokens, and enforce Host.
#[test]
fn authenticated_http_contract_and_host_policy() {
    let env = TestEnv::new("auth");
    let server = env.start_server(&["--token", "integration-secret"]);

    let health = http_request(&server.base, "GET", "/healthz", &[], None);
    assert_eq!(health.status, 200);
    assert_eq!(health.json()["ok"], serde_json::json!(true));

    let unauth = http_request(&server.base, "GET", "/api/state", &[], None);
    assert_eq!(unauth.status, 403);
    assert_eq!(unauth.json()["error"], serde_json::json!("unauthorized"));

    let login = http_request(
        &server.base,
        "POST",
        "/api/login",
        &[("Content-Type", "application/json")],
        Some(br#"{"token":"integration-secret"}"#),
    );
    assert_eq!(login.status, 200);
    let set_cookie = login
        .headers
        .get("set-cookie")
        .expect("login Set-Cookie header");
    assert!(set_cookie.contains("rsterm_token=integration-secret"));
    assert!(set_cookie.contains("HttpOnly"));
    assert!(set_cookie.contains("SameSite=Strict"));
    assert!(!set_cookie.contains("Secure"));
    let cookie = set_cookie.split(';').next().unwrap().to_string();

    let state = http_request(
        &server.base,
        "GET",
        "/api/state",
        &[("Cookie", &cookie)],
        None,
    );
    assert_eq!(state.status, 200);
    let state_json = state.json();
    assert_eq!(state_json["ok"], serde_json::json!(true));
    assert_eq!(state_json["sessions"], serde_json::json!([]));

    // Post-login APIs must accept header/cookie credentials, not query tokens.
    let query_token = http_request(
        &server.base,
        "GET",
        "/api/state?token=integration-secret",
        &[],
        None,
    );
    assert_eq!(query_token.status, 403);

    let header_auth = http_request(
        &server.base,
        "GET",
        "/api/state",
        &[("X-Rsterm-Token", "integration-secret")],
        None,
    );
    assert_eq!(header_auth.status, 200);

    let evil_host = http_request(
        &server.base,
        "GET",
        "/api/state",
        &[("Cookie", &cookie), ("Host", "evil.example")],
        None,
    );
    assert_eq!(evil_host.status, 403);
    assert_eq!(
        evil_host.json()["error"],
        serde_json::json!("forbidden host or origin")
    );
}

/// `WEB-AUTH-04`: terminal image blob endpoint shares API auth/Host policy and
/// validates query parameters before looking up image bytes.
#[test]
fn terminal_image_endpoint_requires_auth_and_validates_parameters() {
    let env = TestEnv::new("terminal-image-auth");
    let server = env.start_server(&["--token", "integration-secret"]);

    let unauth = http_request(
        &server.base,
        "GET",
        "/api/terminal-image?id=missing&imageId=1",
        &[],
        None,
    );
    assert_eq!(unauth.status, 403);

    let missing_params = http_request(
        &server.base,
        "GET",
        "/api/terminal-image",
        &[("X-Rsterm-Token", "integration-secret")],
        None,
    );
    assert_eq!(missing_params.status, 400);

    let bad_image = http_request(
        &server.base,
        "GET",
        "/api/terminal-image?id=missing&imageId=abc",
        &[("X-Rsterm-Token", "integration-secret")],
        None,
    );
    assert_eq!(bad_image.status, 400);

    let unknown = http_request(
        &server.base,
        "GET",
        "/api/terminal-image?id=missing&imageId=1",
        &[("X-Rsterm-Token", "integration-secret")],
        None,
    );
    assert_eq!(unknown.status, 404);
}

/// `WEB-AUTH-02`: static responses carry security headers/CSP and support ETag
/// conditional requests. `/healthz` reports the baseline security headers too.
#[test]
fn static_assets_security_headers_etag_and_byte_ranges() {
    let env = TestEnv::new("static");
    let server = env.start_server(&[]);

    let health = http_request(&server.base, "GET", "/healthz", &[], None);
    assert_eq!(health.status, 200);
    assert_eq!(
        health
            .headers
            .get("x-content-type-options")
            .map(String::as_str),
        Some("nosniff")
    );
    assert_eq!(
        health.headers.get("x-frame-options").map(String::as_str),
        Some("DENY")
    );
    assert_eq!(
        health.headers.get("cache-control").map(String::as_str),
        Some("no-store")
    );

    let index = http_request(&server.base, "GET", "/index.html", &[], None);
    assert_eq!(index.status, 200);
    assert!(
        index
            .headers
            .get("content-type")
            .is_some_and(|value| value.starts_with("text/html"))
    );
    assert!(
        index
            .headers
            .get("content-security-policy")
            .is_some_and(|value| value.contains("default-src 'self'"))
    );
    assert!(String::from_utf8_lossy(&index.body).contains("integration-index"));

    let script = http_request(&server.base, "GET", "/app.js", &[], None);
    assert_eq!(script.status, 200);
    assert!(
        script
            .headers
            .get("content-type")
            .is_some_and(|value| value.starts_with("application/javascript"))
    );
    let etag = script.headers.get("etag").expect("static asset ETag");
    let not_modified = http_request(
        &server.base,
        "GET",
        "/app.js",
        &[("If-None-Match", etag)],
        None,
    );
    assert_eq!(not_modified.status, 304);
    assert!(not_modified.body.is_empty());

    // Static bodies stream from disk and support single byte ranges.
    let partial = http_request(
        &server.base,
        "GET",
        "/app.js",
        &[("Range", "bytes=0-6")],
        None,
    );
    assert_eq!(partial.status, 206);
    assert_eq!(
        partial.headers.get("content-range").map(String::as_str),
        Some("bytes 0-6/27")
    );
    assert_eq!(
        partial.headers.get("accept-ranges").map(String::as_str),
        Some("bytes")
    );
    assert_eq!(
        partial.headers.get("content-length").map(String::as_str),
        Some("7")
    );
    assert_eq!(partial.body, b"console");

    let head_range = http_request(
        &server.base,
        "HEAD",
        "/app.js",
        &[("Range", "bytes=0-6")],
        None,
    );
    assert_eq!(head_range.status, 206);
    assert!(head_range.body.is_empty());
    assert_eq!(
        head_range.headers.get("content-length").map(String::as_str),
        Some("7")
    );
    assert_eq!(
        head_range.headers.get("content-range").map(String::as_str),
        Some("bytes 0-6/27")
    );

    let unsatisfiable = http_request(
        &server.base,
        "GET",
        "/app.js",
        &[("Range", "bytes=999-")],
        None,
    );
    assert_eq!(unsatisfiable.status, 416);
    assert!(unsatisfiable.body.is_empty());
    assert_eq!(
        unsatisfiable
            .headers
            .get("content-range")
            .map(String::as_str),
        Some("bytes */27")
    );
}

/// `WEB-AUTH-03`: `--secure-cookie` and the equivalent environment switch add
/// the `Secure` attribute to the login cookie for HTTPS reverse-proxy deploys.
#[test]
fn secure_cookie_switch_marks_login_cookie_secure() {
    for (extra_args, extra_env) in [
        (&["--secure-cookie"][..], &[][..]),
        (&[][..], &[("RSTERM_WEB_SECURE_COOKIE", "1")][..]),
    ] {
        let env_dir = TestEnv::new("secure-cookie");
        let mut args = vec!["--token", "integration-secret"];
        args.extend_from_slice(extra_args);
        let server = env_dir.start_server_with_env(&args, extra_env);
        let login = http_request(
            &server.base,
            "POST",
            "/api/login",
            &[("Content-Type", "application/json")],
            Some(br#"{"token":"integration-secret"}"#),
        );
        assert_eq!(login.status, 200);
        let cookie = login
            .headers
            .get("set-cookie")
            .expect("login Set-Cookie header");
        assert!(cookie.contains("Secure"), "{cookie}");
        assert!(cookie.contains("HttpOnly"), "{cookie}");
        assert!(cookie.contains("SameSite=Strict"), "{cookie}");
    }
}

/// `WEB-AUTH-04`: RPC requires JSON Content-Type and cross-port Origin is
/// rejected even when the origin host matches the server hostname.
#[test]
fn rpc_requires_json_content_type_and_matching_origin_authority() {
    let env = TestEnv::new("auth-origin-port");
    let server = env.start_server(&[]);
    let no_json = http_request(
        &server.base,
        "POST",
        "/api/rpc",
        &[("Content-Type", "text/plain")],
        Some(br#"{"method":"webPoll","params":{"waitMs":0}}"#),
    );
    assert_eq!(no_json.status, 415, "{:?}", no_json.json());
    let authority = server
        .base
        .strip_prefix("http://")
        .expect("test server URL");
    let wrong_port = http_request(
        &server.base,
        "POST",
        "/api/rpc",
        &[
            ("Content-Type", "application/json"),
            (
                "Origin",
                &format!("http://{}:9", authority.split(':').next().unwrap()),
            ),
        ],
        Some(br#"{"method":"webPoll","params":{"waitMs":0}}"#),
    );
    assert_eq!(wrong_port.status, 403, "{:?}", wrong_port.json());
    let same_origin = http_request(
        &server.base,
        "POST",
        "/api/rpc",
        &[
            ("Content-Type", "application/json"),
            ("Origin", &format!("http://{authority}")),
        ],
        Some(br#"{"method":"webPoll","params":{"waitMs":0}}"#),
    );
    assert_eq!(same_origin.status, 200, "{:?}", same_origin.json());
}
/// `WEB-AUTH-04`: failed authentication attempts are rate limited, while a
/// valid token can still log in after the limiter trips.
#[test]
fn repeated_failed_auth_is_rate_limited_without_locking_out_valid_token() {
    let env = TestEnv::new("auth-rate-limit");
    let server = env.start_server(&["--token", "integration-secret"]);
    let mut saw_429 = false;
    for _ in 0..30 {
        let response = http_request(
            &server.base,
            "POST",
            "/api/login",
            &[("Content-Type", "application/json")],
            Some(br#"{"token":"wrong-token"}"#),
        );
        assert!(response.status == 403 || response.status == 429);
        if response.status == 429 {
            saw_429 = true;
            break;
        }
    }
    assert!(saw_429, "failed login attempts were never throttled");
    let ok = http_request(
        &server.base,
        "POST",
        "/api/login",
        &[("Content-Type", "application/json")],
        Some(br#"{"token":"integration-secret"}"#),
    );
    assert_eq!(ok.status, 200);
}
