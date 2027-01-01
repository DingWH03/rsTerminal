//! Shell integration hooks for OSC 7 (cwd) and OSC 133 (semantic prompts).
//!
//! Shell-specific startup scripts and launch plans live in submodules so local
//! PTYs and SSH sessions share the same detection and bootstrap strategy.

mod bash;
mod cmd;
mod fish;
mod nu;
mod posix;
mod powershell;
mod runtime;
mod tcsh;
mod tmux;
mod xonsh;
mod zsh;

use std::path::{Path, PathBuf};

/// Supported shell families for automatic OSC 7 / OSC 133 integration.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShellKind {
    Bash,
    Zsh,
    Fish,
    PowerShell,
    Cmd,
    /// POSIX sh / dash / ksh family (prompt-only integration).
    Posix,
    Tcsh,
    Xonsh,
    Nu,
    Other,
}

impl ShellKind {
    pub fn detect(shell: &str) -> Self {
        let base = shell
            .rsplit(['/', '\\'])
            .next()
            .unwrap_or(shell)
            .trim_start_matches('-')
            .to_ascii_lowercase();
        let base = base.strip_suffix(".exe").unwrap_or(&base);
        if base == "bash" || base.ends_with("-bash") {
            Self::Bash
        } else if base == "zsh" || base.ends_with("-zsh") {
            Self::Zsh
        } else if base == "fish" || base.ends_with("-fish") {
            Self::Fish
        } else if base == "powershell" || base == "pwsh" {
            Self::PowerShell
        } else if base == "cmd" {
            Self::Cmd
        } else if matches!(
            base,
            "sh" | "dash" | "ash" | "ksh" | "ksh93" | "mksh" | "mirbsdksh"
        ) {
            Self::Posix
        } else if base == "tcsh" || base == "csh" {
            Self::Tcsh
        } else if base == "xonsh" {
            Self::Xonsh
        } else if base == "nu" || base == "nushell" {
            Self::Nu
        } else {
            Self::Other
        }
    }
}

/// Local PTY launch additions produced by a shell integration plan.
#[derive(Debug, Default)]
pub struct LocalLaunch {
    pub args: Vec<String>,
    pub env: Vec<(&'static str, String)>,
    pub cleanup_paths: Vec<PathBuf>,
}

/// One file to upload for an SSH shell integration plan.
#[derive(Debug)]
pub struct RemoteFile {
    pub path: String,
    pub content: String,
}

/// SSH shell integration files and the remote command that starts the shell.
#[derive(Debug)]
pub struct RemoteLaunch {
    pub dir: String,
    pub files: Vec<RemoteFile>,
    pub shell_exec: String,
}

fn next_temp_seq() -> u64 {
    use std::sync::atomic::{AtomicU64, Ordering};
    static NEXT_TMP: AtomicU64 = AtomicU64::new(1);
    let counter = NEXT_TMP.fetch_add(1, Ordering::Relaxed);
    let random = uuid::Uuid::new_v4().as_u128() as u64;
    random ^ counter.rotate_left(17)
}

/// Build and materialize the local integration plan for `shell_path`.
///
/// Returns `None` for unsupported shells or when temporary files cannot be
/// created so callers can fall back to a plain login shell.
pub fn prepare_local(
    shell_path: &str,
    original_zdotdir: Option<&str>,
    home: &str,
    original_env_file: Option<&str>,
    user_nu_config: Option<&str>,
) -> Option<LocalLaunch> {
    let seq = next_temp_seq();
    let kind = ShellKind::detect(shell_path);
    let tmux_default = if cfg!(unix)
        && matches!(
            kind,
            ShellKind::Bash
                | ShellKind::Zsh
                | ShellKind::Fish
                | ShellKind::Posix
                | ShellKind::Xonsh
        ) {
        Some(runtime::ensure_local_tmux_entry(kind, shell_path)?)
    } else {
        None
    };
    match kind {
        ShellKind::Bash if cfg!(unix) => {
            bash::prepare_local(seq, shell_path, tmux_default.as_deref())
        }
        ShellKind::Zsh if cfg!(unix) => zsh::prepare_local(
            seq,
            shell_path,
            original_zdotdir,
            home,
            tmux_default.as_deref(),
        ),
        ShellKind::Fish if cfg!(unix) => {
            fish::prepare_local(seq, shell_path, tmux_default.as_deref())
        }
        ShellKind::Posix if cfg!(all(unix, not(target_os = "android"))) => {
            posix::prepare_local(seq, shell_path, original_env_file, tmux_default.as_deref())
        }
        ShellKind::Tcsh if cfg!(unix) => tcsh::prepare_local(seq, home),
        ShellKind::Xonsh if cfg!(unix) => {
            xonsh::prepare_local(seq, shell_path, tmux_default.as_deref())
        }
        ShellKind::Nu if cfg!(unix) => nu::prepare_local(seq, user_nu_config),
        ShellKind::PowerShell => powershell::prepare_local(seq),
        ShellKind::Cmd => cmd::prepare_local(),
        _ => None,
    }
}

/// Build the remote upload files and launch command for `shell_path`.
///
/// Returns `None` for unsupported shells so the caller can start the remote
/// login shell without custom integration.
/// Launch command for a remote Windows OpenSSH server. Uses PowerShell with
/// an encoded startup script when available, otherwise a best-effort cmd PROMPT.
pub fn remote_windows_command(powershell: Option<&str>) -> String {
    if let Some(executable) = powershell
        && !executable.is_empty()
        && executable
            .chars()
            .all(|ch| ch.is_ascii_alphanumeric() || matches!(ch, '.' | '-' | '_'))
    {
        return powershell::remote_command(executable);
    }
    "cmd.exe /k prompt $E]7;file:///$P$E\\$E]133;A$E\\$P$G$E]133;B$E\\".to_string()
}

pub fn prepare_remote(shell_path: &str, token: &str) -> Option<RemoteLaunch> {
    prepare_remote_with_tmux(shell_path, token, None)
}

pub fn prepare_remote_with_tmux(
    shell_path: &str,
    token: &str,
    tmux_default: Option<&str>,
) -> Option<RemoteLaunch> {
    match ShellKind::detect(shell_path) {
        ShellKind::Bash => Some(bash::prepare_remote(shell_path, token, tmux_default)),
        ShellKind::Zsh => Some(zsh::prepare_remote(shell_path, token, tmux_default)),
        ShellKind::Fish => Some(fish::prepare_remote(shell_path, token, tmux_default)),
        ShellKind::Posix => Some(posix::prepare_remote(shell_path, token, tmux_default)),
        ShellKind::Tcsh => Some(tcsh::prepare_remote(shell_path, token)),
        ShellKind::Xonsh => Some(xonsh::prepare_remote(shell_path, token, tmux_default)),
        ShellKind::Nu => Some(nu::prepare_remote(shell_path, token)),
        // Remote Windows OpenSSH shell integration is not injected until a
        // reliable cross-shell detection/bootstrap path is available.
        _ => None,
    }
}

/// Stable tmux helper files to upload for a remote user runtime base path.
pub(crate) struct RemoteTmuxRuntime {
    pub files: Vec<RemoteFile>,
    pub entry_command: String,
}

pub(crate) fn prepare_remote_tmux(
    shell_path: &str,
    runtime_base: &str,
) -> Option<RemoteTmuxRuntime> {
    let kind = ShellKind::detect(shell_path);
    if !matches!(
        kind,
        ShellKind::Bash | ShellKind::Zsh | ShellKind::Fish | ShellKind::Posix | ShellKind::Xonsh
    ) {
        return None;
    }
    let bundle = runtime::prepare_remote_tmux(kind, shell_path, runtime_base)?;
    Some(RemoteTmuxRuntime {
        entry_command: tmux::run_script_with_fallback(&bundle.entry, shell_path),
        files: bundle.files,
    })
}

pub(crate) fn remote_runtime_base_command() -> &'static str {
    runtime::remote_runtime_base_command()
}

pub(crate) fn validate_remote_runtime_base(base: &str) -> Option<&str> {
    runtime::validate_runtime_base(base)
}

pub(crate) fn runtime_version_dir_name() -> String {
    format!("v{}", runtime::RUNTIME_PROTOCOL_VERSION)
}

pub(super) fn base64_encode(bytes: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let b0 = u32::from(chunk[0]);
        let b1 = u32::from(*chunk.get(1).unwrap_or(&0));
        let b2 = u32::from(*chunk.get(2).unwrap_or(&0));
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(TABLE[((n >> 18) & 0x3F) as usize] as char);
        out.push(TABLE[((n >> 12) & 0x3F) as usize] as char);
        out.push(if chunk.len() > 1 {
            TABLE[((n >> 6) & 0x3F) as usize] as char
        } else {
            '='
        });
        out.push(if chunk.len() > 2 {
            TABLE[(n & 0x3F) as usize] as char
        } else {
            '='
        });
    }
    out
}

pub(super) fn posix_quote(value: &str) -> String {
    format!("'{}'", value.replace('\'', "'\\''"))
}

pub(super) fn powershell_quote(value: &str) -> String {
    format!("'{}'", value.replace('\'', "''"))
}

pub(super) fn fish_quote(value: &str) -> String {
    format!("'{}'", value.replace('\\', "\\\\").replace('\'', "\\'"))
}

pub(super) fn write_private_file(path: &Path, content: &str) -> std::io::Result<()> {
    use std::io::Write;
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(path)?;
    file.write_all(content.as_bytes())?;
    file.sync_all().ok();
    Ok(())
}

pub(super) fn create_private_dir(path: &Path) -> std::io::Result<()> {
    let mut builder = std::fs::DirBuilder::new();
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt;
        builder.mode(0o700);
    }
    builder.create(path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_supported_shells_by_basename() {
        assert_eq!(ShellKind::detect("/bin/bash"), ShellKind::Bash);
        assert_eq!(ShellKind::detect("/usr/bin/zsh"), ShellKind::Zsh);
        assert_eq!(ShellKind::detect("/usr/bin/fish"), ShellKind::Fish);
        assert_eq!(ShellKind::detect("fish"), ShellKind::Fish);
        assert_eq!(ShellKind::detect("-fish"), ShellKind::Fish);
        assert_eq!(
            ShellKind::detect(r"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"),
            ShellKind::PowerShell
        );
        assert_eq!(ShellKind::detect("pwsh.exe"), ShellKind::PowerShell);
        assert_eq!(
            ShellKind::detect(r"C:\Windows\System32\cmd.exe"),
            ShellKind::Cmd
        );
        assert_eq!(ShellKind::detect("/bin/sh"), ShellKind::Posix);
        assert_eq!(ShellKind::detect("/usr/bin/dash"), ShellKind::Posix);
        assert_eq!(ShellKind::detect("/bin/ksh"), ShellKind::Posix);
        assert_eq!(ShellKind::detect("/bin/tcsh"), ShellKind::Tcsh);
        assert_eq!(ShellKind::detect("/bin/csh"), ShellKind::Tcsh);
        assert_eq!(ShellKind::detect("/usr/bin/xonsh"), ShellKind::Xonsh);
        assert_eq!(ShellKind::detect("/usr/bin/nu"), ShellKind::Nu);
        assert_eq!(ShellKind::detect("/usr/bin/tclsh"), ShellKind::Other);
    }

    #[test]
    fn bash_plan_contains_rcfile_and_startup_hooks() {
        let plan = prepare_remote("/bin/bash", "tok").expect("bash plan");
        assert!(plan.dir.ends_with("/rsterm-integration-tok"));
        assert_eq!(plan.files.len(), 1);
        assert!(plan.files[0].path.ends_with("/bashrc"));
        assert!(plan.files[0].content.contains("$HOME/.bash_profile"));
        assert!(plan.files[0].content.contains("__rs_osc133_ps0"));
        assert!(plan.shell_exec.contains("--rcfile"));
    }

    #[test]
    fn zsh_plan_preserves_zdotdir_for_children() {
        let plan = prepare_remote("/usr/bin/zsh", "tok").expect("zsh plan");
        assert_eq!(plan.files.len(), 3);
        assert!(plan.files.iter().any(|f| f.path.ends_with("/.zshrc")));
        let env_file = plan
            .files
            .iter()
            .find(|f| f.path.ends_with("/.zshenv"))
            .expect("zshenv");
        assert!(env_file.content.contains("unset _RSTERM_USER_ZDOTDIR"));
        assert!(
            env_file
                .content
                .contains("ZDOTDIR='/tmp/rsterm-integration-tok'")
        );
        assert!(plan.shell_exec.contains("_RSTERM_USER_ZDOTDIR"));
    }

    #[test]
    fn fish_plan_uploads_hooks_and_launches_with_init_command() {
        let plan = prepare_remote("/usr/bin/fish", "tok").expect("fish plan");
        assert_eq!(plan.files.len(), 1);
        assert!(plan.files[0].path.ends_with("/integration.fish"));
        assert!(plan.files[0].content.contains("fish_preexec"));
        assert!(plan.files[0].content.contains("fish_prompt"));
        assert!(plan.files[0].content.contains("133;C"));
        assert!(plan.files[0].content.contains("133;D"));
        assert!(plan.files[0].content.contains("]7;file://"));
        assert!(plan.shell_exec.contains("-l -C"));
        assert!(plan.shell_exec.contains("source"));
        assert!(!plan.files[0].content.contains("ZDOTDIR"));
    }

    #[test]
    fn remote_tmux_runtime_uses_versioned_private_paths_and_short_entry() {
        for (kind_shell, dir_slug) in [
            ("/bin/bash", "bash"),
            ("/usr/bin/zsh", "zsh"),
            ("/usr/bin/fish", "fish"),
            ("/bin/dash", "posix"),
            ("/usr/bin/xonsh", "xonsh"),
        ] {
            let runtime = prepare_remote_tmux(kind_shell, "/run/user/1000/rsterm")
                .unwrap_or_else(|| panic!("tmux runtime for {kind_shell}"));
            assert!(runtime.entry_command.starts_with("/bin/sh -c '"));
            assert!(
                runtime
                    .entry_command
                    .contains("/shell-integration/v1/tmux/")
            );
            assert!(
                runtime
                    .files
                    .iter()
                    .any(|file| file.path.ends_with("/entry.sh"))
            );
            for file in &runtime.files {
                assert!(
                    file.path.starts_with(&format!(
                        "/run/user/1000/rsterm/shell-integration/v1/tmux/{dir_slug}/"
                    )),
                    "unexpected runtime path: {}",
                    file.path
                );
                assert!(!file.path.contains("/tmp/rsterm-integration-"));
            }
            let hook = runtime
                .files
                .iter()
                .find(|file| file.content.contains("default-command"))
                .expect("hook file");
            assert!(
                hook.content
                    .contains("/run/user/1000/rsterm/shell-integration/v1/tmux/")
                    && hook.content.contains("entry.sh"),
                "hook should call the stable entry: {}",
                hook.content
            );
        }
        assert!(prepare_remote_tmux("/bin/tcsh", "/tmp/rsterm-1000").is_none());
    }

    #[test]
    fn remote_plan_prefers_stable_tmux_entry_over_session_path() {
        let stable = "/bin/sh -c 'if [ -r \"$1\" ]; then exec /bin/sh \"$1\"; else exec \"$2\" -l; fi' sh '/run/user/1000/rsterm/shell-integration/v1/tmux/bash/k/entry.sh' '/bin/bash'";
        let stable_plan =
            prepare_remote_with_tmux("/bin/bash", "tok", Some(stable)).expect("bash plan");
        let content = &stable_plan.files[0].content;
        assert!(content.contains("set-option -g default-command"));
        assert!(content.contains("/run/user/1000/rsterm/shell-integration/v1/tmux/bash/"));
        assert!(content.contains("entry.sh"));
        let fallback = prepare_remote("/bin/bash", "tok").expect("fallback plan");
        assert!(
            fallback.files[0]
                .content
                .contains("/tmp/rsterm-integration-tok/bashrc")
        );
    }

    #[test]
    fn windows_local_plans_cover_powershell_and_cmd() {
        let ps = prepare_local("powershell.exe", None, "", None, None).expect("powershell plan");
        assert!(ps.args.iter().any(|arg| arg == "-NoExit"));
        assert!(ps.args.iter().any(|arg| arg.contains(".ps1")));
        assert_eq!(ps.cleanup_paths.len(), 1);
        let cmd = prepare_local("cmd.exe", None, "", None, None).expect("cmd plan");
        let (_, prompt) = cmd
            .env
            .iter()
            .find(|(key, _)| *key == "PROMPT")
            .expect("cmd prompt");
        assert!(prompt.contains("$E]7;file:///$P$E\\"));
        assert!(prompt.contains("$E]133;A$E\\"));
        assert!(prompt.contains("$E]133;B$E\\"));
        for path in ps.cleanup_paths {
            let _ = std::fs::remove_file(path);
        }
    }

    #[test]
    fn local_fish_plan_uses_init_command_and_cleanup_path() {
        let plan = prepare_local("/usr/bin/fish", None, "/tmp", None, None).expect("fish local");
        assert!(plan.env.is_empty());
        assert!(plan.args.iter().any(|arg| arg == "-C"));
        assert!(plan.args.iter().any(|arg| arg.contains("source ")));
        assert_eq!(plan.cleanup_paths.len(), 1);
        for path in &plan.cleanup_paths {
            let _ = std::fs::remove_file(path);
            let _ = std::fs::remove_dir_all(path);
        }
    }

    #[test]
    fn remote_windows_command_uses_powershell_or_cmd_prompt() {
        let ps = remote_windows_command(Some("powershell.exe"));
        assert!(ps.starts_with("powershell.exe "));
        assert!(ps.contains("-EncodedCommand "));
        let cmd = remote_windows_command(None);
        assert!(cmd.starts_with("cmd.exe /k prompt "));
        assert!(cmd.contains("133;A"));
        assert!(cmd.contains("133;B"));
    }

    #[test]
    fn posix_sh_plan_uses_env_startup_and_prompt_markers() {
        let plan = prepare_remote("/bin/dash", "tok").expect("posix plan");
        assert_eq!(plan.files.len(), 1);
        assert!(plan.files[0].path.ends_with("/shrc"));
        let content = &plan.files[0].content;
        assert!(content.contains("__rs_osc133_pre"));
        assert!(content.contains("133;D;"));
        assert!(content.contains("]7;file://"));
        assert!(content.contains("133;A"));
        assert!(content.contains("133;B"));
        assert!(content.contains("_RSTERM_USER_ENV"));
        assert!(plan.shell_exec.contains("ENV="));
        assert!(plan.shell_exec.contains("/bin/dash"));
        let local = prepare_local("/usr/bin/dash", None, "/tmp", Some("/tmp/user-env"), None)
            .expect("posix local");
        assert!(local.env.iter().any(|(k, _)| *k == "ENV"));
        assert!(
            local
                .env
                .iter()
                .any(|(k, v)| *k == "_RSTERM_USER_ENV" && v == "/tmp/user-env")
        );
        assert!(
            local
                .env
                .iter()
                .any(|(k, v)| *k == "_RSTERM_USER_ENV_SET" && v == "1")
        );
        for path in &local.cleanup_paths {
            let _ = std::fs::remove_file(path);
        }
    }
}
