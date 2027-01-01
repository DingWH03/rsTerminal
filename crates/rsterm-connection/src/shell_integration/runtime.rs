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

fn posix_cksum(bytes: &[u8]) -> (u32, usize) {
    let mut crc = 0u32;
    fn feed(mut crc: u32, byte: u8) -> u32 {
        crc ^= u32::from(byte) << 24;
        for _ in 0..8 {
            if crc & 0x8000_0000 != 0 {
                crc = (crc << 1) ^ 0x04c1_1db7;
            } else {
                crc <<= 1;
            }
        }
        crc
    }
    for &byte in bytes {
        crc = feed(crc, byte);
    }
    let mut len = bytes.len();
    while len != 0 {
        crc = feed(crc, (len & 0xff) as u8);
        len >>= 8;
    }
    (!crc, bytes.len())
}

fn json_escape(value: &str) -> String {
    let mut out = String::with_capacity(value.len() + 2);
    for ch in value.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if c.is_control() => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out
}

fn apply_integrity_guard(
    kind: ShellKind,
    shell_path: &str,
    dir: &str,
    files: Vec<(String, String)>,
) -> Option<Vec<(String, String)>> {
    let mut files = files;
    let entry_index = files.iter().position(|(name, _)| name == "entry.sh")?;
    let mut guard = String::new();
    let hook_specs: Vec<(String, u32, usize)> = files
        .iter()
        .filter(|(name, _)| name != "entry.sh")
        .map(|(name, content)| {
            let (cksum, size) = posix_cksum(content.as_bytes());
            (name.clone(), cksum, size)
        })
        .collect();
    let fallback = format!("exec {} -l", super::posix_quote(shell_path));
    for (name, cksum, size) in &hook_specs {
        let path = super::posix_quote(&format!("{dir}/{name}"));
        guard.push_str(&format!(
            "__rs_integrity_out=$(cksum {path} 2>/dev/null) || {fallback}\n"
        ));
        guard.push_str(&format!(
            "[ \"${{__rs_integrity_out%% *}}\" = \"{cksum}\" ] || {fallback}\n"
        ));
        guard.push_str("__rs_integrity_size=\"${__rs_integrity_out#* }\"\n");
        guard.push_str(&format!(
            "[ \"${{__rs_integrity_size%% *}}\" = \"{size}\" ] || {fallback}\n"
        ));
    }
    guard.push_str("unset __rs_integrity_out __rs_integrity_size 2>/dev/null || true\n");
    let marker = "__RSTERM_INTEGRITY_GUARD__";
    if !files[entry_index].1.contains(marker) {
        return None;
    }
    files[entry_index].1 = files[entry_index].1.replacen(marker, guard.trim_end(), 1);

    let mut manifest = String::from("{\n");
    manifest.push_str(&format!(
        "  \"protocol\": \"{}\",\n",
        RUNTIME_PROTOCOL_VERSION
    ));
    manifest.push_str(&format!(
        "  \"kind\": \"{}\",\n",
        json_escape(key_slug(kind))
    ));
    manifest.push_str(&format!("  \"shell\": \"{}\",\n", json_escape(shell_path)));
    manifest.push_str(&format!("  \"dir\": \"{}\",\n", json_escape(dir)));
    manifest.push_str("  \"files\": [\n");
    let mut entries = Vec::new();
    for (name, content) in &files {
        let (cksum, size) = posix_cksum(content.as_bytes());
        entries.push(format!(
            "    {{\"name\": \"{}\", \"size\": {}, \"cksum\": \"{}\"}}",
            json_escape(name),
            size,
            cksum
        ));
    }
    manifest.push_str(&entries.join(",\n"));
    manifest.push_str("\n  ]\n}\n");
    files.push(("manifest.json".to_string(), manifest));
    Some(files)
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
    let files = apply_integrity_guard(kind, shell_path, &dir, files)?;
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
    #[cfg(unix)]
    use std::os::unix::fs::PermissionsExt;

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

    #[test]
    fn remote_bundle_quotes_spaces_and_quotes_in_runtime_base() {
        let base = "/tmp/rsterm 1000's";
        assert_eq!(validate_runtime_base(base), Some(base));
        let bundle = build_bundle_at(ShellKind::Bash, "/bin/bash", base).unwrap();
        assert!(
            bundle
                .dir
                .starts_with("/tmp/rsterm 1000's/shell-integration/v1/")
        );
        let entry = bundle
            .files
            .iter()
            .find(|file| file.path.ends_with("/entry.sh"))
            .unwrap();
        assert!(entry.content.contains("'\\''"));
        for file in &bundle.files {
            assert!(
                file.path
                    .starts_with("/tmp/rsterm 1000's/shell-integration/")
            );
        }
        let manifest = bundle
            .files
            .iter()
            .find(|file| file.path.ends_with("/manifest.json"))
            .unwrap();
        assert!(manifest.content.contains("rsterm 1000's"));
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

    #[test]
    fn posix_cksum_matches_system_values() {
        assert_eq!(posix_cksum(b"abc"), (1_219_131_554, 3));
        assert_eq!(posix_cksum(b""), (4_294_967_295, 0));
        assert_eq!(posix_cksum(b"hello world"), (1_135_714_720, 11));
    }

    #[cfg(unix)]
    #[test]
    fn installed_bundle_exposes_integrity_manifest() {
        let root = std::env::temp_dir().join(format!(
            "rsterm-manifest-unit-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&root).unwrap();
        std::fs::set_permissions(&root, std::fs::Permissions::from_mode(0o700)).unwrap();
        let entry = ensure_local_tmux_entry_in(&root, ShellKind::Bash, "/bin/bash").unwrap();
        assert!(entry.contains("entry.sh"));
        let bundle = build_bundle_at(ShellKind::Bash, "/bin/bash", root.to_str().unwrap()).unwrap();
        let manifest = bundle
            .files
            .iter()
            .find(|file| file.path.ends_with("/manifest.json"))
            .expect("manifest");
        assert!(manifest.content.contains("\"protocol\": \"1\""));
        assert!(manifest.content.contains("integration.bash"));
        assert!(manifest.content.contains("entry.sh"));
        assert!(manifest.content.contains("\"cksum\""));
        let entry_file = bundle
            .files
            .iter()
            .find(|file| file.path.ends_with("/entry.sh"))
            .unwrap();
        assert!(entry_file.content.contains("cksum"));
        assert!(!entry_file.content.contains("__RSTERM_INTEGRITY_GUARD__"));
        let _ = std::fs::remove_dir_all(&root);
    }

    #[cfg(unix)]
    #[test]
    fn corrupted_hook_falls_back_to_plain_login_shell() {
        use std::io::Write;
        use std::process::{Command, Stdio};
        let root = std::env::temp_dir().join(format!(
            "rsterm-guard-unit-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let home = root.join("home");
        let base = root.join("base");
        std::fs::create_dir_all(&home).unwrap();
        std::fs::create_dir_all(&base).unwrap();
        std::fs::set_permissions(&base, std::fs::Permissions::from_mode(0o700)).unwrap();
        assert!(ensure_local_tmux_entry_in(&base, ShellKind::Bash, "/bin/bash").is_some());
        let bundle = build_bundle_at(ShellKind::Bash, "/bin/bash", base.to_str().unwrap()).unwrap();
        let hook = bundle
            .files
            .iter()
            .find(|file| file.path.ends_with("/integration.bash"))
            .unwrap();
        std::fs::OpenOptions::new()
            .append(true)
            .open(&hook.path)
            .unwrap()
            .write_all(b"\n# corrupted\n")
            .unwrap();
        let mut child = Command::new("/bin/sh")
            .arg(&bundle.entry)
            .env("HOME", &home)
            .env("TERM", "xterm-256color")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .expect("spawn helper");
        child
            .stdin
            .as_mut()
            .unwrap()
            .write_all(b"printf 'RS_GUARD_FALLBACK_%s\\n' ok\nexit\n")
            .unwrap();
        let output = child.wait_with_output().unwrap();
        let stdout = String::from_utf8_lossy(&output.stdout);
        assert!(
            output.status.success(),
            "stderr: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        assert!(
            stdout.contains("RS_GUARD_FALLBACK_ok"),
            "stdout: {stdout:?}"
        );
        assert!(
            !stdout.contains("133;A"),
            "corrupted integration leaked: {stdout:?}"
        );
        let _ = std::fs::remove_dir_all(&root);
    }

    #[cfg(unix)]
    #[test]
    fn runtime_base_with_spaces_and_quotes_still_runs() {
        use std::io::Write;
        use std::process::{Command, Stdio};
        let root = std::env::temp_dir().join(format!(
            "rsterm-space-unit-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let home = root.join("home");
        let base = root.join("rsterm test'space");
        std::fs::create_dir_all(&home).unwrap();
        std::fs::create_dir_all(&root).unwrap();
        std::fs::set_permissions(&root, std::fs::Permissions::from_mode(0o700)).unwrap();
        let command = ensure_local_tmux_entry_in(&base, ShellKind::Bash, "/bin/bash").unwrap();
        let mut child = Command::new("/bin/sh")
            .arg("-c")
            .arg(&command)
            .env("HOME", &home)
            .env("TERM", "xterm-256color")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .expect("spawn quoted helper");
        child
            .stdin
            .as_mut()
            .unwrap()
            .write_all(b"printf 'RS_SPACE_%s\\n' ok\nexit\n")
            .unwrap();
        let output = child.wait_with_output().unwrap();
        let stdout = String::from_utf8_lossy(&output.stdout);
        assert!(
            output.status.success(),
            "stderr: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        assert!(stdout.contains("RS_SPACE_ok"), "stdout: {stdout:?}");
        let _ = std::fs::remove_dir_all(&root);
    }

    #[cfg(unix)]
    #[test]
    fn missing_entry_falls_back_to_login_shell() {
        use std::io::Write;
        use std::process::{Command, Stdio};
        let root = std::env::temp_dir().join(format!(
            "rsterm-missing-entry-{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&root).unwrap();
        let command = super::super::tmux::run_script_with_fallback(
            "/nonexistent/rsterm/shell-integration/v1/entry.sh",
            "/bin/bash",
        );
        let mut child = Command::new("/bin/sh")
            .arg("-c")
            .arg(&command)
            .env("HOME", &root)
            .env("TERM", "xterm-256color")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .expect("spawn fallback");
        child
            .stdin
            .as_mut()
            .unwrap()
            .write_all(b"printf 'RS_MISSING_ENTRY_%s\\n' ok\nexit\n")
            .unwrap();
        let output = child.wait_with_output().unwrap();
        let stdout = String::from_utf8_lossy(&output.stdout);
        assert!(
            output.status.success(),
            "stderr: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        assert!(stdout.contains("RS_MISSING_ENTRY_ok"), "stdout: {stdout:?}");
        let _ = std::fs::remove_dir_all(&root);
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
