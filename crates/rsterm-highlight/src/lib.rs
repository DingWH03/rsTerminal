//! Extensible background syntax highlighting for text-editor pages.
//!
//! Providers implement [`SyntaxProvider`] and are registered in a shared
//! [`SyntaxRegistry`] keyed by file name. [`HighlightHandle`] runs a provider
//! on a dedicated worker thread and publishes UTF-16 token spans to an
//! append-only cache so the UI can query visible ranges without blocking.

mod builtins;
mod palette;
mod worker;

pub use builtins::{RegexSyntaxProvider, register_builtin_providers, tokenize_log_line};
pub use palette::SyntaxPalette;
pub use worker::{HighlightHandle, HighlightSnapshot, HighlightSpan};

use std::sync::{Arc, RwLock, RwLockReadGuard, RwLockWriteGuard};

fn read_recover<T>(lock: &RwLock<T>) -> RwLockReadGuard<'_, T> {
    lock.read()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

fn write_recover<T>(lock: &RwLock<T>) -> RwLockWriteGuard<'_, T> {
    lock.write()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

/// Semantic token categories shared with the Flutter palette.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TokenKind {
    Keyword,
    TypeName,
    String,
    Comment,
    Number,
    Operator,
    Bracket,
    Key,
    LogError,
    LogWarning,
    LogInfo,
    LogSuccess,
    LogDebug,
}

impl TokenKind {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Keyword => "keyword",
            Self::TypeName => "typeName",
            Self::String => "string",
            Self::Comment => "comment",
            Self::Number => "number",
            Self::Operator => "operator",
            Self::Bracket => "bracket",
            Self::Key => "key",
            Self::LogError => "logError",
            Self::LogWarning => "logWarning",
            Self::LogInfo => "logInfo",
            Self::LogSuccess => "logSuccess",
            Self::LogDebug => "logDebug",
        }
    }
}

/// One emitted syntax token (UTF-16 offsets relative to the tokenized text).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SyntaxToken {
    pub start: u32,
    pub end: u32,
    pub kind: TokenKind,
}

/// A language provider. Built-ins use regular expressions; plugins/LSPs can
/// register additional providers implementing this trait.
pub trait SyntaxProvider: Send + Sync {
    fn id(&self) -> &str;

    fn supports(&self, file_name: &str) -> bool;

    /// Tokenize `text` and emit tokens in ascending order. Returning `false`
    /// from `emit` asks the provider to stop early (for cancellation/size caps).
    fn tokenize(&self, text: &str, emit: &mut dyn FnMut(SyntaxToken) -> bool);
}

/// Thread-safe registry of syntax providers.
#[derive(Default)]
pub struct SyntaxRegistry {
    providers: RwLock<Vec<Arc<dyn SyntaxProvider>>>,
    fallback: RwLock<Option<Arc<dyn SyntaxProvider>>>,
    builtins_registered: RwLock<bool>,
}

impl SyntaxRegistry {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn register(&self, provider: Arc<dyn SyntaxProvider>) {
        let mut providers = write_recover(&self.providers);
        providers.retain(|existing| existing.id() != provider.id());
        providers.insert(0, provider);
    }

    pub fn register_fallback(&self, provider: Arc<dyn SyntaxProvider>) {
        *write_recover(&self.fallback) = Some(provider);
    }

    pub fn register_builtins_if_needed(&self) {
        let mut registered = write_recover(&self.builtins_registered);
        if *registered {
            return;
        }
        register_builtin_providers(self);
        *registered = true;
    }

    pub fn for_file(&self, file_name: &str) -> Option<Arc<dyn SyntaxProvider>> {
        self.register_builtins_if_needed();
        let providers = read_recover(&self.providers);
        for provider in providers.iter() {
            if provider.supports(file_name) {
                return Some(Arc::clone(provider));
            }
        }
        read_recover(&self.fallback).clone()
    }
}

/// Process-wide default syntax registry.
pub fn global_registry() -> &'static SyntaxRegistry {
    static REGISTRY: std::sync::OnceLock<SyntaxRegistry> = std::sync::OnceLock::new();
    REGISTRY.get_or_init(SyntaxRegistry::new)
}
