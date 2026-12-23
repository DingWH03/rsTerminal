import 'package:flutter/services.dart' show TextSelection;

final RegExp _wordUnitPattern = RegExp(r'^[\p{L}\p{N}_]$', unicode: true);

bool _isWordAt(String text, int index) {
  if (index < 0 || index >= text.length) return false;
  final code = text.codeUnitAt(index);
  if (code >= 0xD800 && code <= 0xDBFF && index + 1 < text.length) {
    return _wordUnitPattern.hasMatch(text.substring(index, index + 2));
  }
  return _wordUnitPattern.hasMatch(text.substring(index, index + 1));
}

/// Computes all search highlight ranges in [text], matching the backend's
/// literal/regex/whole-word/case options. Returns UTF-16 offsets.
List<(int, int)> findSearchHighlightRanges(
  String text,
  String query, {
  required bool caseSensitive,
  required bool wholeWord,
  required bool regex,
  int limit = 4000,
}) {
  if (text.isEmpty || query.isEmpty) return const [];
  final pattern = regex ? query : RegExp.escape(query);
  final RegExp expression;
  try {
    expression = RegExp(pattern, caseSensitive: caseSensitive, unicode: true);
  } catch (_) {
    return const [];
  }
  final ranges = <(int, int)>[];
  for (final match in expression.allMatches(text)) {
    final start = match.start;
    final end = match.end;
    if (end <= start) continue;
    if (wholeWord &&
        ((start > 0 && _isWordAt(text, start - 1)) ||
            (end < text.length && _isWordAt(text, end)))) {
      continue;
    }
    ranges.add((start, end));
    if (ranges.length >= limit) break;
  }
  return ranges;
}

/// Derives an initial search query from the editor's current selection.
///
/// Returns `null` for collapsed/invalid/blank selections so callers keep the
/// previous query instead of clearing it unexpectedly.
String? searchQueryFromSelection(String text, TextSelection selection) {
  if (!selection.isValid || selection.isCollapsed) return null;
  final start = selection.start.clamp(0, text.length);
  final end = selection.end.clamp(start, text.length);
  if (start == end) return null;
  final selected = text.substring(start, end).trim();
  return selected.isEmpty ? null : selected;
}
