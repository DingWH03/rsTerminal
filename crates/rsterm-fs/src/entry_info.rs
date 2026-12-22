use std::fs;
use std::path::Path;
use std::time::SystemTime;

#[derive(Clone, Debug)]
pub struct EntryInfo {
    pub path: String,
    pub name: String,
    pub kind: String,
    pub size: u64,
    pub permissions: String,
    pub owner: String,
    pub group: String,
    pub mode: Option<u32>,
    /// Whether the current process may change permission bits.
    pub can_chmod: bool,
    /// Whether the current process may change owner/group.
    pub can_chown: bool,
    pub modified: String,
}

pub fn local_entry_info(path: &Path) -> Result<EntryInfo, String> {
    let is_symlink = fs::symlink_metadata(path)
        .map(|m| m.file_type().is_symlink())
        .unwrap_or(false);
    let meta = fs::metadata(path).map_err(|e| e.to_string())?;
    let name = path
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| path.display().to_string());
    let is_dir = meta.is_dir();
    // Directory sizes can be expensive to compute; callers that need the
    // recursive size request it asynchronously via the dedicated API.
    let size = if is_dir { 0 } else { meta.len() };
    let (owner, group) = local_owner_group(&meta);
    let (can_chmod, can_chown) = local_modify_caps(&meta);
    Ok(EntryInfo {
        path: path.display().to_string(),
        name,
        kind: if is_dir {
            "Folder".into()
        } else {
            "File".into()
        },
        size,
        permissions: if is_symlink {
            format!("l{}", format_mode(&meta))
        } else {
            format_mode(&meta)
        },
        owner: owner.unwrap_or_else(|| "—".into()),
        group: group.unwrap_or_else(|| "—".into()),
        mode: file_mode(&meta),
        can_chmod,
        can_chown,
        modified: format_time(meta.modified().ok()),
    })
}

pub fn dir_size(path: &Path) -> u64 {
    let Ok(meta) = fs::metadata(path) else {
        return 0;
    };
    if meta.is_file() {
        return meta.len();
    }
    if !meta.is_dir() {
        return 0;
    }
    let mut total = 0u64;
    if let Ok(read) = fs::read_dir(path) {
        for item in read.flatten() {
            let p = item.path();
            total += dir_size(&p);
        }
    }
    total
}

pub fn local_paths_total_bytes(paths: &[String]) -> u64 {
    paths.iter().map(|p| dir_size(Path::new(p))).sum()
}

#[cfg(unix)]
fn local_modify_caps(meta: &fs::Metadata) -> (bool, bool) {
    use std::os::unix::fs::MetadataExt;
    let euid = unsafe { libc::geteuid() };
    if euid == 0 {
        (true, true)
    } else {
        (meta.uid() == euid, false)
    }
}

#[cfg(not(unix))]
fn local_modify_caps(_meta: &fs::Metadata) -> (bool, bool) {
    (false, false)
}

#[cfg(unix)]
fn file_mode(meta: &fs::Metadata) -> Option<u32> {
    use std::os::unix::fs::PermissionsExt;
    Some(meta.permissions().mode() & 0o7777)
}

#[cfg(not(unix))]
fn file_mode(_meta: &fs::Metadata) -> Option<u32> {
    None
}

/// Resolve owner and group display names for a local metadata record.
///
/// Unix returns `Some` for both (falling back to numeric IDs); other platforms
/// return `None` so the UI can hide the permission/ownership fields.
#[cfg(unix)]
pub fn local_owner_group(meta: &fs::Metadata) -> (Option<String>, Option<String>) {
    use std::os::unix::fs::MetadataExt;
    (
        Some(uid_display_name(meta.uid())),
        Some(gid_display_name(meta.gid())),
    )
}

#[cfg(not(unix))]
pub fn local_owner_group(_meta: &fs::Metadata) -> (Option<String>, Option<String>) {
    (None, None)
}

#[cfg(unix)]
fn uid_display_name(uid: u32) -> String {
    use std::ffi::CStr;
    let mut buf = vec![0 as libc::c_char; 1024];
    loop {
        let mut passwd: libc::passwd = unsafe { std::mem::zeroed() };
        let mut result: *mut libc::passwd = std::ptr::null_mut();
        let rc = unsafe {
            libc::getpwuid_r(
                uid as libc::uid_t,
                &mut passwd,
                buf.as_mut_ptr(),
                buf.len(),
                &mut result,
            )
        };
        if rc == libc::ERANGE && buf.len() < 65536 {
            let next = buf.len() * 2;
            buf.resize(next, 0);
            continue;
        }
        if rc == 0 && !result.is_null() && !passwd.pw_name.is_null() {
            let name = unsafe { CStr::from_ptr(passwd.pw_name) }
                .to_string_lossy()
                .into_owned();
            if !name.is_empty() {
                return name;
            }
        }
        return uid.to_string();
    }
}

#[cfg(unix)]
fn gid_display_name(gid: u32) -> String {
    use std::ffi::CStr;
    let mut buf = vec![0 as libc::c_char; 1024];
    loop {
        let mut group: libc::group = unsafe { std::mem::zeroed() };
        let mut result: *mut libc::group = std::ptr::null_mut();
        let rc = unsafe {
            libc::getgrgid_r(
                gid as libc::gid_t,
                &mut group,
                buf.as_mut_ptr(),
                buf.len(),
                &mut result,
            )
        };
        if rc == libc::ERANGE && buf.len() < 65536 {
            let next = buf.len() * 2;
            buf.resize(next, 0);
            continue;
        }
        if rc == 0 && !result.is_null() && !group.gr_name.is_null() {
            let name = unsafe { CStr::from_ptr(group.gr_name) }
                .to_string_lossy()
                .into_owned();
            if !name.is_empty() {
                return name;
            }
        }
        return gid.to_string();
    }
}

#[cfg(unix)]
fn resolve_uid(name: &str) -> Result<u32, String> {
    use std::ffi::CString;
    let name = name.trim();
    if name.is_empty() {
        return Err("Owner cannot be empty".into());
    }
    if let Ok(uid) = name.parse::<u32>() {
        return Ok(uid);
    }
    let c_name = CString::new(name).map_err(|_| "Invalid owner name".to_string())?;
    let mut buf = vec![0 as libc::c_char; 1024];
    loop {
        let mut passwd: libc::passwd = unsafe { std::mem::zeroed() };
        let mut result: *mut libc::passwd = std::ptr::null_mut();
        let rc = unsafe {
            libc::getpwnam_r(
                c_name.as_ptr(),
                &mut passwd,
                buf.as_mut_ptr(),
                buf.len(),
                &mut result,
            )
        };
        if rc == libc::ERANGE && buf.len() < 65536 {
            let next = buf.len() * 2;
            buf.resize(next, 0);
            continue;
        }
        if rc == 0 && !result.is_null() {
            return Ok(passwd.pw_uid as u32);
        }
        if rc == 0 {
            return Err(format!("Unknown user: {name}"));
        }
        return Err(std::io::Error::from_raw_os_error(rc).to_string());
    }
}

#[cfg(unix)]
fn resolve_gid(group: &str) -> Result<u32, String> {
    use std::ffi::CString;
    let group = group.trim();
    if group.is_empty() {
        return Err("Group cannot be empty".into());
    }
    if let Ok(gid) = group.parse::<u32>() {
        return Ok(gid);
    }
    let c_name = CString::new(group).map_err(|_| "Invalid group name".to_string())?;
    let mut buf = vec![0 as libc::c_char; 1024];
    loop {
        let mut grp: libc::group = unsafe { std::mem::zeroed() };
        let mut result: *mut libc::group = std::ptr::null_mut();
        let rc = unsafe {
            libc::getgrnam_r(
                c_name.as_ptr(),
                &mut grp,
                buf.as_mut_ptr(),
                buf.len(),
                &mut result,
            )
        };
        if rc == libc::ERANGE && buf.len() < 65536 {
            let next = buf.len() * 2;
            buf.resize(next, 0);
            continue;
        }
        if rc == 0 && !result.is_null() {
            return Ok(grp.gr_gid as u32);
        }
        if rc == 0 {
            return Err(format!("Unknown group: {group}"));
        }
        return Err(std::io::Error::from_raw_os_error(rc).to_string());
    }
}

#[cfg(unix)]
pub fn local_set_permissions(path: &Path, mode: u32) -> Result<(), String> {
    use std::os::unix::fs::PermissionsExt;
    fs::set_permissions(path, fs::Permissions::from_mode(mode & 0o7777)).map_err(|e| e.to_string())
}

#[cfg(not(unix))]
pub fn local_set_permissions(_path: &Path, _mode: u32) -> Result<(), String> {
    Err("Permissions are only supported on Unix".into())
}

#[cfg(unix)]
pub fn local_set_owner(
    path: &Path,
    owner: Option<&str>,
    group: Option<&str>,
) -> Result<(), String> {
    use std::ffi::CString;
    use std::os::unix::ffi::OsStrExt;
    let owner = owner.map(str::trim).filter(|s| !s.is_empty());
    let group = group.map(str::trim).filter(|s| !s.is_empty());
    if owner.is_none() && group.is_none() {
        return Ok(());
    }
    let uid = match owner {
        Some(name) => resolve_uid(name)?,
        None => u32::MAX,
    };
    let gid = match group {
        Some(name) => resolve_gid(name)?,
        None => u32::MAX,
    };
    let c_path = CString::new(path.as_os_str().as_bytes())
        .map_err(|_| "Path contains an interior NUL byte".to_string())?;
    let rc = unsafe { libc::chown(c_path.as_ptr(), uid as libc::uid_t, gid as libc::gid_t) };
    if rc == 0 {
        Ok(())
    } else {
        Err(std::io::Error::last_os_error().to_string())
    }
}

#[cfg(not(unix))]
pub fn local_set_owner(
    _path: &Path,
    _owner: Option<&str>,
    _group: Option<&str>,
) -> Result<(), String> {
    Err("Owner and group changes are only supported on Unix".into())
}

/// Free/total bytes for the filesystem containing `path`.
#[allow(clippy::unnecessary_cast)]
pub fn local_disk_usage(path: &Path) -> Option<(u64, u64)> {
    #[cfg(unix)]
    {
        use std::ffi::CString;
        use std::os::unix::ffi::OsStrExt;
        let c_path = CString::new(path.as_os_str().as_bytes()).ok()?;
        let mut stat = std::mem::MaybeUninit::<libc::statvfs>::uninit();
        if unsafe { libc::statvfs(c_path.as_ptr(), stat.as_mut_ptr()) } != 0 {
            return None;
        }
        let stat = unsafe { stat.assume_init() };
        let frsize = if stat.f_frsize > 0 {
            stat.f_frsize as u64
        } else {
            stat.f_bsize as u64
        };
        let total = (stat.f_blocks as u64).saturating_mul(frsize);
        let avail = (stat.f_bavail as u64).saturating_mul(frsize).min(total);
        if total == 0 {
            None
        } else {
            Some((total, avail))
        }
    }
    #[cfg(windows)]
    {
        use std::os::windows::ffi::OsStrExt;
        use windows_sys::Win32::Storage::FileSystem::GetDiskFreeSpaceExW;
        let resolved = fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
        let mut root = None;
        for ancestor in resolved.ancestors() {
            let text = ancestor.to_string_lossy();
            if text.len() >= 3 && text.as_bytes()[1] == b':' {
                root = Some(format!("{}\\", &text[..2]));
            }
            if ancestor.parent().is_none() {
                break;
            }
        }
        let root = root?;
        let wide: Vec<u16> = std::ffi::OsStr::new(&root)
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let mut avail = 0u64;
        let mut total = 0u64;
        let mut free = 0u64;
        if unsafe { GetDiskFreeSpaceExW(wide.as_ptr(), &mut avail, &mut total, &mut free) } == 0 {
            return None;
        }
        let _ = free;
        if total == 0 {
            None
        } else {
            Some((total, avail))
        }
    }
    #[cfg(not(any(unix, windows)))]
    {
        let _ = path;
        None
    }
}

#[cfg(unix)]
fn format_mode(meta: &fs::Metadata) -> String {
    use std::os::unix::fs::PermissionsExt;
    let mode = meta.permissions().mode();
    format_unix_mode(mode)
}

#[cfg(not(unix))]
fn format_mode(_meta: &fs::Metadata) -> String {
    "—".into()
}

pub fn format_unix_permissions(mode: u32) -> String {
    const BITS: [(u32, char); 9] = [
        (0o400, 'r'),
        (0o200, 'w'),
        (0o100, 'x'),
        (0o040, 'r'),
        (0o020, 'w'),
        (0o010, 'x'),
        (0o004, 'r'),
        (0o002, 'w'),
        (0o001, 'x'),
    ];
    let mut s = String::with_capacity(9);
    for (bit, ch) in BITS {
        let set = mode & bit != 0;
        let special = match bit {
            0o100 => mode & 0o4000 != 0,
            0o010 => mode & 0o2000 != 0,
            0o001 => mode & 0o1000 != 0,
            _ => false,
        };
        s.push(match (ch, set, special) {
            ('x', true, true) => 's',
            ('x', false, true) => 'S',
            (c, true, _) => c,
            (_, false, _) => '-',
        });
    }
    s
}

pub fn format_unix_mode(mode: u32) -> String {
    format!("{} ({:o})", format_unix_permissions(mode), mode & 0o7777)
}

pub fn format_time(t: Option<SystemTime>) -> String {
    let Some(ts) = t else {
        return "—".into();
    };
    let Ok(dur) = ts.duration_since(SystemTime::UNIX_EPOCH) else {
        return "—".into();
    };
    let secs = dur.as_secs();
    // UTC wall time without extra deps
    let days = secs / 86400;
    let time = secs % 86400;
    let h = time / 3600;
    let m = (time % 3600) / 60;
    let s = time % 60;
    let (y, mo, d) = epoch_days_to_ymd(days);
    format!("{y:04}-{mo:02}-{d:02} {h:02}:{m:02}:{s:02} UTC")
}

fn epoch_days_to_ymd(mut days: u64) -> (u64, u64, u64) {
    // Algorithm from civil date conversion (simplified Gregorian)
    days += 719468;
    let era = days / 146097;
    let doe = days % 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let mo = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = if mp < 10 { y } else { y + 1 };
    (y, mo, d)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_symbolic_permissions_and_special_bits() {
        assert_eq!(format_unix_permissions(0o644), "rw-r--r--");
        assert_eq!(format_unix_permissions(0o755), "rwxr-xr-x");
        assert_eq!(format_unix_permissions(0o4755), "rwsr-xr-x");
        assert_eq!(format_unix_mode(0o640), "rw-r----- (640)");
    }

    #[cfg(unix)]
    #[test]
    fn local_info_and_disk_usage_report_unix_metadata() {
        use std::os::unix::fs::PermissionsExt;
        let path = std::env::temp_dir().join(format!("rsterm-entry-info-{}", std::process::id()));
        fs::write(&path, b"hello").expect("write temp file");
        fs::set_permissions(&path, fs::Permissions::from_mode(0o640)).expect("chmod temp file");
        let info = local_entry_info(&path).expect("entry info");
        assert_eq!(info.permissions, "rw-r----- (640)");
        assert_eq!(info.mode, Some(0o640));
        assert!(!info.owner.is_empty());
        assert!(!info.group.is_empty());
        assert!(info.can_chmod);
        assert!(local_disk_usage(&path).is_some());
        let _ = fs::remove_file(&path);
    }
}
