//! Android platform implementation.
//!
//! Flutter owns the Activity, permissions, IME and BLE Java integration.
//! This core implementation supports process identity, serial / device nodes
//! and reports BLE as unavailable until a Flutter plugin initializes btleplug.

use crate::Platform;
use crate::process;
use crate::serial::{self, SerialDevice};

#[derive(Debug)]
pub struct AndroidPlatform;

impl Platform for AndroidPlatform {
    fn local_user_at_host(&self) -> String {
        process::local_user_at_host()
    }

    fn ssh_user_at_host(&self, user: &str, host: &str) -> String {
        process::ssh_user_at_host(user, host)
    }

    fn title_is_idle_host(&self, title: &str, user_at_host: &str) -> bool {
        process::title_is_idle_host(title, user_at_host)
    }

    fn truncate_label(&self, s: &str, max_chars: usize) -> String {
        process::truncate_label(s, max_chars)
    }

    fn supports_local_terminal(&self) -> bool {
        false
    }

    fn enumerate_serial_ports(&self) -> Vec<SerialDevice> {
        serial::enumerate_serial_ports()
    }

    fn scan_ble_devices(&self) -> Result<Vec<String>, String> {
        Err("BLE on Android requires the Flutter platform plugin".into())
    }

    fn supports_ble(&self) -> bool {
        true
    }

    fn supports_serial(&self) -> bool {
        true
    }

    fn has_bluetooth_access(&self) -> bool {
        false
    }

    fn ensure_btleplug_ready(&self) -> Result<(), String> {
        Err("BLE on Android requires the Flutter platform plugin".into())
    }
}
