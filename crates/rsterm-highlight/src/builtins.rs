//! Built-in regex syntax providers matching the editor's original language set.

use regex::{Regex, RegexBuilder};
use std::sync::OnceLock;

use crate::{SyntaxProvider, SyntaxRegistry, SyntaxToken, TokenKind};

const LOG_PATTERNS: [&str; 5] = [
    r"\b(?:ERROR|ERR|FAIL(?:ED|URE)?|FATAL|CRITICAL|PANIC|EXCEPTION)\b",
    r"\b(?:WARN(?:ING)?|TIMEOUT|RETRY)\b",
    r"\b(?:SUCCESS(?:FUL(?:LY)?)?|OK|PASS(?:ED)?|SUCCEEDED)\b",
    r"\b(?:INFO|NOTICE|LOG)\b",
    r"\b(?:DEBUG|TRACE)\b",
];

const LOG_KINDS: [TokenKind; 5] = [
    TokenKind::LogError,
    TokenKind::LogWarning,
    TokenKind::LogSuccess,
    TokenKind::LogInfo,
    TokenKind::LogDebug,
];

const COMMON_C_COMMENT: &str = r"//[^\n]*|/\*[\s\S]*?\*/";

const RUST_KEYWORDS: &[&str] = &[
    "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern",
    "false", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub",
    "ref", "return", "self", "Self", "static", "struct", "super", "trait", "true", "type",
    "unsafe", "use", "where", "while",
];

const PYTHON_KEYWORDS: &[&str] = &[
    "and", "as", "assert", "async", "await", "break", "class", "continue", "def", "del", "elif",
    "else", "except", "False", "finally", "for", "from", "global", "if", "import", "in", "is",
    "lambda", "None", "nonlocal", "not", "or", "pass", "raise", "return", "True", "try", "while",
    "with", "yield",
];

const JS_KEYWORDS: &[&str] = &[
    "async",
    "await",
    "break",
    "case",
    "catch",
    "class",
    "const",
    "continue",
    "default",
    "delete",
    "do",
    "else",
    "export",
    "extends",
    "false",
    "finally",
    "for",
    "from",
    "function",
    "if",
    "import",
    "in",
    "instanceof",
    "let",
    "new",
    "null",
    "of",
    "return",
    "static",
    "super",
    "switch",
    "this",
    "throw",
    "true",
    "try",
    "typeof",
    "undefined",
    "var",
    "void",
    "while",
    "with",
    "yield",
];

const C_FAMILY_KEYWORDS: &[&str] = &[
    "auto",
    "bool",
    "break",
    "case",
    "catch",
    "char",
    "class",
    "const",
    "continue",
    "default",
    "do",
    "double",
    "else",
    "enum",
    "extends",
    "false",
    "final",
    "float",
    "for",
    "func",
    "if",
    "implements",
    "import",
    "int",
    "interface",
    "long",
    "namespace",
    "new",
    "null",
    "nullptr",
    "package",
    "private",
    "protected",
    "public",
    "return",
    "short",
    "static",
    "struct",
    "super",
    "switch",
    "this",
    "throw",
    "true",
    "try",
    "type",
    "typedef",
    "unsigned",
    "var",
    "void",
    "volatile",
    "while",
];

const SHELL_KEYWORDS: &[&str] = &[
    "case", "do", "done", "elif", "else", "esac", "fi", "for", "function", "if", "in", "local",
    "return", "select", "then", "until", "while", "export", "readonly",
];

/// Regex-based provider for one language. External code can register additional
/// instances through [`SyntaxRegistry::register`].
pub struct RegexSyntaxProvider {
    id: String,
    extensions: Vec<String>,
    pattern: Regex,
    group_kinds: Vec<TokenKind>,
}

impl RegexSyntaxProvider {
    pub fn try_new(
        id: impl Into<String>,
        extensions: &[&str],
        keywords: &[&str],
        comment_pattern: &str,
        log_highlighting: bool,
        match_case: bool,
    ) -> Result<Self, String> {
        let id = id.into();
        let mut parts = Vec::new();
        let mut kinds = Vec::new();
        if !comment_pattern.is_empty() {
            parts.push(format!("({comment_pattern})"));
            kinds.push(TokenKind::Comment);
        }
        parts.push(r#"("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|`(?:[^`\\]|\\.)*`)"#.to_string());
        kinds.push(TokenKind::String);
        parts.push(r"(\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b)".to_string());
        kinds.push(TokenKind::Number);
        if log_highlighting {
            for pattern in LOG_PATTERNS {
                parts.push(format!("({pattern})"));
            }
            kinds.extend(LOG_KINDS);
        }
        parts.push(r"([\[\]\(\)\{\}])".to_string());
        kinds.push(TokenKind::Bracket);
        if !keywords.is_empty() {
            let keywords = keywords
                .iter()
                .map(|keyword| regex::escape(keyword))
                .collect::<Vec<_>>()
                .join("|");
            parts.push(format!(r"(\b(?:{keywords})\b)"));
            kinds.push(TokenKind::Keyword);
        }
        parts.push(r"(=>|->|::|==|!=|<=|>=|&&|\|\||\?\?|[+\-*/%=<>!&|^~?:]+)".to_string());
        kinds.push(TokenKind::Operator);
        let pattern = parts.join("|");
        let pattern = RegexBuilder::new(&pattern)
            .case_insensitive(!match_case)
            .build()
            .map_err(|e| format!("invalid syntax pattern for {id}: {e}"))?;
        Ok(Self {
            id,
            extensions: extensions.iter().map(|ext| (*ext).to_string()).collect(),
            pattern,
            group_kinds: kinds,
        })
    }

    fn supports_extension(&self, lower_name: &str) -> bool {
        self.extensions.iter().any(|ext| {
            if ext == "*" {
                return !lower_name.contains('.');
            }
            if ext.starts_with('.') {
                lower_name.ends_with(ext)
            } else {
                lower_name == ext
            }
        })
    }
}

impl SyntaxProvider for RegexSyntaxProvider {
    fn id(&self) -> &str {
        &self.id
    }

    fn supports(&self, file_name: &str) -> bool {
        let lower = file_name.to_ascii_lowercase();
        if self.supports_extension(&lower) {
            return true;
        }
        // Fallback providers use `*` as a catch-all extension.
        self.extensions.iter().any(|ext| ext == "*")
    }

    fn tokenize(&self, text: &str, emit: &mut dyn FnMut(SyntaxToken) -> bool) {
        let mut last_byte = 0usize;
        let mut utf16_offset = 0u32;
        for captures in self.pattern.captures_iter(text) {
            let Some(full) = captures.get(0) else {
                continue;
            };
            let mut kind = None;
            for (group_index, group_kind) in self.group_kinds.iter().enumerate() {
                if captures.get(group_index + 1).is_some() {
                    kind = Some(*group_kind);
                    break;
                }
            }
            let Some(kind) = kind else {
                continue;
            };
            let byte_start = full.start();
            let byte_end = full.end();
            if byte_start > last_byte
                && let Some(prefix) = text.get(last_byte..byte_start)
            {
                utf16_offset = utf16_offset.saturating_add(prefix.encode_utf16().count() as u32);
            }
            let start = utf16_offset;
            if let Some(token) = text.get(byte_start..byte_end) {
                utf16_offset = utf16_offset.saturating_add(token.encode_utf16().count() as u32);
            }
            last_byte = byte_end;
            if !emit(SyntaxToken {
                start,
                end: utf16_offset,
                kind,
            }) {
                break;
            }
        }
    }
}

fn provider(
    id: &str,
    extensions: &[&str],
    keywords: &[&str],
    comment_pattern: &str,
    log_highlighting: bool,
    match_case: bool,
) -> std::sync::Arc<dyn SyntaxProvider> {
    std::sync::Arc::new(
        RegexSyntaxProvider::try_new(
            id,
            extensions,
            keywords,
            comment_pattern,
            log_highlighting,
            match_case,
        )
        .expect("built-in syntax pattern must compile"),
    )
}

/// Tokenize one terminal/log line using the same fallback rules as the
/// editor's `log` provider (comments, strings, numbers, severity words,
/// brackets and operators). Used by the terminal core to store per-cell
/// auto-colors exactly once when a row is written.
pub fn tokenize_log_line(text: &str, emit: &mut dyn FnMut(SyntaxToken) -> bool) {
    static LOG_PROVIDER: OnceLock<RegexSyntaxProvider> = OnceLock::new();
    let provider = LOG_PROVIDER.get_or_init(|| {
        RegexSyntaxProvider::try_new("log", &["*"], &[], COMMON_C_COMMENT, true, false)
            .expect("built-in log syntax pattern must compile")
    });
    provider.tokenize(text, emit);
}

/// Register all built-in language providers in priority order.
pub fn register_builtin_providers(registry: &SyntaxRegistry) {
    registry.register_fallback(provider("log", &["*"], &[], COMMON_C_COMMENT, true, false));
    // `register` prepends, so insert from lowest to highest priority.
    let builtins = [
        provider(
            "config",
            &[".toml", ".yaml", ".yml", ".ini", ".conf", ".env"],
            &["true", "false", "null"],
            r"#[^\n]*",
            false,
            true,
        ),
        provider(
            "json",
            &[".json"],
            &["true", "false", "null"],
            COMMON_C_COMMENT,
            false,
            true,
        ),
        provider(
            "shell",
            &[".sh", ".bash", ".zsh", ".fish"],
            SHELL_KEYWORDS,
            r"#[^\n]*",
            false,
            true,
        ),
        provider(
            "c-family",
            &[
                ".c", ".h", ".cc", ".cpp", ".cxx", ".hpp", ".cs", ".java", ".kt", ".kts", ".go",
                ".swift",
            ],
            C_FAMILY_KEYWORDS,
            COMMON_C_COMMENT,
            false,
            true,
        ),
        provider(
            "javascript",
            &[".js", ".jsx", ".ts", ".tsx", ".mjs", ".cjs"],
            JS_KEYWORDS,
            COMMON_C_COMMENT,
            false,
            true,
        ),
        provider(
            "python",
            &[".py", ".pyi"],
            PYTHON_KEYWORDS,
            r"#[^\n]*",
            false,
            true,
        ),
        provider(
            "rust",
            &[".rs"],
            RUST_KEYWORDS,
            COMMON_C_COMMENT,
            false,
            true,
        ),
    ];
    for item in builtins {
        registry.register(item);
    }
}
