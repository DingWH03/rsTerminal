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

/// Maps a backend token kind name to its display category.
SyntaxTokenKind? syntaxTokenKindFromName(String name) => switch (name) {
  'keyword' => SyntaxTokenKind.keyword,
  'typeName' => SyntaxTokenKind.typeName,
  'string' => SyntaxTokenKind.string,
  'comment' => SyntaxTokenKind.comment,
  'number' => SyntaxTokenKind.number,
  'operator' => SyntaxTokenKind.operator,
  'bracket' => SyntaxTokenKind.bracket,
  'key' => SyntaxTokenKind.key,
  'logError' => SyntaxTokenKind.logError,
  'logWarning' => SyntaxTokenKind.logWarning,
  'logInfo' => SyntaxTokenKind.logInfo,
  'logSuccess' => SyntaxTokenKind.logSuccess,
  'logDebug' => SyntaxTokenKind.logDebug,
  _ => null,
};
