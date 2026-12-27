//! JNI entry point for btleplug's Android backend.
//!
//! `MainActivity` loads `librust_lib_rsterm` and calls `initBtleplug()` so JNI
//! class lookups happen on an app-class-loader thread before any Rust worker
//! thread tries to use the BLE Java classes.

use jni::EnvUnowned;
use jni::errors::ThrowRuntimeExAndDefault;
use jni::jni_str;
use jni::objects::JObject;
use jni::strings::JNIString;
use jni::sys::{JNI_FALSE, JNI_TRUE, jboolean};

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_dingvero_rsterminal_MainActivity_initBtleplug<'local>(
    mut unowned_env: EnvUnowned<'local>,
    _this: JObject<'local>,
) -> jboolean {
    unowned_env
        .with_env(|env| -> jni::errors::Result<jboolean> {
            match rsterm_platform::init_android_ble(env) {
                Ok(()) => {
                    log::info!("btleplug Android backend initialized");
                    Ok(JNI_TRUE)
                }
                Err(e) => {
                    log::error!("btleplug Android init failed: {e}");
                    let _ = env.throw_new(
                        jni_str!("java/lang/RuntimeException"),
                        JNIString::from(format!("btleplug init failed: {e}")),
                    );
                    Ok(JNI_FALSE)
                }
            }
        })
        .resolve::<ThrowRuntimeExAndDefault>()
}
