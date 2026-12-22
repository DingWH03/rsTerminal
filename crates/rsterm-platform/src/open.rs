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
