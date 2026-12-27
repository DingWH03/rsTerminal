//! Open files with the operating system's default application or chooser.

use std::path::Path;
use std::process::{Command, Stdio};

pub fn open_file(path: &Path, choose_app: bool) -> Result<(), String> {
    let path_str = path.to_string_lossy();

    #[cfg(target_os = "android")]
    {
        let _ = (path, choose_app);
        return Err("Opening files with external apps is not supported on Android".into());
    }

    #[cfg(windows)]
    {
        use std::os::windows::ffi::OsStrExt;
        use windows_sys::Win32::UI::Shell::ShellExecuteW;
        use windows_sys::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;

        if choose_app {
            let mut cmd = Command::new("rundll32.exe");
            cmd.arg("shell32.dll,OpenAs_RunDLL").arg(path_str.as_ref());
            return spawn_detached(&mut cmd);
        }
        let path_wide: Vec<u16> = path
            .as_os_str()
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let verb: Vec<u16> = "open\0".encode_utf16().collect();
        let result = unsafe {
            ShellExecuteW(
                std::ptr::null_mut(),
                verb.as_ptr(),
                path_wide.as_ptr(),
                std::ptr::null(),
                std::ptr::null(),
                SW_SHOWNORMAL,
            )
        };
        if result as isize <= 32 {
            return Err(format!(
                "Failed to open file with default application ({})",
                result as isize
            ));
        }
        return Ok(());
    }

    #[cfg(target_os = "macos")]
    {
        let _ = choose_app;
        let mut cmd = Command::new("open");
        cmd.arg(path_str.as_ref());
        return spawn_detached(&mut cmd);
    }

    #[cfg(all(unix, not(target_os = "macos"), not(target_os = "android")))]
    {
        // Linux has no standard "Open With" chooser command; xdg-open uses the
        // desktop default application. Fall back to gio when xdg-open is absent.
        let _ = choose_app;
        let mut cmd = Command::new("xdg-open");
        cmd.arg(path_str.as_ref());
        if let Err(e) = spawn_detached(&mut cmd) {
            let mut gio = Command::new("gio");
            gio.args(["open", path_str.as_ref()]);
            return spawn_detached(&mut gio).map_err(|_| e);
        }
        Ok(())
    }

    #[cfg(not(any(unix, windows)))]
    {
        let _ = (path_str, choose_app);
        Err("Opening files with external apps is not supported on this platform".into())
    }
}

#[cfg(not(target_os = "android"))]
fn spawn_detached(cmd: &mut Command) -> Result<(), String> {
    cmd.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    let mut child = cmd.spawn().map_err(|e| e.to_string())?;
    std::thread::spawn(move || {
        let _ = child.wait();
    });
    Ok(())
}

/// Validate that a URL uses an allowed external scheme before launch.
pub fn validate_external_url(url: &str) -> Result<(), String> {
    if url.is_empty() || url.len() > 4096 {
        return Err("Invalid URL".to_string());
    }
    if url.chars().any(|ch| ch.is_control()) {
        return Err("URL contains control characters".to_string());
    }
    let url = url.trim();
    let Some((scheme, rest)) = url.split_once(':') else {
        return Err("URL is missing a scheme".to_string());
    };
    if rest.trim().is_empty() {
        return Err("URL is empty".to_string());
    }
    let scheme = scheme.to_ascii_lowercase();
    match scheme.as_str() {
        "http" | "https" => {
            let Some(after_slashes) = rest.strip_prefix("//") else {
                return Err("URL is missing a host".to_string());
            };
            let authority = after_slashes
                .split(['/', '?', '#'])
                .next()
                .unwrap_or_default();
            if authority.trim().is_empty() {
                return Err("URL is missing a host".to_string());
            }
            Ok(())
        }
        "mailto" => Ok(()),
        _ => Err(format!("Unsupported URL scheme: {scheme}")),
    }
}

/// Open an http(s)/mailto URL with the operating system's default handler.
pub fn open_url(url: &str) -> Result<(), String> {
    validate_external_url(url)?;
    let url = url.trim();
    #[cfg(target_os = "android")]
    {
        let _ = url;
        return Err("Opening links is not supported in this Android build".into());
    }
    #[cfg(windows)]
    {
        use std::os::windows::ffi::OsStrExt;
        use windows_sys::Win32::UI::Shell::ShellExecuteW;
        use windows_sys::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;
        let wide: Vec<u16> = std::ffi::OsStr::new(url)
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let verb: Vec<u16> = "open\0".encode_utf16().collect();
        let result = unsafe {
            ShellExecuteW(
                std::ptr::null_mut(),
                verb.as_ptr(),
                wide.as_ptr(),
                std::ptr::null(),
                std::ptr::null(),
                SW_SHOWNORMAL,
            )
        };
        if result as isize <= 32 {
            return Err(format!("Failed to open URL ({})", result as isize));
        }
        return Ok(());
    }
    #[cfg(target_os = "macos")]
    {
        let mut cmd = Command::new("open");
        cmd.arg(url);
        return spawn_detached(&mut cmd);
    }
    #[cfg(all(unix, not(target_os = "macos"), not(target_os = "android")))]
    {
        let mut cmd = Command::new("xdg-open");
        cmd.arg(url);
        if let Err(e) = spawn_detached(&mut cmd) {
            let mut gio = Command::new("gio");
            gio.args(["open", url]);
            return spawn_detached(&mut gio).map_err(|_| e);
        }
        Ok(())
    }
    #[cfg(not(any(unix, windows)))]
    {
        let _ = url;
        Err("Opening links is not supported on this platform".into())
    }
}

#[cfg(test)]
mod tests {
    use super::validate_external_url;

    #[test]
    fn validates_external_url_schemes() {
        assert!(validate_external_url("https://example.com/path?q=1").is_ok());
        assert!(validate_external_url("http://localhost:8080").is_ok());
        assert!(validate_external_url("mailto:user@example.com").is_ok());
        assert!(validate_external_url("javascript:alert(1)").is_err());
        assert!(validate_external_url("file:///etc/passwd").is_err());
        assert!(validate_external_url("https://example.com/\n").is_err());
        assert!(validate_external_url("https://").is_err());
        assert!(validate_external_url("mailto:   ").is_err());
        assert!(validate_external_url("").is_err());
    }
}
