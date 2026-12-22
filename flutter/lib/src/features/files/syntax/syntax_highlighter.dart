import 'package:material_ui/material_ui.dart';

/// Semantic token categories used by built-in highlighters and future LSP /
/// plugin providers.
enum SyntaxTokenKind {
  keyword,
  typeName,
  string,
  comment,
  number,
  operator,
  bracket,
  key,
  logError,
  logWarning,
  logInfo,
  logSuccess,
  logDebug,
}

class SyntaxToken {
  const SyntaxToken(this.start, this.end, this.kind);

  final int start;
  final int end;
  final SyntaxTokenKind kind;
}

class SyntaxPalette {
  const SyntaxPalette({
    required this.keyword,
    required this.typeName,
    required this.string,
    required this.comment,
    required this.number,
    required this.operator,
    required this.bracket,
    required this.key,
    required this.logError,
    required this.logWarning,
    required this.logInfo,
    required this.logSuccess,
    required this.logDebug,
  });

  final Color keyword;
  final Color typeName;
  final Color string;
  final Color comment;
  final Color number;
  final Color operator;
  final Color bracket;
  final Color key;
  final Color logError;
  final Color logWarning;
  final Color logInfo;
  final Color logSuccess;
  final Color logDebug;

  factory SyntaxPalette.of(Brightness brightness) {
    if (brightness == Brightness.dark) {
      return const SyntaxPalette(
        keyword: Color(0xFFC792EA),
        typeName: Color(0xFF82AAFF),
        string: Color(0xFFC3E88D),
        comment: Color(0xFF7F8C98),
        number: Color(0xFFF78C6C),
        operator: Color(0xFF89DDFF),
        bracket: Color(0xFFFFCB6B),
        key: Color(0xFF82AAFF),
        logError: Color(0xFFFF6B6B),
        logWarning: Color(0xFFFFCB6B),
        logInfo: Color(0xFF82AAFF),
        logSuccess: Color(0xFF7EE787),
        logDebug: Color(0xFF9AA7B4),
      );
    }
    return const SyntaxPalette(
      keyword: Color(0xFF7C3AED),
      typeName: Color(0xFF1D4ED8),
      string: Color(0xFF15803D),
      comment: Color(0xFF6B7280),
      number: Color(0xFFC2410C),
      operator: Color(0xFF0E7490),
      bracket: Color(0xFFB45309),
      key: Color(0xFF1D4ED8),
      logError: Color(0xFFDC2626),
      logWarning: Color(0xFFB45309),
      logInfo: Color(0xFF2563EB),
      logSuccess: Color(0xFF15803D),
      logDebug: Color(0xFF6B7280),
    );
  }

  Color colorFor(SyntaxTokenKind kind) => switch (kind) {
    SyntaxTokenKind.keyword => keyword,
    SyntaxTokenKind.typeName => typeName,
    SyntaxTokenKind.string => string,
    SyntaxTokenKind.comment => comment,
    SyntaxTokenKind.number => number,
    SyntaxTokenKind.operator => operator,
    SyntaxTokenKind.bracket => bracket,
    SyntaxTokenKind.key => key,
    SyntaxTokenKind.logError => logError,
    SyntaxTokenKind.logWarning => logWarning,
    SyntaxTokenKind.logInfo => logInfo,
    SyntaxTokenKind.logSuccess => logSuccess,
    SyntaxTokenKind.logDebug => logDebug,
  };

  FontWeight? weightFor(SyntaxTokenKind kind) => switch (kind) {
    SyntaxTokenKind.keyword ||
    SyntaxTokenKind.logError ||
    SyntaxTokenKind.logWarning ||
    SyntaxTokenKind.logSuccess => FontWeight.w600,
    _ => null,
  };

  FontStyle? styleFor(SyntaxTokenKind kind) =>
      kind == SyntaxTokenKind.comment ? FontStyle.italic : null;
}

/// A syntax provider. Built-in providers are synchronous; future plugin/LSP
/// providers can populate a cache asynchronously and expose cached token spans
/// through the same interface without changing the editor widget.
abstract class SyntaxHighlighter {
  const SyntaxHighlighter();

  String get id;

  bool supports(String fileName);

  List<SyntaxToken> tokenize(String text);

  List<InlineSpan> highlight(
    String text, {
    required TextStyle baseStyle,
    required SyntaxPalette palette,
  }) {
    final tokens = tokenize(text);
    if (tokens.isEmpty) return [TextSpan(text: text, style: baseStyle)];
    final out = <InlineSpan>[];
    var cursor = 0;
    for (final token in tokens) {
      if (token.start < cursor || token.start >= text.length) continue;
      final start = token.start.clamp(0, text.length);
      final end = token.end.clamp(start, text.length);
      if (start > cursor) {
        out.add(
          TextSpan(text: text.substring(cursor, start), style: baseStyle),
        );
      }
      if (end > start) {
        out.add(
          TextSpan(
            text: text.substring(start, end),
            style: baseStyle.copyWith(
              color: palette.colorFor(token.kind),
              fontWeight: palette.weightFor(token.kind) ?? baseStyle.fontWeight,
              fontStyle: palette.styleFor(token.kind) ?? baseStyle.fontStyle,
            ),
          ),
        );
      }
      cursor = end;
    }
    if (cursor < text.length) {
      out.add(TextSpan(text: text.substring(cursor), style: baseStyle));
    }
    return out;
  }
}

/// Global registry for language highlighters. Plugins can register a provider
/// for custom extensions; an LSP integration can register a provider that
/// serves cached semantic tokens keyed by document/source text.
class SyntaxHighlighterRegistry {
  SyntaxHighlighterRegistry._();

  static final SyntaxHighlighterRegistry instance =
      SyntaxHighlighterRegistry._();

  final List<SyntaxHighlighter> _providers = [];
  SyntaxHighlighter? _fallback;

  void register(SyntaxHighlighter provider, {bool fallback = false}) {
    _providers.removeWhere((p) => p.id == provider.id);
    if (fallback) {
      _fallback = provider;
    } else {
      _providers.add(provider);
    }
  }

  SyntaxHighlighter? forFile(String fileName) {
    for (final provider in _providers) {
      if (provider.supports(fileName)) return provider;
    }
    return _fallback;
  }
}
