//! Shell integration hooks for OSC 7 (cwd) and OSC 133 (semantic prompts).
//!
//! Shell-specific startup scripts and launch plans live in submodules so local
//! PTYs and SSH sessions share the same detection and bootstrap strategy.

mod bash;
mod fish;
mod zsh;

use std::path::{Path, PathBuf};

/// Supported shell families for automatic OSC 7 / OSC 133 integration.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShellKind {
    Bash,
    Zsh,
    Fish,
    Other,
}

impl ShellKind {
    pub fn detect(shell: &str) -> Self {
        let base = Path::new(shell)
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or(shell)
            .trim_start_matches('-')
            .to_ascii_lowercase();
        if base == "bash" || base.ends_with("-bash") {
            Self::Bash
        } else if base == "zsh" || base.ends_with("-zsh") {
            Self::Zsh
        } else if base == "fish" || base.ends_with("-fish") {
            Self::Fish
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
    NEXT_TMP.fetch_add(1, Ordering::Relaxed)
}

/// Build and materialize the local integration plan for `shell_path`.
///
/// Returns `None` for unsupported shells or when temporary files cannot be
/// created so callers can fall back to a plain login shell.
pub fn prepare_local(
    shell_path: &str,
    original_zdotdir: Option<&str>,
    home: &str,
) -> Option<LocalLaunch> {
    let seq = next_temp_seq();
    match ShellKind::detect(shell_path) {
        ShellKind::Bash => bash::prepare_local(seq),
        ShellKind::Zsh => zsh::prepare_local(seq, original_zdotdir, home),
        ShellKind::Fish => fish::prepare_local(seq),
        ShellKind::Other => None,
    }
}

/// Build the remote upload files and launch command for `shell_path`.
///
/// Returns `None` for unsupported shells so the caller can start the remote
/// login shell without custom integration.
pub fn prepare_remote(shell_path: &str, token: &str) -> Option<RemoteLaunch> {
    match ShellKind::detect(shell_path) {
        ShellKind::Bash => Some(bash::prepare_remote(shell_path, token)),
        ShellKind::Zsh => Some(zsh::prepare_remote(shell_path, token)),
        ShellKind::Fish => Some(fish::prepare_remote(shell_path, token)),
        ShellKind::Other => None,
    }
}

pub(super) fn posix_quote(value: &str) -> String {
    format!("'{}'", value.replace('\'', "'\\''"))
}

pub(super) fn fish_quote(value: &str) -> String {
    format!("'{}'", value.replace('\\', "\\\\").replace('\'', "\\'"))
}

pub(super) fn write_private_file(path: &Path, content: &str) -> std::io::Result<()> {
    std::fs::write(path, content)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
    }
    Ok(())
}

pub(super) fn create_private_dir(path: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(path)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o700))?;
    }
    Ok(())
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
        assert_eq!(ShellKind::detect("/bin/sh"), ShellKind::Other);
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
    fn local_fish_plan_uses_init_command_and_cleanup_path() {
        let plan = prepare_local("/usr/bin/fish", None, "/tmp").expect("fish local");
        assert!(plan.env.is_empty());
        assert!(plan.args.iter().any(|arg| arg == "-C"));
        assert!(plan.args.iter().any(|arg| arg.contains("source ")));
        assert_eq!(plan.cleanup_paths.len(), 1);
        for path in &plan.cleanup_paths {
            let _ = std::fs::remove_file(path);
            let _ = std::fs::remove_dir_all(path);
        }
    }
}
