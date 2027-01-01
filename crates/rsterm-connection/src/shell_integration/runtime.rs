//! Versioned, private runtime helper files for persistent tmux integration.
//!
//! Session startup files can be per-connection temp files, but tmux servers may
//! outlive a session and start new panes from `default-command` later. Those
//! panes reference a stable, per-user helper directory instead of a session
//! path. Helpers are private (0700 directories / 0600 files), content-addressed
//! by protocol revision + shell path, and never modify user dotfiles.

use std::path::{Path, PathBuf};

use super::{RemoteFile, ShellKind};

/// Bump when generated helper scripts/file layouts change incompatibly.
pub(crate) const RUNTIME_PROTOCOL_VERSION: &str = "1";

fn fnv1a_hex(bytes: &[u8]) -> String {
    let mut hash = 0xcbf2_9ce4_8422_2325u64;
    for byte in bytes {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    format!("{hash:016x}")
}

fn key_slug(kind: ShellKind) -> &'static str {
    match kind {
        ShellKind::Bash => "bash",
        ShellKind::Zsh => "zsh",
        ShellKind::Fish => "fish",
        ShellKind::Posix => "posix",
        ShellKind::Xonsh => "xonsh",
        ShellKind::Tcsh => "tcsh",
        ShellKind::Nu => "nu",
        ShellKind::PowerShell => "powershell",
        ShellKind::Cmd => "cmd",
        ShellKind::Other => "other",
    }
}

/// Remote shell command that prints the per-user runtime base path. It never
/// creates files; the SFTP uploader creates private directories below it.
pub(crate) fn remote_runtime_base_command() -> &'static str {
    r#"/bin/sh -c 'if [ -n "${XDG_RUNTIME_DIR:-}" ]; then printf "%s/rsterm" "$XDG_RUNTIME_DIR"; else printf "%s/rsterm-%s" "${TMPDIR:-/tmp}" "$(id -u)"; fi'"#
}

pub(crate) fn validate_runtime_base(base: &str) -> Option<&str> {
    let base = base.trim();
    if base.is_empty()
        || base.len() > 300
        || !base.starts_with('/')
        || base
            .chars()
            .any(|ch| ch.is_control() || ch == '\0' || ch == '\n' || ch == '\r')
        || base.split('/').any(|part| part == "..")
    {
        return None;
    }
    Some(base.trim_end_matches('/'))
}

pub(crate) fn helper_key(kind: ShellKind, shell_path: &str) -> String {
    let mut bytes = Vec::new();
    bytes.extend_from_slice(RUNTIME_PROTOCOL_VERSION.as_bytes());
    bytes.push(0);
    bytes.extend_from_slice(key_slug(kind).as_bytes());
    bytes.push(0);
    bytes.extend_from_slice(shell_path.as_bytes());
    fnv1a_hex(&bytes)
}

pub(crate) struct StableTmxBundle {
    pub dir: String,
    pub entry: String,
    pub files: Vec<RemoteFile>,
}

fn stable_files(
    kind: ShellKind,
    shell_path: &str,
    dir: &str,
    entry_path: &str,
) -> Option<Vec<(String, String)>> {
    match kind {
        ShellKind::Bash => Some(super::bash::stable_tmux_files(shell_path, dir, entry_path)),
        ShellKind::Zsh => Some(super::zsh::stable_tmux_files(shell_path, dir, entry_path)),
        ShellKind::Fish => Some(super::fish::stable_tmux_files(shell_path, dir, entry_path)),
        ShellKind::Posix => Some(super::posix::stable_tmux_files(shell_path, dir, entry_path)),
        ShellKind::Xonsh => Some(super::xonsh::stable_tmux_files(shell_path, dir, entry_path)),
        _ => None,
    }
}

fn build_bundle_at(
    kind: ShellKind,
    shell_path: &str,
    runtime_base: &str,
) -> Option<StableTmxBundle> {
    let base = validate_runtime_base(runtime_base)?;
    let version = format!("v{RUNTIME_PROTOCOL_VERSION}");
    let key = helper_key(kind, shell_path);
    let dir = format!(
        "{base}/shell-integration/{version}/tmux/{}/{}",
        key_slug(kind),
        key
    );
    let entry_path = format!("{dir}/entry.sh");
    let files = stable_files(kind, shell_path, &dir, &entry_path)?;
    let remote = files
        .into_iter()
        .map(|(name, content)| RemoteFile {
            path: format!("{dir}/{name}"),
            content,
        })
        .collect();
    Some(StableTmxBundle {
        dir,
        entry: entry_path,
        files: remote,
    })
}

/// Build the stable helper bundle for a remote runtime base path.
pub(crate) fn prepare_remote_tmux(
    kind: ShellKind,
    shell_path: &str,
    runtime_base: &str,
) -> Option<StableTmxBundle> {
    build_bundle_at(kind, shell_path, runtime_base)
}

fn current_uid() -> u32 {
    #[cfg(unix)]
    {
        // SAFETY: geteuid has no preconditions and no side effects.
        unsafe { libc::geteuid() }
    }
    #[cfg(not(unix))]
    {
        0
    }
}

fn runtime_base_for_root_env() -> Option<PathBuf> {
    if let Some(dir) = std::env::var_os("XDG_RUNTIME_DIR")
        && !dir.is_empty()
    {
        return Some(PathBuf::from(dir).join("rsterm"));
    }
    Some(std::env::temp_dir().join(format!("rsterm-{}", current_uid())))
}

/// Define the private base directory path without creating it. Tests use this
/// with explicit temp bases via [`ensure_local_tmux_entry_in`].
pub(crate) fn local_runtime_base() -> Option<PathBuf> {
    runtime_base_for_root_env()
}

#[cfg(unix)]
fn check_private_dir(path: &Path) -> std::io::Result<()> {
    use std::os::unix::fs::MetadataExt;
    let meta = std::fs::symlink_metadata(path)?;
    if meta.file_type().is_symlink() || !meta.is_dir() {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "runtime path is not a real directory",
        ));
    }
    if meta.uid() != current_uid() {
        return Err(std::io::Error::new(
            std::io::ErrorKind::PermissionDenied,
            "runtime directory owned by another user",
        ));
    }
    if meta.mode() & 0o077 != 0 {
        return Err(std::io::Error::new(
            std::io::ErrorKind::PermissionDenied,
            "runtime directory is not private",
        ));
    }
    Ok(())
}

#[cfg(unix)]
fn ensure_private_dir(path: &Path) -> std::io::Result<()> {
    use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
    match std::fs::symlink_metadata(path) {
        Ok(_) => check_private_dir(path),
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => {
            let mut builder = std::fs::DirBuilder::new();
            builder.mode(0o700);
            match builder.create(path) {
                Ok(()) => {
                    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o700))?;
                    check_private_dir(path)
                }
                Err(create_err) if create_err.kind() == std::io::ErrorKind::AlreadyExists => {
                    check_private_dir(path)
                }
                Err(create_err) => Err(create_err),
            }
        }
        Err(err) => Err(err),
    }
}

#[cfg(not(unix))]
fn ensure_private_dir(path: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(path)
}

#[cfg(unix)]
fn write_private_file_atomic(path: &Path, content: &str) -> std::io::Result<()> {
    use std::io::Write;
    use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};
    let parent = path.parent().ok_or_else(|| {
        std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "helper path has no parent",
        )
    })?;
    check_private_dir(parent)?;
    if let Ok(meta) = std::fs::symlink_metadata(path) {
        if meta.file_type().is_symlink() || !meta.is_file() || meta.uid() != current_uid() {
            return Err(std::io::Error::new(
                std::io::ErrorKind::PermissionDenied,
                "unsafe runtime helper file",
            ));
        }
        if let Ok(existing) = std::fs::read(path)
            && existing == content.as_bytes()
            && meta.mode() & 0o077 == 0
        {
            return Ok(());
        }
    }
    let temp = parent.join(format!(
        ".tmp-{}-{}",
        std::process::id(),
        uuid::Uuid::new_v4().simple()
    ));
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create_new(true).mode(0o600);
    let mut file = options.open(&temp)?;
    let write_result = (|| -> std::io::Result<()> {
        file.write_all(content.as_bytes())?;
        file.sync_all()?;
        Ok(())
    })();
    drop(file);
    if let Err(err) = write_result {
        let _ = std::fs::remove_file(&temp);
        return Err(err);
    }
    let _ = std::fs::set_permissions(&temp, std::fs::Permissions::from_mode(0o600));
    if let Err(err) = std::fs::rename(&temp, path) {
        let _ = std::fs::remove_file(&temp);
        return Err(err);
    }
    let meta = std::fs::symlink_metadata(path)?;
    if meta.file_type().is_symlink()
        || !meta.is_file()
        || meta.uid() != current_uid()
        || meta.mode() & 0o077 != 0
    {
        return Err(std::io::Error::new(
            std::io::ErrorKind::PermissionDenied,
            "runtime helper file failed private checks",
        ));
    }
    Ok(())
}

#[cfg(not(unix))]
fn write_private_file_atomic(path: &Path, content: &str) -> std::io::Result<()> {
    std::fs::write(path, content)
}

fn cleanup_old_versions(shell_integration_root: &Path) {
    let current = format!("v{RUNTIME_PROTOCOL_VERSION}");
    let Ok(entries) = std::fs::read_dir(shell_integration_root) else {
        return;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name) = name.to_str() else {
            continue;
        };
        if name == current || !name.starts_with('v') || name.len() < 2 {
            continue;
        }
        if !name[1..].chars().all(|ch| ch.is_ascii_digit()) {
            continue;
        }
        // Only remove plain directories we own; never follow symlinks.
        let path = entry.path();
        #[cfg(unix)]
        {
            use std::os::unix::fs::MetadataExt;
            let Ok(meta) = std::fs::symlink_metadata(&path) else {
                continue;
            };
            if meta.file_type().is_symlink() || !meta.is_dir() || meta.uid() != current_uid() {
                continue;
            }
        }
        let _ = std::fs::remove_dir_all(&path);
    }
}

/// Ensure the stable local tmux helper files exist below an explicit runtime
/// base and return the `default-command` value (`/bin/sh '<entry>'`).
pub(crate) fn ensure_local_tmux_entry_in(
    runtime_base: &Path,
    kind: ShellKind,
    shell_path: &str,
) -> Option<String> {
    let base_text = runtime_base.to_str()?.to_string();
    let bundle = build_bundle_at(kind, shell_path, &base_text)?;
    let root = runtime_base.join("shell-integration");
    ensure_private_dir(runtime_base).ok()?;
    ensure_private_dir(&root).ok()?;
    let version_dir = root.join(format!("v{RUNTIME_PROTOCOL_VERSION}"));
    ensure_private_dir(&version_dir).ok()?;
    // Build directory chain strictly below the private version dir.
    let rel = bundle.dir.strip_prefix(&base_text)?;
    let mut current = runtime_base.to_path_buf();
    for part in rel.trim_start_matches('/').split('/') {
        if part.is_empty() {
            continue;
        }
        current.push(part);
        ensure_private_dir(&current).ok()?;
    }
    for file in &bundle.files {
        let path = Path::new(&file.path);
        write_private_file_atomic(path, &file.content).ok()?;
    }
    cleanup_old_versions(&root);
    Some(super::tmux::run_script_with_fallback(
        Path::new(&bundle.entry).to_str()?,
        shell_path,
    ))
}

pub(crate) fn ensure_local_tmux_entry(kind: ShellKind, shell_path: &str) -> Option<String> {
    let base = local_runtime_base()?;
    ensure_local_tmux_entry_in(&base, kind, shell_path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_remote_runtime_base() {
        assert_eq!(
            validate_runtime_base("/run/user/1000/rsterm/"),
            Some("/run/user/1000/rsterm")
        );
        assert!(validate_runtime_base("relative").is_none());
        assert!(validate_runtime_base("/tmp/../etc").is_none());
        assert!(validate_runtime_base("/tmp/a\nb").is_none());
    }

    #[test]
    fn bundle_paths_are_stable_and_versioned() {
        let a = build_bundle_at(ShellKind::Bash, "/bin/bash", "/tmp/rsterm-1000").unwrap();
        let b = build_bundle_at(ShellKind::Bash, "/bin/bash", "/tmp/rsterm-1000").unwrap();
        assert_eq!(a.dir, b.dir);
        assert_eq!(a.entry, b.entry);
        assert!(
            a.dir
                .starts_with("/tmp/rsterm-1000/shell-integration/v1/tmux/bash/")
        );
        assert!(a.files.iter().any(|file| file.path.ends_with("/entry.sh")));
        let other =
            build_bundle_at(ShellKind::Bash, "/usr/local/bin/bash", "/tmp/rsterm-1000").unwrap();
        assert_ne!(a.dir, other.dir);
    }

    #[cfg(unix)]
    #[test]
    fn installs_private_helpers_and_cleans_old_versions() {
        use std::os::unix::fs::PermissionsExt;
        let root = std::env::temp_dir().join(format!(
            "rsterm-runtime-unit-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let base = root.join("base");
        std::fs::create_dir_all(&base).unwrap();
        std::fs::set_permissions(&base, std::fs::Permissions::from_mode(0o700)).unwrap();
        let integration_root = base.join("shell-integration");
        let old = integration_root.join("v0");
        std::fs::create_dir_all(&old).unwrap();
        std::fs::set_permissions(&integration_root, std::fs::Permissions::from_mode(0o700))
            .unwrap();
        std::fs::set_permissions(&old, std::fs::Permissions::from_mode(0o700)).unwrap();
        std::fs::write(old.join("stale"), "x").unwrap();
        let cmd = ensure_local_tmux_entry_in(&base, ShellKind::Bash, "/bin/bash").unwrap();
        assert!(cmd.contains("entry.sh"));
        let helper_dir = base.join("shell-integration/v1/tmux/bash");
        let entries: Vec<_> = std::fs::read_dir(&helper_dir)
            .unwrap()
            .map(|e| e.unwrap().path())
            .collect();
        assert!(!entries.is_empty());
        let bundle = build_bundle_at(ShellKind::Bash, "/bin/bash", base.to_str().unwrap()).unwrap();
        for file in &bundle.files {
            let meta = std::fs::metadata(&file.path).unwrap();
            assert_eq!(meta.permissions().mode() & 0o077, 0);
        }
        let dir_meta = std::fs::metadata(&bundle.dir).unwrap();
        assert_eq!(dir_meta.permissions().mode() & 0o077, 0);
        assert!(!old.exists());
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn generated_wrappers_fall_back_to_plain_login_shell_when_files_missing() {
        for (kind, shell) in [
            (ShellKind::Bash, "/bin/bash"),
            (ShellKind::Zsh, "/usr/bin/zsh"),
            (ShellKind::Fish, "/usr/bin/fish"),
            (ShellKind::Posix, "/bin/sh"),
            (ShellKind::Xonsh, "/usr/bin/xonsh"),
        ] {
            let bundle = build_bundle_at(kind, shell, "/tmp/rsterm-1000").unwrap();
            let entry = bundle
                .files
                .iter()
                .find(|file| file.path.ends_with("/entry.sh"))
                .expect("entry");
            assert!(
                entry.content.contains("[ -r ") || entry.content.contains("[ ! -r "),
                "{kind:?} wrapper lacks readable check: {}",
                entry.content
            );
            assert!(
                entry.content.contains("-l"),
                "{kind:?} wrapper lacks login fallback: {}",
                entry.content
            );
        }
    }

    #[cfg(unix)]
    #[test]
    fn rejects_symlink_runtime_base_component() {
        use std::os::unix::fs::symlink;
        let root = std::env::temp_dir().join(format!(
            "rsterm-runtime-link-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let real = root.join("real");
        let link = root.join("link");
        std::fs::create_dir_all(&real).unwrap();
        symlink(&real, &link).unwrap();
        assert!(ensure_local_tmux_entry_in(&link, ShellKind::Bash, "/bin/bash").is_none());
        let _ = std::fs::remove_dir_all(&root);
    }
}
