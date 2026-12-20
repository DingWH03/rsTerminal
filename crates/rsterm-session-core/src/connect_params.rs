//! Map persist DTOs → connection-layer params at the app boundary.

use rsterm_connection::ssh_auth::ResolvedSshAuth;
use rsterm_connection::{
    BleConnectParams, LocalConnectParams, SerialConnectParams, SshConnectParams,
};
use rsterm_data::persist::types::{AuthUser, SavedConnection, SshKey};

pub fn local_params(conn: &SavedConnection) -> LocalConnectParams {
    LocalConnectParams {
        shell: conn.shell.clone(),
        working_dir: conn.working_dir.clone(),
        env_vars: conn.env_vars.clone(),
    }
}

pub fn ssh_params(conn: &SavedConnection) -> Result<SshConnectParams, String> {
    let host = conn
        .ssh_host
        .clone()
        .ok_or_else(|| "SSH host not configured".to_string())?;
    Ok(SshConnectParams {
        session_tag: conn.id.clone(),
        host,
        port: conn.ssh_port.unwrap_or(22),
        env_vars: conn.env_vars.clone(),
    })
}

pub fn ssh_auth(
    conn: &SavedConnection,
    auth_user: Option<&AuthUser>,
    ssh_key: Option<&SshKey>,
) -> ResolvedSshAuth {
    if let Some(user) = auth_user {
        let key = ssh_key.filter(|key| {
            user.ssh_key_id
                .as_deref()
                .is_some_and(|id| id == key.id.as_str())
        });
        ResolvedSshAuth {
            username: user.username.clone(),
            password: user.password.clone().filter(|p| !p.is_empty()),
            private_key_pem: key.map(|key| key.private_key.clone()),
            key_passphrase: key.and_then(|key| key.passphrase.clone()),
            allow_default_keys: false,
        }
    } else {
        ResolvedSshAuth::from_legacy(conn.ssh_user.as_deref(), conn.ssh_password.as_deref())
    }
}

pub fn serial_params(conn: &SavedConnection) -> Result<SerialConnectParams, String> {
    let port = conn
        .serial_port
        .clone()
        .ok_or_else(|| "Serial port not configured".to_string())?;
    Ok(SerialConnectParams {
        port,
        baud: conn.serial_baud.unwrap_or(115200),
    })
}

pub fn ble_params(conn: &SavedConnection) -> Result<BleConnectParams, String> {
    let device = conn
        .ble_device
        .clone()
        .ok_or_else(|| "BLE device not configured".to_string())?;
    Ok(BleConnectParams { device })
}

#[cfg(test)]
mod tests {
    use super::*;
    use rsterm_data::persist::types::{AuthUser, SavedConnection, SshKey};

    #[test]
    fn ssh_auth_supports_password_and_key_together() {
        let key = SshKey::new(
            "work",
            "ed25519",
            "ssh-ed25519 AAAA work",
            "PRIVATE",
            Some("pass"),
            true,
            "SHA256:test",
        );
        let user = AuthUser::new("alice", "alice", Some("pw"), Some(&key.id));
        let mut conn = SavedConnection::new_ssh("host", "example.com", 22, "ignored");
        conn.auth_user_id = Some(user.id.clone());

        let auth = ssh_auth(&conn, Some(&user), Some(&key));
        assert_eq!(auth.username, "alice");
        assert_eq!(auth.password.as_deref(), Some("pw"));
        assert_eq!(auth.private_key_pem.as_deref(), Some("PRIVATE"));
        assert_eq!(auth.key_passphrase.as_deref(), Some("pass"));
        assert!(!auth.allow_default_keys);

        let key_only = AuthUser::new("keyonly", "bob", Some(""), Some(&key.id));
        let auth = ssh_auth(&conn, Some(&key_only), Some(&key));
        assert!(auth.password.is_none());
        assert!(auth.private_key_pem.is_some());

        let password_only = AuthUser::new("pwonly", "carol", Some("secret"), None);
        let auth = ssh_auth(&conn, Some(&password_only), None);
        assert_eq!(auth.password.as_deref(), Some("secret"));
        assert!(auth.private_key_pem.is_none());
    }

    #[test]
    fn ssh_auth_ignores_key_that_does_not_match_user_reference() {
        let key = SshKey::new(
            "work",
            "ed25519",
            "ssh-ed25519 AAAA work",
            "PRIVATE",
            None,
            false,
            "SHA256:test",
        );
        let user = AuthUser::new("alice", "alice", Some("pw"), Some("other-id"));
        let conn = SavedConnection::new_ssh("host", "example.com", 22, "ignored");
        let auth = ssh_auth(&conn, Some(&user), Some(&key));
        assert!(auth.private_key_pem.is_none());
        assert_eq!(auth.password.as_deref(), Some("pw"));
    }
}
