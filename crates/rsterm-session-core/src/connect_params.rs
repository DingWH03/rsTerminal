//! Map persist DTOs → connection-layer params at the app boundary.

use rsterm_connection::ssh_auth::ResolvedSshAuth;
use rsterm_connection::ssh_config::{SshConfigHost, expand_identity_path, load_user_ssh_config};
use rsterm_connection::{
    BleConnectParams, JumpHostSpec, LocalConnectParams, PortForwardKind, PortForwardSpec,
    SerialConnectParams, SshConnectParams,
};
use rsterm_data::persist::types::{AuthUser, ConnectionType, SavedConnection, SshKey};

fn local_username() -> String {
    std::env::var("USER")
        .ok()
        .or_else(|| std::env::var("USERNAME").ok())
        .filter(|value| !value.trim().is_empty())
        .unwrap_or_else(|| "root".to_string())
}

pub fn local_params(conn: &SavedConnection) -> LocalConnectParams {
    LocalConnectParams {
        shell: conn.shell.clone(),
        working_dir: conn.working_dir.clone(),
        env_vars: conn.env_vars.clone(),
    }
}

fn parse_jump_endpoint(token: &str) -> Result<(Option<String>, String, u16), String> {
    let (user, host_port) = match token.rsplit_once('@') {
        Some((user, rest)) if !rest.is_empty() => (Some(user.to_string()), rest),
        _ => (None, token),
    };
    if host_port.is_empty() {
        return Err("ProxyJump host is empty".to_string());
    }
    if let Some(rest) = host_port.strip_prefix('[') {
        let Some(end) = rest.find(']') else {
            return Err(format!("Invalid ProxyJump endpoint: {token}"));
        };
        let host = rest[..end].to_string();
        let tail = &rest[end + 1..];
        let port = if tail.is_empty() {
            22
        } else if let Some(value) = tail.strip_prefix(':') {
            value
                .parse::<u16>()
                .map_err(|_| format!("Invalid ProxyJump port: {token}"))?
        } else {
            return Err(format!("Invalid ProxyJump endpoint: {token}"));
        };
        return Ok((user, host, port));
    }
    let (host, port) = match host_port.rsplit_once(':') {
        Some((host, port)) => {
            if host.contains(':') || port.is_empty() || !port.chars().all(|ch| ch.is_ascii_digit())
            {
                return Err(format!("Invalid ProxyJump endpoint: {token}"));
            }
            let port = port
                .parse::<u16>()
                .map_err(|_| format!("Invalid ProxyJump port: {token}"))?;
            (host.to_string(), port)
        }
        None => (host_port.to_string(), 22),
    };
    if host.is_empty() {
        return Err(format!("Invalid ProxyJump endpoint: {token}"));
    }
    Ok((user, host, port))
}

pub fn ssh_jump_hosts(
    conn: &SavedConnection,
    connections: &[SavedConnection],
    users: &[AuthUser],
    ssh_keys: &[SshKey],
) -> Result<Vec<JumpHostSpec>, String> {
    let config_hosts = match load_user_ssh_config() {
        Ok(hosts) => hosts,
        Err(error) => {
            log::warn!("failed to read ~/.ssh/config for ProxyJump: {error}");
            Vec::new()
        }
    };
    ssh_jump_hosts_with_config(conn, connections, users, ssh_keys, &config_hosts)
}

fn ssh_jump_hosts_with_config(
    conn: &SavedConnection,
    connections: &[SavedConnection],
    users: &[AuthUser],
    ssh_keys: &[SshKey],
    config_hosts: &[SshConfigHost],
) -> Result<Vec<JumpHostSpec>, String> {
    let Some(raw) = conn
        .proxy_jump
        .as_deref()
        .map(str::trim)
        .filter(|value| !value.is_empty())
    else {
        return Ok(Vec::new());
    };
    if raw.eq_ignore_ascii_case("none") {
        return Ok(Vec::new());
    }
    let mut jumps = Vec::new();
    for token in raw.split(',').map(str::trim).filter(|t| !t.is_empty()) {
        if token.eq_ignore_ascii_case("none") {
            return Ok(Vec::new());
        }
        if let Some(saved) = connections.iter().find(|candidate| {
            candidate.conn_type == ConnectionType::Ssh
                && (candidate.id == token || candidate.name == token)
        }) {
            if !conn.id.is_empty() && saved.id == conn.id {
                return Err("ProxyJump cannot reference the connection itself".to_string());
            }
            let host = saved
                .ssh_host
                .clone()
                .ok_or_else(|| format!("ProxyJump {token} has no host"))?;
            let user = saved
                .auth_user_id
                .as_ref()
                .and_then(|id| users.iter().find(|u| u.id == *id));
            let key = user
                .and_then(|u| u.ssh_key_id.as_ref())
                .and_then(|id| ssh_keys.iter().find(|key| key.id == *id));
            jumps.push(JumpHostSpec {
                host,
                port: saved.ssh_port.unwrap_or(22),
                auth: ssh_auth(saved, user, key),
            });
            continue;
        }
        if let Some(config) = config_hosts
            .iter()
            .find(|candidate| candidate.alias.eq_ignore_ascii_case(token))
        {
            let host = config
                .host_name
                .clone()
                .filter(|value| !value.trim().is_empty())
                .unwrap_or_else(|| token.to_string());
            let username = config
                .user
                .clone()
                .filter(|value| !value.trim().is_empty())
                .unwrap_or_else(local_username);
            let private_key_pem = config.identity_file.as_deref().and_then(|raw| {
                let path = expand_identity_path(raw);
                match std::fs::read_to_string(&path) {
                    Ok(pem) => Some(pem),
                    Err(error) => {
                        log::warn!(
                            "SSH config IdentityFile {} for ProxyJump {token} could not be read: {error}",
                            path.display()
                        );
                        None
                    }
                }
            });
            jumps.push(JumpHostSpec {
                host,
                port: config.port.unwrap_or(22),
                auth: ResolvedSshAuth {
                    username,
                    password: None,
                    allow_default_keys: private_key_pem.is_none(),
                    private_key_pem,
                    key_passphrase: None,
                    allow_env_passwords: false,
                },
            });
            continue;
        }
        let (user, host, port) = parse_jump_endpoint(token)?;
        jumps.push(JumpHostSpec {
            host,
            port,
            auth: ResolvedSshAuth {
                username: user
                    .filter(|value| !value.trim().is_empty())
                    .unwrap_or_else(local_username),
                password: None,
                private_key_pem: None,
                key_passphrase: None,
                // Bare hops may use the user's default keys/agent, but never
                // inherit the target connection's password, key or passphrase.
                allow_default_keys: true,
                allow_env_passwords: false,
            },
        });
    }
    Ok(jumps)
}

pub fn ssh_forwards(conn: &SavedConnection) -> Vec<PortForwardSpec> {
    conn.port_forwards
        .iter()
        .filter_map(|forward| {
            let kind = match forward.kind.trim().to_ascii_lowercase().as_str() {
                "local" => PortForwardKind::Local,
                "remote" => PortForwardKind::Remote,
                "dynamic" => PortForwardKind::Dynamic,
                _ => return None,
            };
            if forward.bind_port == 0 {
                return None;
            }
            if matches!(kind, PortForwardKind::Local | PortForwardKind::Remote)
                && (forward.target_host.trim().is_empty() || forward.target_port == 0)
            {
                return None;
            }
            Some(PortForwardSpec {
                kind,
                bind_host: if forward.bind_host.trim().is_empty() {
                    "127.0.0.1".to_string()
                } else {
                    forward.bind_host.trim().to_string()
                },
                bind_port: forward.bind_port,
                target_host: forward.target_host.trim().to_string(),
                target_port: forward.target_port,
            })
        })
        .collect()
}

pub fn ssh_params(
    conn: &SavedConnection,
    connections: &[SavedConnection],
    users: &[AuthUser],
    ssh_keys: &[SshKey],
) -> Result<SshConnectParams, String> {
    let host = conn
        .ssh_host
        .clone()
        .ok_or_else(|| "SSH host not configured".to_string())?;
    Ok(SshConnectParams {
        session_tag: conn.id.clone(),
        host,
        port: conn.ssh_port.unwrap_or(22),
        env_vars: conn.env_vars.clone(),
        jump_hosts: ssh_jump_hosts(conn, connections, users, ssh_keys)?,
        forwards: ssh_forwards(conn),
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
            allow_env_passwords: false,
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
        assert!(!auth.allow_env_passwords);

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
    fn resolves_proxy_jump_chain_and_forwards() {
        let mut bastion = SavedConnection::new_ssh("bastion", "bastion.example", 2200, "bob");
        bastion.ssh_password = Some("jump-secret".into());
        let mut target = SavedConnection::new_ssh("target", "target.example", 22, "root");
        target.ssh_password = Some("target-secret".into());
        target.proxy_jump = Some("bastion, ops@jump.example:2222".into());
        target.port_forwards = vec![
            rsterm_data::persist::types::SavedPortForward {
                kind: "local".into(),
                bind_host: "127.0.0.1".into(),
                bind_port: 8080,
                target_host: "localhost".into(),
                target_port: 80,
            },
            rsterm_data::persist::types::SavedPortForward {
                kind: "dynamic".into(),
                bind_host: String::new(),
                bind_port: 1080,
                target_host: String::new(),
                target_port: 0,
            },
            rsterm_data::persist::types::SavedPortForward {
                kind: "remote".into(),
                bind_host: String::new(),
                bind_port: 9000,
                target_host: String::new(),
                target_port: 0,
            },
        ];
        let connections = vec![bastion, target.clone()];
        let jumps = ssh_jump_hosts_with_config(&target, &connections, &[], &[], &[]).unwrap();
        assert_eq!(jumps.len(), 2);
        assert_eq!(jumps[0].host, "bastion.example");
        assert_eq!(jumps[0].port, 2200);
        assert_eq!(jumps[0].auth.username, "bob");
        assert_eq!(jumps[0].auth.password.as_deref(), Some("jump-secret"));
        assert_eq!(jumps[1].host, "jump.example");
        assert_eq!(jumps[1].port, 2222);
        assert_eq!(jumps[1].auth.username, "ops");
        assert_eq!(jumps[1].auth.password, None);
        assert_eq!(jumps[1].auth.private_key_pem, None);
        assert_eq!(jumps[1].auth.key_passphrase, None);
        assert!(jumps[1].auth.allow_default_keys);
        assert!(!jumps[1].auth.allow_env_passwords);

        let forwards = ssh_forwards(&target);
        assert_eq!(forwards.len(), 2);
        assert_eq!(forwards[0].kind, rsterm_connection::PortForwardKind::Local);
        assert_eq!(forwards[0].bind_port, 8080);
        assert_eq!(
            forwards[1].kind,
            rsterm_connection::PortForwardKind::Dynamic
        );
        assert_eq!(forwards[1].bind_host, "127.0.0.1");
    }

    #[test]
    fn rejects_malformed_proxy_jump_endpoint() {
        let mut target = SavedConnection::new_ssh("target", "target.example", 22, "root");
        target.proxy_jump = Some("user@host:notaport".into());
        assert!(ssh_jump_hosts_with_config(&target, &[], &[], &[], &[]).is_err());
    }

    #[test]
    fn proxy_jump_none_disables_chain() {
        let mut target = SavedConnection::new_ssh("target", "target.example", 22, "root");
        target.proxy_jump = Some("none".into());
        assert!(
            ssh_jump_hosts_with_config(&target, &[], &[], &[], &[])
                .unwrap()
                .is_empty()
        );
    }

    #[test]
    fn proxy_jump_config_alias_uses_its_own_config_and_not_target_auth() {
        let mut target = SavedConnection::new_ssh("target", "target.example", 22, "root");
        target.ssh_password = Some("target-secret".into());
        target.proxy_jump = Some("corp-jump".into());
        let root = std::env::temp_dir().join(format!(
            "rsterm-proxy-jump-config-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&root).unwrap();
        let key_path = root.join("id_test");
        std::fs::write(&key_path, "PRIVATE-KEY-MATERIAL").unwrap();
        let config = SshConfigHost {
            alias: "corp-jump".into(),
            host_name: Some("jump.internal".into()),
            user: Some("ops".into()),
            port: Some(2222),
            identity_file: Some(key_path.to_string_lossy().into_owned()),
            proxy_jump: None,
        };
        let jumps = ssh_jump_hosts_with_config(&target, &[], &[], &[], &[config]).unwrap();
        let _ = std::fs::remove_dir_all(&root);
        assert_eq!(jumps.len(), 1);
        let jump = &jumps[0];
        assert_eq!(jump.host, "jump.internal");
        assert_eq!(jump.port, 2222);
        assert_eq!(jump.auth.username, "ops");
        assert_eq!(jump.auth.password, None);
        assert_eq!(
            jump.auth.private_key_pem.as_deref(),
            Some("PRIVATE-KEY-MATERIAL")
        );
        assert_eq!(jump.auth.key_passphrase, None);
        assert!(!jump.auth.allow_default_keys);
        assert!(!jump.auth.allow_env_passwords);
    }

    #[test]
    fn rejects_self_referencing_proxy_jump() {
        let mut target = SavedConnection::new_ssh("target", "target.example", 22, "root");
        target.proxy_jump = Some(target.id.clone());
        let connections = vec![target.clone()];
        assert!(ssh_jump_hosts_with_config(&target, &connections, &[], &[], &[]).is_err());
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
