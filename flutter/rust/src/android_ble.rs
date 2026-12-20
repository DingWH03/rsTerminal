//! JNI entry point for btleplug's Android backend.
//!
//! `MainActivity` loads `librust_lib_rsterm` and calls `initBtleplug()` so JNI
//! class lookups happen on an app-class-loader thread before any Rust worker
//! thread tries to use the BLE Java classes.

use jni::JNIEnv;
use jni::objects::JObject;
use jni::sys::{JNI_FALSE, JNI_TRUE, jboolean};

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_dingvero_rsterminal_MainActivity_initBtleplug(
    env: JNIEnv,
    _this: JObject,
) -> jboolean {
    match rsterm_platform::init_android_ble(&env) {
        Ok(()) => {
            log::info!("btleplug Android backend initialized");
            JNI_TRUE
        }
        Err(e) => {
            log::error!("btleplug Android init failed: {e}");
            let _ = env.throw_new(
                "java/lang/RuntimeException",
                format!("btleplug init failed: {e}"),
            );
            JNI_FALSE
        }
    }
}
