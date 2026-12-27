//! Process / host labels for terminal tab titles (local PTY foreground on Linux).

#[cfg(target_os = "linux")]
use std::fs;

/// `user@hostname` for the local machine.
pub fn local_user_at_host() -> String {
    format!("{}@{}", local_username(), local_hostname())
}

fn local_username() -> String {
    #[cfg(windows)]
    {
        return std::env::var("USERNAME")
            .or_else(|_| std::env::var("USER"))
            .unwrap_or_else(|_| "user".into());
    }
    #[cfg(not(windows))]
    {
        std::env::var("USER")
            .or_else(|_| std::env::var("LOGNAME"))
            .unwrap_or_else(|_| "user".into())
    }
}

pub fn ssh_user_at_host(user: &str, host: &str) -> String {
    format!("{user}@{host}")
}

/// Name of the foreground job in a local shell PTY, if any.
pub fn foreground_command(shell_pid: Option<u32>) -> Option<String> {
    let pid = shell_pid?;
    foreground_command_for_pid(pid)
}

/// PID of the foreground job in a local shell PTY (e.g. htop), if any.
#[cfg(target_os = "linux")]
pub fn foreground_process_pid(shell_pid: u32) -> Option<u32> {
    let children = read_proc_children(shell_pid)?;
    for &child in children.iter().rev() {
        if child == shell_pid {
            continue;
        }
        let args = read_cmdline(child)?;
        let short = format_cmdline(&args);
        if !short.is_empty() && !is_interactive_shell(&short) {
            return Some(child);
        }
    }
    None
}

#[cfg(not(target_os = "linux"))]
pub fn foreground_process_pid(_shell_pid: u32) -> Option<u32> {
    None
}

#[cfg(target_os = "linux")]
fn foreground_command_for_pid(shell_pid: u32) -> Option<String> {
    let pid = foreground_process_pid(shell_pid)?;
    let args = read_cmdline(pid)?;
    let short = format_cmdline(&args);
    if short.is_empty() { None } else { Some(short) }
}

#[cfg(not(target_os = "linux"))]
fn foreground_command_for_pid(_shell_pid: u32) -> Option<String> {
    None
}

#[cfg(target_os = "linux")]
fn read_proc_children(pid: u32) -> Option<Vec<u32>> {
    let path = format!("/proc/{pid}/task/{pid}/children");
    let s = fs::read_to_string(path).ok()?;
    let pids: Vec<u32> = s
        .split_whitespace()
        .filter_map(|x| x.parse().ok())
        .collect();
    if pids.is_empty() { None } else { Some(pids) }
}

#[cfg(target_os = "linux")]
fn read_cmdline(pid: u32) -> Option<Vec<String>> {
    let data = fs::read(format!("/proc/{pid}/cmdline")).ok()?;
    let args: Vec<String> = data
        .split(|&b| b == 0)
        .filter(|s| !s.is_empty())
        .map(|s| String::from_utf8_lossy(s).into_owned())
        .collect();
    if args.is_empty() { None } else { Some(args) }
}

fn format_cmdline(args: &[String]) -> String {
    let base = args[0].rsplit('/').next().unwrap_or(&args[0]);
    if args.len() <= 2 {
        args.iter()
            .map(|a| a.rsplit('/').next().unwrap_or(a.as_str()))
            .collect::<Vec<_>>()
            .join(" ")
    } else {
        format!("{base} …")
    }
}

fn is_interactive_shell(name: &str) -> bool {
    matches!(
        name,
        "sh" | "bash" | "zsh" | "fish" | "dash" | "ksh" | "tcsh" | "nu"
    ) || name.ends_with("/sh")
        || name.ends_with("/bash")
        || name.ends_with("/zsh")
        || name.ends_with("/fish")
}

#[cfg(unix)]
fn local_hostname() -> String {
    let mut buf = [0u8; 256];
    let rc = unsafe { libc::gethostname(buf.as_mut_ptr() as *mut _, buf.len()) };
    if rc != 0 {
        return "localhost".into();
    }
    let end = buf.iter().position(|&b| b == 0).unwrap_or(buf.len());
    let name = String::from_utf8_lossy(&buf[..end]).trim().to_string();
    if name.is_empty() {
        "localhost".into()
    } else {
        name
    }
}

#[cfg(windows)]
fn local_hostname() -> String {
    std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .unwrap_or_else(|_| "localhost".into())
}

#[cfg(all(not(unix), not(windows)))]
fn local_hostname() -> String {
    std::env::var("HOSTNAME").unwrap_or_else(|_| "localhost".into())
}

pub fn truncate_label(s: &str, max_chars: usize) -> String {
    let s = s.trim();
    if s.chars().count() <= max_chars {
        s.to_string()
    } else {
        format!(
            "{}…",
            s.chars()
                .take(max_chars.saturating_sub(1))
                .collect::<String>()
        )
    }
}

/// True when OSC title is just host info (idle shell), not a running program name.
pub fn title_is_idle_host(title: &str, user_at_host: &str) -> bool {
    let title = title.trim();
    if title.is_empty()
        || title == user_at_host
        || title.starts_with(&format!("{user_at_host}:"))
        || title.starts_with(&format!("{user_at_host} "))
    {
        return true;
    }
    // Remote shells often emit titles like `alice@remote-host: ~` or
    // `alice@remote-host:/path`. The remote hostname may differ from the
    // connection's configured host/alias, so recognize a strict user@host
    // pattern rather than accepting arbitrary text containing '@'.
    let prefix = title.split_whitespace().next().unwrap_or("");
    let Some((user, rest)) = prefix.split_once('@') else {
        return false;
    };
    if user.is_empty()
        || user.len() > 64
        || !user
            .chars()
            .all(|ch| ch.is_ascii_alphanumeric() || matches!(ch, '.' | '_' | '-'))
    {
        return false;
    }
    let host = if let Some(bracketed) = rest.strip_prefix('[') {
        let Some(end) = bracketed.find(']') else {
            return false;
        };
        let host = &bracketed[..end];
        let tail = &bracketed[end + 1..];
        if !tail.is_empty() && !tail.starts_with(':') {
            return false;
        }
        host
    } else {
        rest.split(':').next().unwrap_or("")
    };
    is_valid_idle_host(host)
}

fn is_valid_idle_host(host: &str) -> bool {
    if host.is_empty() || host.len() > 253 {
        return false;
    }
    if host.parse::<std::net::IpAddr>().is_ok() {
        return true;
    }
    host.split('.').all(|label| {
        !label.is_empty()
            && label.len() <= 63
            && !label.starts_with('-')
            && !label.ends_with('-')
            && label
                .chars()
                .all(|ch| ch.is_ascii_alphanumeric() || ch == '-')
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recognizes_remote_shell_host_titles_even_when_hostname_differs() {
        assert!(title_is_idle_host("alice@remote: ~", "bob@192.168.1.10"));
        assert!(title_is_idle_host(
            "alice@remote:/srv/app",
            "bob@192.168.1.10"
        ));
        assert!(title_is_idle_host("alice@remote: ~/projects", ""));
        assert!(title_is_idle_host("alice@remote", "bob@host"));
        assert!(title_is_idle_host("bob@host: ~", "bob@host"));
        assert!(!title_is_idle_host("vim main.rs", "bob@host"));
        assert!(!title_is_idle_host("htop", "bob@host"));
        assert!(!title_is_idle_host("tmux: alice@remote", "bob@host"));
        assert!(title_is_idle_host("alice@[2001:db8::1]: ~", "bob@host"));
        assert!(title_is_idle_host("alice@192.168.1.2: ~", "bob@host"));
        assert!(!title_is_idle_host("alice@remote/path", "bob@host"));
        assert!(!title_is_idle_host("alice@-bad: ~", "bob@host"));
        assert!(!title_is_idle_host("alice@bad!: ~", "bob@host"));
        assert!(!title_is_idle_host("alice@two..dots: ~", "bob@host"));
    }
}
