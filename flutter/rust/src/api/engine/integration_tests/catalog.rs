//! `ENGINE-CATALOG-*`: persisted catalog CRUD and secret preservation.

use super::super::*;
use super::{TempDir, test_engine};

/// `ENGINE-CATALOG-01`: connection/profile/user/command mutations update memory,
/// survive database reopen, and keep stored secrets when fields are omitted.
#[test]
fn catalog_mutations_persist_and_preserve_secrets_across_reopen() {
    let dir = TempDir::new("catalog");

    let connection_id;
    let profile_id = "profile-integration".to_string();
    let user_id = "user-integration".to_string();
    let command_id = "command-integration".to_string();

    {
        let engine = test_engine(dir.path());

        // Create an SSH connection with a stored password, then update its
        // metadata without sending the password again.
        let create = engine.save_connection(ConnectionData {
            id: "conn-integration".into(),
            name: "Initial".into(),
            conn_type: "ssh".into(),
            ssh_host: Some("example.invalid".into()),
            ssh_port: Some(2222),
            ssh_user: Some("alice".into()),
            ssh_password: Some("secret-password".into()),
            ..ConnectionData::default()
        });
        assert!(create.ok, "{:?}", create.message);
        connection_id = create.id.expect("connection id");

        let update = engine.save_connection(ConnectionData {
            id: connection_id.clone(),
            name: "Updated".into(),
            conn_type: "ssh".into(),
            ssh_host: Some("example.invalid".into()),
            ssh_port: Some(2222),
            ssh_user: Some("alice".into()),
            ..ConnectionData::default()
        });
        assert!(update.ok, "{:?}", update.message);
        let bootstrap = engine.bootstrap();
        let conn = bootstrap
            .connections
            .iter()
            .find(|c| c.id == connection_id)
            .expect("updated connection in bootstrap");
        assert_eq!(conn.name, "Updated");
        assert!(conn.has_ssh_password);
        assert!(conn.ssh_password.is_none());

        let saved_profile = engine.save_profile(ProfileData {
            id: profile_id.clone(),
            name: "Custom Profile".into(),
            ..ProfileData::default()
        });
        assert!(saved_profile.ok, "{:?}", saved_profile.message);
        let default = engine.set_default_profile(profile_id.clone());
        assert!(default.ok, "{:?}", default.message);

        let user = engine.save_user(UserData {
            id: user_id.clone(),
            name: "Alice".into(),
            username: "alice".into(),
            password: Some("user-secret".into()),
            ..UserData::default()
        });
        assert!(user.ok, "{:?}", user.message);
        let rename_user = engine.save_user(UserData {
            id: user_id.clone(),
            name: "Alice Renamed".into(),
            username: "alice".into(),
            ..UserData::default()
        });
        assert!(rename_user.ok, "{:?}", rename_user.message);
        assert!(engine.bootstrap().users[0].has_password);

        let command = engine.save_command(CommandData {
            id: command_id.clone(),
            name: "List".into(),
            command: "ls -la".into(),
            sort_order: 3,
            ..CommandData::default()
        });
        assert!(command.ok, "{:?}", command.message);

        let temporary_command = engine.save_command(CommandData {
            id: "command-delete-me".into(),
            name: "Temporary".into(),
            command: "true".into(),
            ..CommandData::default()
        });
        assert!(temporary_command.ok, "{:?}", temporary_command.message);
        let deleted = engine.delete_command("command-delete-me".into());
        assert!(deleted.ok, "{:?}", deleted.message);
        assert!(
            engine
                .bootstrap()
                .commands
                .iter()
                .all(|c| c.id != "command-delete-me")
        );
    }

    let persist = Persist::open_in_dir(dir.path());
    assert!(
        persist.startup_error().is_none(),
        "{:?}",
        persist.startup_error()
    );
    let connections = persist.list_connections();
    let conn = connections
        .iter()
        .find(|c| c.id == connection_id)
        .expect("connection persisted");
    assert_eq!(conn.name, "Updated");
    assert_eq!(conn.ssh_password.as_deref(), Some("secret-password"));

    let profiles = persist.list_profiles();
    let profile = profiles
        .iter()
        .find(|p| p.id == profile_id)
        .expect("profile persisted");
    assert!(profile.is_default);

    let users = persist.list_auth_users();
    let user = users
        .iter()
        .find(|u| u.id == user_id)
        .expect("user persisted");
    assert_eq!(user.name, "Alice Renamed");
    assert_eq!(user.password.as_deref(), Some("user-secret"));

    let commands = persist.list_commands();
    assert!(commands.iter().any(|c| c.id == command_id));
    assert!(commands.iter().all(|c| c.id != "command-delete-me"));
}

/// `ENGINE-CATALOG-02`: connection names are optional and stay empty on disk.
#[test]
fn unnamed_connection_persists_without_a_name() {
    let dir = TempDir::new("catalog-unnamed");
    {
        let engine = test_engine(dir.path());
        let saved = engine.save_connection(ConnectionData {
            id: "conn-unnamed".into(),
            name: String::new(),
            conn_type: "ssh".into(),
            ssh_host: Some("example.invalid".into()),
            ssh_user: Some("alice".into()),
            ..ConnectionData::default()
        });
        assert!(saved.ok, "{:?}", saved.message);
        let bootstrap = engine.bootstrap();
        let conn = bootstrap
            .connections
            .iter()
            .find(|c| c.id == "conn-unnamed")
            .expect("unnamed connection in bootstrap");
        assert!(conn.name.is_empty());
    }
    let persist = Persist::open_in_dir(dir.path());
    let connections = persist.list_connections();
    let conn = connections
        .iter()
        .find(|c| c.id == "conn-unnamed")
        .expect("unnamed connection persisted");
    assert!(conn.name.is_empty());
}
