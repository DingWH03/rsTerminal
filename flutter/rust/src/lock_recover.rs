//! Poison-tolerant mutex helper shared by the Flutter engine state.

use std::sync::{Mutex, MutexGuard};

pub(crate) trait LockRecover<T> {
    fn lock_recover(&self) -> MutexGuard<'_, T>;
}

impl<T> LockRecover<T> for Mutex<T> {
    fn lock_recover(&self) -> MutexGuard<'_, T> {
        match self.lock() {
            Ok(guard) => guard,
            Err(poisoned) => {
                log::warn!("mutex poisoned; recovering inner state");
                poisoned.into_inner()
            }
        }
    }
}
