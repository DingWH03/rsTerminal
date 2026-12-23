//! Minimal OpenSSH `~/.ssh/config` parser used by connection import.
//!
//! Only concrete `Host` blocks are imported; wildcard/negated patterns are
//! treated as defaults and skipped. Options from global/default blocks are not
//! inherited, matching a conservative "import what is explicit" policy.

use std::path::PathBuf;

/// One resolved concrete host entry from an SSH config file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SshConfigHost {
    pub alias: String,
    pub host_name: Option<String>,
    pub user: Option<String>,
    pub port: Option<u16>,
    pub identity_file: Option<String>,
    pub proxy_jump: Option<String>,
}

#[derive(Default)]
struct RawHost {
    aliases: Vec<String>,
    host_name: Option<String>,
    user: Option<String>,
    port: Option<u16>,
    identity_file: Option<String>,
    proxy_jump: Option<String>,
}

impl RawHost {
    fn push_into(self, out: &mut Vec<SshConfigHost>) {
        for alias in self.aliases {
            if is_concrete_alias(&alias) {
                out.push(SshConfigHost {
                    alias: alias.clone(),
                    host_name: self.host_name.clone(),
                    user: self.user.clone(),
                    port: self.port,
                    identity_file: self.identity_file.clone(),
                    proxy_jump: self.proxy_jump.clone(),
                });
            }
        }
    }
}

fn is_concrete_alias(alias: &str) -> bool {
    !alias.is_empty() && !alias.starts_with('!') && !alias.contains('*') && !alias.contains('?')
}

fn parse_line(line: &str) -> Option<(String, String)> {
    let line = line.trim();
    if line.is_empty() || line.starts_with('#') {
        return None;
    }
    let mut parts = line.splitn(2, |c: char| c.is_whitespace() || c == '=');
    let key = parts.next()?.trim().to_ascii_lowercase();
    let value = parts.next()?.trim_start_matches([' ', '\t', '=']).trim();
    let value = value
        .split(" #")
        .next()
        .unwrap_or(value)
        .trim()
        .trim_matches('"')
        .trim_matches('\'');
    if key.is_empty() || value.is_empty() {
        return None;
    }
    Some((key, value.to_string()))
}

/// Parse the text of an OpenSSH config file.
pub fn parse_ssh_config(text: &str) -> Vec<SshConfigHost> {
    let mut out = Vec::new();
    let mut current: Option<RawHost> = None;
    for line in text.lines() {
        let Some((key, value)) = parse_line(line) else {
            continue;
        };
        if key == "host" {
            if let Some(previous) = current.take() {
                previous.push_into(&mut out);
            }
            current = Some(RawHost {
                aliases: value.split_whitespace().map(ToString::to_string).collect(),
                ..RawHost::default()
            });
            continue;
        }
        let Some(host) = current.as_mut() else {
            continue;
        };
        match key.as_str() {
            "hostname" => host.host_name = Some(value),
            "user" => host.user = Some(value),
            "port" => host.port = value.parse::<u16>().ok(),
            "identityfile" => host.identity_file = Some(value),
            "proxyjump" => host.proxy_jump = Some(value),
            _ => {}
        }
    }
    if let Some(previous) = current.take() {
        previous.push_into(&mut out);
    }
    out
}

/// Read and parse the current user's `~/.ssh/config`, returning an empty list
/// when the file does not exist.
pub fn load_user_ssh_config() -> Result<Vec<SshConfigHost>, String> {
    let Some(home) = crate::ssh_keys::ssh_home_dir() else {
        return Ok(Vec::new());
    };
    let path = home.join(".ssh").join("config");
    if !path.is_file() {
        return Ok(Vec::new());
    }
    let text = std::fs::read_to_string(&path)
        .map_err(|e| format!("Failed to read {}: {e}", path.display()))?;
    Ok(parse_ssh_config(&text))
}

/// Expand `~` and `%d` in an IdentityFile value against the user's home.
pub fn expand_identity_path(raw: &str) -> PathBuf {
    let expanded_percent = if let Some(home) = crate::ssh_keys::ssh_home_dir() {
        raw.replace("%d", &home.display().to_string())
    } else {
        raw.to_string()
    };
    if let Some(home) = crate::ssh_keys::ssh_home_dir() {
        if expanded_percent == "~" {
            return home;
        }
        if let Some(rest) = expanded_percent.strip_prefix("~/") {
            return home.join(rest);
        }
    }
    PathBuf::from(expanded_percent)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_concrete_hosts_and_skips_wildcards_and_comments() {
        let hosts = parse_ssh_config(
            r#"
# global comments
Host *
    User default

Host prod prod-alias
    HostName prod.example.com
    User deploy
    Port 2222
    IdentityFile ~/.ssh/id_ed25519
    ProxyJump bastion

Host !blocked *.internal
    HostName internal.example.com

Host db
    HostName=10.0.0.5
    User="postgres"
    Port=5432
"#,
        );
        assert_eq!(hosts.len(), 3);
        let prod = hosts.iter().find(|h| h.alias == "prod").unwrap();
        assert_eq!(prod.host_name.as_deref(), Some("prod.example.com"));
        assert_eq!(prod.user.as_deref(), Some("deploy"));
        assert_eq!(prod.port, Some(2222));
        assert_eq!(prod.identity_file.as_deref(), Some("~/.ssh/id_ed25519"));
        assert_eq!(prod.proxy_jump.as_deref(), Some("bastion"));
        let alias = hosts.iter().find(|h| h.alias == "prod-alias").unwrap();
        assert_eq!(alias.host_name.as_deref(), Some("prod.example.com"));
        let db = hosts.iter().find(|h| h.alias == "db").unwrap();
        assert_eq!(db.host_name.as_deref(), Some("10.0.0.5"));
        assert_eq!(db.user.as_deref(), Some("postgres"));
        assert_eq!(db.port, Some(5432));
        assert!(
            hosts
                .iter()
                .all(|h| h.alias != "*" && h.alias != "!blocked")
        );
    }

    #[test]
    fn expands_tilde_and_percent_d_identity_paths() {
        let home = crate::ssh_keys::ssh_home_dir();
        let tilde = expand_identity_path("~/.ssh/key");
        if let Some(home) = home {
            assert_eq!(tilde, home.join(".ssh/key"));
            assert_eq!(expand_identity_path("%d/.ssh/key"), home.join(".ssh/key"));
        }
        assert_eq!(expand_identity_path("/tmp/key"), PathBuf::from("/tmp/key"));
    }
}
