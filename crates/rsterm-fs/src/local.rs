use std::collections::HashSet;
use std::fs;
use std::fs::File;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};

use super::FileEntry;
use super::transfer_progress::ByteProgress;

pub fn list_dir(path: &Path) -> Result<Vec<FileEntry>, String> {
    let mut entries = Vec::new();
    let read = fs::read_dir(path).map_err(|e| format!("Failed to read directory: {e}"))?;
    for item in read {
        let item = item.map_err(|e| e.to_string())?;
        let path = item.path();
        let is_symlink = fs::symlink_metadata(&path)
            .map(|m| m.file_type().is_symlink())
            .unwrap_or(false);
        // Follow symlinks so directory links can be entered like folders.
        let meta = fs::metadata(&path)
            .or_else(|_| item.metadata())
            .map_err(|e| e.to_string())?;
        let name = item.file_name().to_string_lossy().into_owned();
        if name == "." || name == ".." {
            continue;
        }
        let (owner, group) = crate::entry_info::local_owner_group(&meta);
        entries.push(FileEntry {
            name,
            is_dir: meta.is_dir(),
            is_symlink,
            size: meta.len(),
            modified: meta.modified().ok(),
            permissions: entry_permissions(&meta, is_symlink),
            owner,
            group,
        });
    }
    entries.sort_by_cached_key(|e| e.sort_key());
    Ok(entries)
}

#[cfg(unix)]
fn entry_permissions(meta: &fs::Metadata, is_symlink: bool) -> Option<String> {
    use std::os::unix::fs::PermissionsExt;
    let perms = crate::entry_info::format_unix_permissions(meta.permissions().mode());
    Some(if is_symlink {
        format!("l{perms}")
    } else {
        perms
    })
}

#[cfg(not(unix))]
fn entry_permissions(_meta: &fs::Metadata, _is_symlink: bool) -> Option<String> {
    None
}

pub fn copy_file(src: &Path, dst: &Path) -> Result<(), String> {
    copy_file_with_progress(src, dst, None, "")
}

static TEMP_SEQ: AtomicU64 = AtomicU64::new(0);

fn unique_sibling(path: &Path, marker: &str) -> PathBuf {
    let parent = path.parent().unwrap_or_else(|| Path::new(""));
    let name = path
        .file_name()
        .map(|value| value.to_string_lossy().into_owned())
        .unwrap_or_else(|| "file".to_string());
    parent.join(format!(
        ".{name}.{}.{}.{}",
        std::process::id(),
        TEMP_SEQ.fetch_add(1, Ordering::Relaxed),
        marker
    ))
}

fn replace_file(tmp: &Path, dst: &Path) -> Result<(), String> {
    #[cfg(windows)]
    let result = if dst.exists() {
        let backup = unique_sibling(dst, "bak");
        match fs::rename(dst, &backup) {
            Ok(()) => match fs::rename(tmp, dst) {
                Ok(()) => {
                    let _ = fs::remove_file(&backup);
                    Ok(())
                }
                Err(error) => {
                    let _ = fs::rename(&backup, dst);
                    Err(error.to_string())
                }
            },
            Err(error) => Err(error.to_string()),
        }
    } else {
        fs::rename(tmp, dst).map_err(|e| e.to_string())
    };
    #[cfg(not(windows))]
    let result = fs::rename(tmp, dst).map_err(|e| e.to_string());
    if result.is_err() {
        let _ = fs::remove_file(tmp);
    } else if let Some(parent) = dst.parent()
        && let Ok(dir) = File::open(parent)
    {
        let _ = dir.sync_all();
    }
    result
}

/// Write a local file atomically via a unique sibling temporary file and rename.
pub fn write_file_atomic(path: &Path, bytes: &[u8]) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let mut tmp = unique_sibling(path, "tmp");
    let mut options = fs::OpenOptions::new();
    options.write(true).create_new(true);
    let mut file = loop {
        match options.open(&tmp) {
            Ok(file) => break file,
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {
                tmp = unique_sibling(path, "tmp");
            }
            Err(error) => return Err(error.to_string()),
        }
    };
    let result = (|| -> Result<(), String> {
        file.write_all(bytes).map_err(|e| e.to_string())?;
        file.flush().map_err(|e| e.to_string())?;
        file.sync_all().map_err(|e| e.to_string())?;
        Ok(())
    })();
    if let Err(error) = result {
        drop(file);
        let _ = fs::remove_file(&tmp);
        return Err(error);
    }
    drop(file);
    if let Ok(existing) = fs::metadata(path) {
        let _ = fs::set_permissions(&tmp, existing.permissions());
    }
    replace_file(&tmp, path)
}

#[derive(Default)]
struct CopyGuard {
    visited: HashSet<PathBuf>,
}

fn check_directory_cycle(guard: &mut CopyGuard, path: &Path) -> Result<(), String> {
    let canonical = fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
    if !guard.visited.insert(canonical) {
        return Err(format!(
            "Directory cycle or repeated symlink target detected at {}",
            path.display()
        ));
    }
    Ok(())
}

pub fn copy_file_with_progress(
    src: &Path,
    dst: &Path,
    progress: Option<&Arc<ByteProgress>>,
    label: &str,
) -> Result<(), String> {
    if let Some(p) = progress
        && p.is_cancelled()
    {
        return Err("Transfer stopped".into());
    }
    if src.is_dir() {
        let mut guard = CopyGuard::default();
        if dst.exists() {
            copy_dir_recursive_progress(src, dst, progress, &mut guard)?;
        } else {
            if let Some(parent) = dst.parent() {
                fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
            let staging = unique_sibling(dst, "tmpdir");
            let result = copy_dir_recursive_progress(src, &staging, progress, &mut guard);
            if let Err(error) = result {
                let _ = fs::remove_dir_all(&staging);
                return Err(error);
            }
            if let Err(error) = fs::rename(&staging, dst) {
                let _ = fs::remove_dir_all(&staging);
                return Err(error.to_string());
            }
            if let Some(parent) = dst.parent()
                && let Ok(dir) = File::open(parent)
            {
                let _ = dir.sync_all();
            }
        }
    } else {
        if let Some(parent) = dst.parent() {
            fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        copy_file_bytes_progress(src, dst, progress, label)?;
    }
    Ok(())
}

fn copy_file_bytes_progress(
    src: &Path,
    dst: &Path,
    progress: Option<&Arc<ByteProgress>>,
    label: &str,
) -> Result<(), String> {
    let name = src
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| label.to_string());
    let total = fs::metadata(src).map(|m| m.len()).unwrap_or(0);
    if let Some(p) = progress {
        p.set_label(label);
        p.begin_file(&name, total);
    }
    let result = (|| {
        let mut src_f = File::open(src).map_err(|e| e.to_string())?;
        let tmp = unique_sibling(dst, "part");
        let mut options = fs::OpenOptions::new();
        options.write(true).create_new(true);
        let mut dst_f = options.open(&tmp).map_err(|e| e.to_string())?;
        let copy_result = (|| -> Result<(), String> {
            let mut buf = [0u8; 64 * 1024];
            loop {
                if progress.is_some_and(|p| p.is_cancelled()) {
                    return Err("Transfer stopped".into());
                }
                let n = src_f.read(&mut buf).map_err(|e| e.to_string())?;
                if n == 0 {
                    break;
                }
                dst_f.write_all(&buf[..n]).map_err(|e| e.to_string())?;
                if let Some(p) = progress {
                    p.add_bytes(n as u64, label);
                }
            }
            dst_f.flush().map_err(|e| e.to_string())?;
            dst_f.sync_all().map_err(|e| e.to_string())?;
            Ok(())
        })();
        drop(dst_f);
        if let Err(error) = copy_result {
            let _ = fs::remove_file(&tmp);
            return Err(error);
        }
        if let Ok(meta) = fs::metadata(src) {
            let _ = fs::set_permissions(&tmp, meta.permissions());
        }
        replace_file(&tmp, dst)
    })();
    if let Some(p) = progress {
        p.finish_file(if result.is_ok() { "done" } else { "failed" });
    }
    result
}

fn copy_dir_recursive_progress(
    src: &Path,
    dst: &Path,
    progress: Option<&Arc<ByteProgress>>,
    guard: &mut CopyGuard,
) -> Result<(), String> {
    check_directory_cycle(guard, src)?;
    fs::create_dir_all(dst).map_err(|e| e.to_string())?;
    for item in fs::read_dir(src).map_err(|e| e.to_string())? {
        if progress.is_some_and(|p| p.is_cancelled()) {
            return Err("Transfer stopped".into());
        }
        let item = item.map_err(|e| e.to_string())?;
        let name = item.file_name();
        let from = src.join(&name);
        let to = dst.join(&name);
        let label = format!("Copying {}", name.to_string_lossy());
        let meta = fs::metadata(&from).map_err(|e| e.to_string())?;
        if meta.is_dir() {
            copy_dir_recursive_progress(&from, &to, progress, guard)?;
        } else {
            copy_file_bytes_progress(&from, &to, progress, &label)?;
        }
    }
    Ok(())
}

pub fn move_path(src: &Path, dst: &Path) -> Result<(), String> {
    move_path_with_progress(src, dst, None, "")
}

pub fn move_path_with_progress(
    src: &Path,
    dst: &Path,
    progress: Option<&Arc<ByteProgress>>,
    label: &str,
) -> Result<(), String> {
    if let Some(parent) = dst.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    match fs::rename(src, dst) {
        Ok(()) => Ok(()),
        Err(_) => {
            copy_file_with_progress(src, dst, progress, label)?;
            remove_path(src)
        }
    }
}

pub fn remove_path(path: &Path) -> Result<(), String> {
    if path.is_dir() {
        fs::remove_dir_all(path).map_err(|e| e.to_string())
    } else {
        fs::remove_file(path).map_err(|e| e.to_string())
    }
}

pub fn mkdir(path: &Path) -> Result<(), String> {
    fs::create_dir_all(path).map_err(|e| e.to_string())
}

pub fn join_path(base: &Path, name: &str) -> PathBuf {
    base.join(name)
}

pub fn rename_entry(dir: &Path, old_name: &str, new_name: &str) -> Result<(), String> {
    let new_name = new_name.trim();
    if new_name.is_empty() {
        return Err("Name cannot be empty".into());
    }
    if new_name.contains('/') || new_name.contains('\\') || new_name == "." || new_name == ".." {
        return Err("Invalid name".into());
    }
    if old_name == new_name {
        return Ok(());
    }
    let src = dir.join(old_name);
    let dst = dir.join(new_name);
    if !src.exists() {
        return Err("Source not found".into());
    }
    if dst.exists() {
        return Err("A file with that name already exists".into());
    }
    move_path(&src, &dst)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(unix)]
    #[test]
    fn list_dir_follows_directory_symlinks() {
        use std::os::unix::fs::symlink;
        let root = std::env::temp_dir().join(format!(
            "rsterm-local-symlink-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let real = root.join("real");
        std::fs::create_dir_all(&real).unwrap();
        symlink(&real, root.join("link")).unwrap();
        let entries = list_dir(&root).unwrap();
        let link = entries.iter().find(|e| e.name == "link").unwrap();
        assert!(link.is_dir);
        assert!(link.is_symlink);
        assert!(
            link.permissions
                .as_deref()
                .is_some_and(|p| p.starts_with('l'))
        );
        let _ = std::fs::remove_dir_all(root);
    }

    #[test]
    fn write_file_atomic_replaces_existing_and_cleans_temp() {
        let dir = std::env::temp_dir().join(format!(
            "rsterm-local-atomic-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("target.txt");
        write_file_atomic(&path, b"first").unwrap();
        write_file_atomic(&path, b"second").unwrap();
        assert_eq!(std::fs::read(&path).unwrap(), b"second");
        let entries: Vec<_> = std::fs::read_dir(&dir)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        assert_eq!(entries, vec!["target.txt".to_string()]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[cfg(unix)]
    #[test]
    fn copy_rejects_symlink_directory_cycles() {
        use std::os::unix::fs::symlink;
        let root = std::env::temp_dir().join(format!(
            "rsterm-local-cycle-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let src = root.join("src");
        let dst = root.join("dst");
        std::fs::create_dir_all(&src).unwrap();
        std::fs::write(src.join("file.txt"), b"data").unwrap();
        symlink(&src, src.join("loop")).unwrap();
        let error = copy_file_with_progress(&src, &dst, None, "").unwrap_err();
        assert!(
            error.contains("cycle") || error.contains("repeated"),
            "{error}"
        );
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn recursive_copy_has_no_artificial_depth_limit() {
        let root = std::env::temp_dir().join(format!(
            "rsterm-local-deep-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let mut src = root.join("src");
        for index in 0..70 {
            src = src.join(format!("d{index}"));
        }
        std::fs::create_dir_all(&src).unwrap();
        std::fs::write(src.join("leaf.txt"), b"deep").unwrap();
        let dst = root.join("dst");
        copy_file_with_progress(&root.join("src"), &dst, None, "").unwrap();
        let mut leaf = dst;
        for index in 0..70 {
            leaf = leaf.join(format!("d{index}"));
        }
        assert_eq!(std::fs::read(leaf.join("leaf.txt")).unwrap(), b"deep");
        let _ = std::fs::remove_dir_all(&root);
    }
    #[cfg(unix)]
    #[test]
    fn failed_directory_copy_cleans_staging_and_destination() {
        use std::os::unix::fs::symlink;
        let root = std::env::temp_dir().join(format!(
            "rsterm-local-copy-fail-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let src = root.join("src");
        let dst = root.join("dst");
        std::fs::create_dir_all(&src).unwrap();
        std::fs::write(src.join("good.txt"), b"good").unwrap();
        symlink(root.join("missing-target"), src.join("broken")).unwrap();
        let error = copy_file_with_progress(&src, &dst, None, "").unwrap_err();
        assert!(!error.is_empty());
        assert!(
            !dst.exists(),
            "failed copy must not leave destination directory"
        );
        let leftovers: Vec<_> = std::fs::read_dir(&root)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
            .filter(|name| name != "src")
            .collect();
        assert!(
            leftovers.is_empty(),
            "staging directories leaked: {leftovers:?}"
        );
        let _ = std::fs::remove_dir_all(&root);
    }
}
