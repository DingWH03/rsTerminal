//! Cross-platform helpers (Linux, macOS, Windows, Android).
//!
//! UI-framework agnostic: the Flutter bridge and headless runtime use this
//! crate; no egui / winit types are exposed.

use std::sync::OnceLock;

pub use serial::SerialDevice;

pub(crate) mod ble;
pub mod dnd;
pub mod open;
pub(crate) mod process;
pub(crate) mod serial;
pub(crate) mod shell;

#[cfg(target_os = "android")]
mod android;
#[cfg(target_os = "android")]
pub use android::init_android_ble;
#[cfg(not(target_os = "android"))]
mod desktop;

/// Each method has a default implementation returning a safe / unsupported
/// value, so platforms only override what they actually support.
pub trait Platform: Send + Sync + std::fmt::Debug {
    fn local_user_at_host(&self) -> String;
    fn ssh_user_at_host(&self, user: &str, host: &str) -> String;
    fn title_is_idle_host(&self, title: &str, user_at_host: &str) -> bool;
    fn truncate_label(&self, s: &str, max_chars: usize) -> String;

    fn default_shell(&self) -> String {
        "sh".into()
    }
    fn foreground_command(&self, _shell_pid: Option<u32>) -> Option<String> {
        None
    }
    #[allow(unused_variables)]
    fn foreground_process_pid(&self, shell_pid: u32) -> Option<u32> {
        None
    }

    fn enumerate_serial_ports(&self) -> Vec<SerialDevice>;
    fn scan_ble_devices(&self) -> Result<Vec<String>, String>;

    fn supports_local_terminal(&self) -> bool;
    fn supports_ble(&self) -> bool;
    fn supports_serial(&self) -> bool;

    fn has_bluetooth_access(&self) -> bool {
        true
    }
    fn request_bluetooth_access(&self) {}
    fn ensure_btleplug_ready(&self) -> Result<(), String> {
        Ok(())
    }
}

static PLATFORM: OnceLock<Box<dyn Platform>> = OnceLock::new();

/// Call once at startup before any other platform function.
pub fn init_platform() {
    #[cfg(not(target_os = "android"))]
    {
        let p: Box<dyn Platform> = Box::new(desktop::DesktopPlatform);
        PLATFORM.set(p).expect("platform already initialised");
    }
    #[cfg(target_os = "android")]
    {
        panic!("use init_android_headless_platform() on Android");
    }
}

/// Headless Android initialisation for Flutter (no winit / NativeActivity).
///
/// Android BLE scan needs a Flutter plugin to initialize btleplug's Java class
/// loader; until then [`Platform::scan_ble_devices`] returns an error.
#[cfg(target_os = "android")]
pub fn init_android_headless_platform() {
    let _ = PLATFORM.set(Box::new(android::AndroidPlatform));
}

/// Retrieve the current platform implementation.
pub fn get() -> &'static dyn Platform {
    match PLATFORM.get() {
        Some(b) => &**b,
        None => panic!("platform not initialised – call platform::init_platform() early"),
    }
}
