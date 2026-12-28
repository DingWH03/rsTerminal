import 'package:material_ui/material_ui.dart';

import '../../../rust/api/types.dart';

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

  factory SyntaxPalette.fromData(SyntaxPaletteData data) => SyntaxPalette(
    keyword: Color(data.keyword),
    typeName: Color(data.typeName),
    string: Color(data.string),
    comment: Color(data.comment),
    number: Color(data.number),
    operator: Color(data.operatorColor),
    bracket: Color(data.bracket),
    key: Color(data.key),
    logError: Color(data.logError),
    logWarning: Color(data.logWarning),
    logInfo: Color(data.logInfo),
    logSuccess: Color(data.logSuccess),
    logDebug: Color(data.logDebug),
  );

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
