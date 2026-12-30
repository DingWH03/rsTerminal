//! Filesystem helpers shared by the Flutter drag-and-drop layer.

use std::path::{Path, PathBuf};

/// Join a dropped file name onto a destination directory.
pub fn dest_path(dir: &Path, source: &Path) -> PathBuf {
    let name = source
        .file_name()
        .map(|n| n.to_os_string())
        .unwrap_or_else(|| std::ffi::OsString::from("dropped"));
    dir.join(name)
}

/// Normalize a path for the Windows shell drag formats (backslash separators,
/// no verbatim prefix). Other platforms are unchanged.
pub fn normalize_drag_path(path: String) -> String {
    #[cfg(windows)]
    {
        let mut normalized = path.replace('/', "\\");
        if let Some(rest) = normalized.strip_prefix(r"\\?\UNC\") {
            normalized = format!(r"\\{rest}");
        } else if let Some(rest) = normalized.strip_prefix(r"\\?\") {
            normalized = rest.to_string();
        }
        normalized
    }
    #[cfg(not(windows))]
    {
        path
    }
}

/// Build a Windows `Shell IDList Array` (`CIDA`) payload for outbound file
/// drags. Returns `None` outside Windows or when the shell path conversion
/// fails (the caller still provides `CF_HDROP`).
pub fn shell_id_list_array(paths: &[String]) -> Option<Vec<u8>> {
    #[cfg(windows)]
    {
        windows_shell_id_list_array(paths)
    }
    #[cfg(not(windows))]
    {
        let _ = paths;
        None
    }
}

/// Build a CIDA blob from a parent folder PIDL and child item PIDLs.
/// Exposed for unit tests and reused by the Windows implementation.
pub fn build_cida(parent: &[u8], children: &[Vec<u8>]) -> Option<Vec<u8>> {
    if children.is_empty() {
        return None;
    }
    let count = u32::try_from(children.len()).ok()?;
    let header = 4usize.checked_add(4usize.checked_mul(children.len() + 1)?)?;
    let parent_offset = u32::try_from(header).ok()?;
    let mut cursor = header.checked_add(parent.len())?;
    let mut offsets = Vec::with_capacity(children.len() + 1);
    offsets.push(parent_offset);
    for child in children {
        offsets.push(u32::try_from(cursor).ok()?);
        cursor = cursor.checked_add(child.len())?;
    }
    let _ = u32::try_from(cursor).ok()?;
    let mut out = Vec::with_capacity(cursor);
    out.extend_from_slice(&count.to_le_bytes());
    for offset in offsets {
        out.extend_from_slice(&offset.to_le_bytes());
    }
    out.extend_from_slice(parent);
    for child in children {
        out.extend_from_slice(child);
    }
    Some(out)
}

#[cfg(windows)]
fn windows_shell_id_list_array(raw_paths: &[String]) -> Option<Vec<u8>> {
    use std::ffi::c_void;
    use std::ptr::{null, null_mut};

    use windows_sys::Win32::Foundation::RPC_E_CHANGED_MODE;
    use windows_sys::Win32::System::Com::{
        COINIT_APARTMENTTHREADED, CoInitializeEx, CoUninitialize,
    };
    use windows_sys::Win32::UI::Shell::Common::ITEMIDLIST;
    use windows_sys::Win32::UI::Shell::{ILFree, ILGetSize, SHParseDisplayName};

    struct ComGuard(bool);
    impl Drop for ComGuard {
        fn drop(&mut self) {
            if self.0 {
                unsafe { CoUninitialize() };
            }
        }
    }

    fn parse_pidl(path: &str) -> Option<Vec<u8>> {
        let wide: Vec<u16> = path.encode_utf16().chain(std::iter::once(0)).collect();
        let mut pidl: *mut ITEMIDLIST = null_mut();
        let hr = unsafe {
            SHParseDisplayName(
                wide.as_ptr(),
                null_mut::<c_void>(),
                &mut pidl,
                0,
                null_mut(),
            )
        };
        if hr < 0 || pidl.is_null() {
            return None;
        }
        let size = unsafe { ILGetSize(pidl) } as usize;
        let bytes = if size >= 2 {
            Some(unsafe { std::slice::from_raw_parts(pidl as *const u8, size) }.to_vec())
        } else {
            None
        };
        unsafe { ILFree(pidl) };
        bytes
    }

    fn last_item_offset(pidl: &[u8]) -> Option<usize> {
        let mut offset = 0usize;
        let mut last = None;
        while offset + 2 <= pidl.len() {
            let cb = u16::from_le_bytes([pidl[offset], pidl[offset + 1]]) as usize;
            if cb == 0 {
                return last;
            }
            if cb < 2 || offset.checked_add(cb)? > pidl.len() {
                return None;
            }
            last = Some(offset);
            offset += cb;
        }
        None
    }

    if raw_paths.is_empty() {
        return None;
    }
    let hr = unsafe { CoInitializeEx(null(), COINIT_APARTMENTTHREADED as u32) };
    let _com = if hr >= 0 {
        Some(ComGuard(true))
    } else if hr == RPC_E_CHANGED_MODE {
        // The worker thread already has COM initialized (MTA); shell parsing
        // still works and we must not uninitialize a borrowed apartment.
        None
    } else {
        return None;
    };

    let paths: Vec<(PathBuf, String)> = raw_paths
        .iter()
        .filter_map(|raw| {
            let normalized = normalize_drag_path(raw.trim().to_string());
            if normalized.is_empty() {
                return None;
            }
            let path = PathBuf::from(&normalized);
            let absolute = if path.is_absolute() {
                path
            } else {
                std::env::current_dir().ok()?.join(path)
            };
            let text = absolute.to_string_lossy().into_owned();
            Some((absolute, text))
        })
        .collect();
    if paths.len() != raw_paths.len() {
        return None;
    }
    let full_pidls: Vec<Vec<u8>> = paths
        .iter()
        .map(|(_, path)| parse_pidl(path))
        .collect::<Option<Vec<_>>>()?;

    let same_parent = {
        let first_parent = paths[0]
            .0
            .parent()
            .map(|p| p.to_string_lossy().to_lowercase());
        first_parent.is_some()
            && paths.iter().all(|(path, _)| {
                path.parent().map(|p| p.to_string_lossy().to_lowercase()) == first_parent
            })
    };
    if same_parent {
        if let Some(parent_path) = paths[0].0.parent() {
            let parent_text = parent_path.to_string_lossy();
            if let Some(parent_pidl) = parse_pidl(&parent_text) {
                let children = full_pidls
                    .iter()
                    .map(|full| {
                        let offset = last_item_offset(full)?;
                        Some(full[offset..].to_vec())
                    })
                    .collect::<Option<Vec<_>>>();
                if let Some(children) = children {
                    if let Some(cida) = build_cida(&parent_pidl, &children) {
                        return Some(cida);
                    }
                }
            }
        }
    }

    // Items from different folders (or unresolvable parent): use the desktop
    // as parent and fully-qualified PIDLs for the children.
    let children = full_pidls;
    build_cida(&[0, 0], &children)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cida_layout_has_parent_and_child_offsets() {
        let parent = vec![1, 2, 3, 4];
        let children = vec![vec![5, 6], vec![7, 8, 9, 10]];
        let cida = build_cida(&parent, &children).expect("cida");
        let count = u32::from_le_bytes(cida[0..4].try_into().unwrap());
        assert_eq!(count, 2);
        let header = 4 + 4 * (children.len() + 1);
        let parent_offset = u32::from_le_bytes(cida[4..8].try_into().unwrap()) as usize;
        let child0_offset = u32::from_le_bytes(cida[8..12].try_into().unwrap()) as usize;
        let child1_offset = u32::from_le_bytes(cida[12..16].try_into().unwrap()) as usize;
        assert_eq!(parent_offset, header);
        assert_eq!(child0_offset, header + parent.len());
        assert_eq!(child1_offset, header + parent.len() + children[0].len());
        assert_eq!(&cida[parent_offset..child0_offset], &parent[..]);
        assert_eq!(&cida[child0_offset..child1_offset], &children[0][..]);
        assert_eq!(&cida[child1_offset..], &children[1][..]);
    }

    #[test]
    fn cida_rejects_empty_children() {
        assert!(build_cida(&[0, 0], &[]).is_none());
    }
}
