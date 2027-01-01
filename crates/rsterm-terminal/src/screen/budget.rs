//! Shared byte-budget accounting used by bounded memory domains.
//!
//! Each consumer (images, scrollback, ...) holds a lease against an engine-wide
//! [`ByteBudget`]; checks are O(1) and only lock a tiny accounting map.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};

#[derive(Debug)]
pub struct ByteBudget {
    limit_bytes: usize,
    inner: Mutex<ByteBudgetInner>,
}

#[derive(Debug)]
struct ByteBudgetInner {
    total_bytes: usize,
    by_owner: HashMap<u64, usize>,
    next_owner: u64,
}

pub(crate) struct ByteBudgetLease {
    pub(crate) budget: Arc<ByteBudget>,
    owner: u64,
}

impl ByteBudget {
    pub fn new(limit_bytes: usize) -> Arc<Self> {
        Arc::new(Self {
            limit_bytes,
            inner: Mutex::new(ByteBudgetInner {
                total_bytes: 0,
                by_owner: HashMap::new(),
                next_owner: 1,
            }),
        })
    }

    pub fn limit_bytes(&self) -> usize {
        self.limit_bytes
    }

    pub fn used_bytes(&self) -> usize {
        let inner = self
            .inner
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        inner.total_bytes
    }

    pub(crate) fn lease(self: &Arc<Self>) -> ByteBudgetLease {
        let owner = {
            let mut inner = self
                .inner
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner);
            let owner = inner.next_owner;
            inner.next_owner = owner.wrapping_add(1).max(1);
            inner.by_owner.insert(owner, 0);
            owner
        };
        ByteBudgetLease {
            budget: Arc::clone(self),
            owner,
        }
    }
}

impl ByteBudgetLease {
    pub(crate) fn try_add(&self, bytes: usize) -> bool {
        if bytes == 0 {
            return true;
        }
        let mut inner = self
            .budget
            .inner
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if inner.total_bytes.saturating_add(bytes) > self.budget.limit_bytes {
            return false;
        }
        inner.total_bytes += bytes;
        *inner.by_owner.entry(self.owner).or_insert(0) += bytes;
        true
    }

    pub(crate) fn sub(&self, bytes: usize) {
        if bytes == 0 {
            return;
        }
        let mut inner = self
            .budget
            .inner
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        inner.total_bytes = inner.total_bytes.saturating_sub(bytes);
        if let Some(owner_bytes) = inner.by_owner.get_mut(&self.owner) {
            *owner_bytes = owner_bytes.saturating_sub(bytes);
        }
    }
}

impl Drop for ByteBudgetLease {
    fn drop(&mut self) {
        let mut inner = self
            .budget
            .inner
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        if let Some(bytes) = inner.by_owner.remove(&self.owner) {
            inner.total_bytes = inner.total_bytes.saturating_sub(bytes);
        }
    }
}
