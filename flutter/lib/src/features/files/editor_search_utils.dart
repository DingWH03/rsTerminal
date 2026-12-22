import 'package:flutter/services.dart' show TextSelection;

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
