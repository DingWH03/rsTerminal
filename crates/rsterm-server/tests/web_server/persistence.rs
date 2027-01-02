//! `WEB-PERSIST-*`: disk persistence across process restarts and single-writer
//! process locking.

use serde_json::json;

use crate::support::{TestEnv, connection_payload, rpc_ok};

/// `WEB-PERSIST-01`: preferences and catalog mutations written through RPC are
/// still visible after the server process is stopped and started again.
#[test]
fn catalog_and_prefs_survive_server_restart() {
    let env = TestEnv::new("restart");
    {
        let server = env.start_server(&[]);
        let bootstrap = rpc_ok(&server.base, "bootstrap", json!({}));
        let config_dir = bootstrap["configDir"].as_str().unwrap_or_default();
        assert!(
            config_dir.starts_with(&env.config_root_display()),
            "test server escaped isolated config dir: {config_dir}"
        );
        assert!(
            config_dir.ends_with("rsterminal-server"),
            "server must use the -server config directory suffix: {config_dir}"
        );
        assert_eq!(bootstrap["connections"], json!([]));

        let mut prefs = bootstrap["prefs"].clone();
        prefs["checkUpdates"] = json!(false);
        let saved_prefs = rpc_ok(&server.base, "savePrefs", json!({ "prefs": prefs }));
        assert_eq!(saved_prefs["ok"], json!(true));

        let first = rpc_ok(
            &server.base,
            "saveConnection",
            json!({ "data": connection_payload("web-conn", "First") }),
        );
        assert_eq!(first["ok"], json!(true), "{first}");
        let second = rpc_ok(
            &server.base,
            "saveConnection",
            json!({ "data": connection_payload("web-conn", "Second") }),
        );
        assert_eq!(second["ok"], json!(true), "{second}");
    }

    let restarted = env.start_server(&[]);
    let bootstrap = rpc_ok(&restarted.base, "bootstrap", json!({}));
    assert_eq!(bootstrap["prefs"]["checkUpdates"], json!(false));
    let connections = bootstrap["connections"].as_array().unwrap();
    assert_eq!(connections.len(), 1);
    assert_eq!(connections[0]["id"], json!("web-conn"));
    assert_eq!(connections[0]["name"], json!("Second"));
}

/// `WEB-PERSIST-02`: while one process owns the app database lock, a second
/// process can read persisted state but writes fail; the first writer remains
/// writable and its changes survive the next restart.
#[test]
fn second_server_is_read_only_while_writer_is_active() {
    let env = TestEnv::new("lock");
    let first = env.start_server(&[]);
    let saved = rpc_ok(
        &first.base,
        "saveConnection",
        json!({ "data": connection_payload("web-conn", "Writer Connection") }),
    );
    assert_eq!(saved["ok"], json!(true), "{saved}");

    {
        let read_only = env.start_server(&[]);
        let bootstrap = rpc_ok(&read_only.base, "bootstrap", json!({}));
        assert_eq!(
            bootstrap["connections"][0]["name"],
            json!("Writer Connection"),
            "second instance did not read persisted catalog"
        );

        let blocked = rpc_ok(
            &read_only.base,
            "saveConnection",
            json!({ "data": connection_payload("blocked-writer", "Blocked") }),
        );
        assert_eq!(blocked["ok"], json!(false), "{blocked}");
        assert!(
            blocked["message"]
                .as_str()
                .unwrap_or_default()
                .contains("already in use"),
            "unexpected lock error: {blocked}"
        );
    }

    let after_lock = rpc_ok(
        &first.base,
        "saveConnection",
        json!({ "data": connection_payload("after-lock", "After Lock") }),
    );
    assert_eq!(after_lock["ok"], json!(true), "{after_lock}");
    drop(first);

    let restarted = env.start_server(&[]);
    let bootstrap = rpc_ok(&restarted.base, "bootstrap", json!({}));
    let ids: Vec<&str> = bootstrap["connections"]
        .as_array()
        .unwrap()
        .iter()
        .filter_map(|conn| conn["id"].as_str())
        .collect();
    assert!(ids.contains(&"web-conn"), "{ids:?}");
    assert!(ids.contains(&"after-lock"), "{ids:?}");
    assert!(!ids.contains(&"blocked-writer"), "{ids:?}");
    assert_eq!(bootstrap["connections"].as_array().unwrap().len(), 2);
}
