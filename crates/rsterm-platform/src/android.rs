//! Android platform implementation.
//!
//! Flutter owns the Activity and runtime permissions. BLE uses btleplug's
//! Android backend; its Java classes are bundled into the APK and the Rust
//! JNI entry point initializes its global JVM/class cache once on app startup.

use std::sync::atomic::{AtomicBool, Ordering};

use crate::Platform;
use crate::process;
use crate::serial::{self, SerialDevice};

static BLE_READY: AtomicBool = AtomicBool::new(false);

/// Called from the JNI entry point in `rust_lib_rsterm` with a JNIEnv that has
/// the app class loader, which lets btleplug cache the Android Java classes.
pub fn init_android_ble(env: &mut jni::Env<'_>) -> Result<(), String> {
    if BLE_READY.load(Ordering::Acquire) {
        return Ok(());
    }
    // btleplug's Android backend resolves its Java classes by JNI name. Guard
    // against a missing/obfuscated class before calling into btleplug so a bad
    // build degrades to "BLE unavailable" instead of aborting app startup.
    if env
        .find_class(jni::jni_str!(
            "com/nonpolynomial/btleplug/android/impl/Adapter"
        ))
        .is_err()
    {
        env.exception_clear();
        return Err(
            "BLE Android classes are missing from this build (check proguard rules)".into(),
        );
    }
    btleplug::platform::init(env).map_err(|e| e.to_string())?;
    BLE_READY.store(true, Ordering::Release);
    Ok(())
}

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

    fn default_shell(&self) -> String {
        crate::shell::default_shell()
    }

    fn supports_local_terminal(&self) -> bool {
        true
    }

    fn enumerate_serial_ports(&self) -> Vec<SerialDevice> {
        serial::enumerate_serial_ports()
    }

    fn scan_ble_devices(&self) -> Result<Vec<String>, String> {
        self.ensure_btleplug_ready()?;
        crate::ble::scan_ble_devices_blocking()
    }

    fn supports_ble(&self) -> bool {
        true
    }

    fn supports_serial(&self) -> bool {
        true
    }

    fn has_bluetooth_access(&self) -> bool {
        BLE_READY.load(Ordering::Acquire)
    }

    fn ensure_btleplug_ready(&self) -> Result<(), String> {
        if BLE_READY.load(Ordering::Acquire) {
            Ok(())
        } else {
            Err("Android BLE plugin is not initialized yet; restart the app or check Bluetooth permissions".into())
        }
    }
}
