import 'dart:collection';

import 'package:material_ui/material_ui.dart';

import '../../rust/api/types.dart';
import '../files/syntax/syntax_highlighter.dart';

/// One token range produced by the terminal auto-highlighter.
class TerminalSyntaxSpan {
  const TerminalSyntaxSpan(this.start, this.end, this.kind);

  final int start;
  final int end;
  final SyntaxTokenKind kind;
}

/// Bounded LRU cache for auto-highlighting terminal rows.
///
/// Only visible rows are tokenized, and identical row strings are reused so a
/// static screen costs no regex work after its first paint. Dynamic output
/// stays bounded to [maxEntries].
class TerminalSyntaxCache {
  TerminalSyntaxCache._();

  static const int maxEntries = 2048;
  static final LinkedHashMap<String, List<TerminalSyntaxSpan>> _cache =
      LinkedHashMap<String, List<TerminalSyntaxSpan>>();

  static List<TerminalSyntaxSpan> tokenize(String text) {
    final cached = _cache.remove(text);
    if (cached != null) {
      _cache[text] = cached;
      return cached;
    }
    final spans = _tokenize(text);
    while (_cache.length >= maxEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[text] = spans;
    return spans;
  }

  @visibleForTesting
  static int get debugLength => _cache.length;

  @visibleForTesting
  static void debugClear() => _cache.clear();

  static final RegExp _pattern = RegExp(
    [
      // Comments (same fallback rules as the editor's log provider).
      r'//[^\n]*|/\*[\s\S]*?\*/',
      // Strings.
      r'''("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|`(?:[^`\\]|\\.)*`)''',
      // Numbers.
      r'(\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b)',
      // Log severities.
      r'(\b(?:ERROR|ERR|FAIL(?:ED|URE)?|FATAL|CRITICAL|PANIC|EXCEPTION)\b)',
      r'(\b(?:WARN(?:ING)?|TIMEOUT|RETRY)\b)',
      r'(\b(?:SUCCESS(?:FUL(?:LY)?)?|OK|PASS(?:ED)?|SUCCEEDED)\b)',
      r'(\b(?:INFO|NOTICE|LOG)\b)',
      r'(\b(?:DEBUG|TRACE)\b)',
      // Brackets and operators.
      r'([\[\]\(\)\{\}])',
      r'(=>|->|::|==|!=|<=|>=|&&|\|\||\?\?|[+\-*/%=<>!&|^~?:]+)',
    ].join('|'),
    caseSensitive: false,
  );

  static List<TerminalSyntaxSpan> _tokenize(String text) {
    final spans = <TerminalSyntaxSpan>[];
    for (final match in _pattern.allMatches(text)) {
      if (match.end <= match.start) continue;
      final SyntaxTokenKind kind;
      if (match.group(1) != null) {
        kind = SyntaxTokenKind.string;
      } else if (match.group(2) != null) {
        kind = SyntaxTokenKind.number;
      } else if (match.group(3) != null) {
        kind = SyntaxTokenKind.logError;
      } else if (match.group(4) != null) {
        kind = SyntaxTokenKind.logWarning;
      } else if (match.group(5) != null) {
        kind = SyntaxTokenKind.logSuccess;
      } else if (match.group(6) != null) {
        kind = SyntaxTokenKind.logInfo;
      } else if (match.group(7) != null) {
        kind = SyntaxTokenKind.logDebug;
      } else if (match.group(8) != null) {
        kind = SyntaxTokenKind.bracket;
      } else if (match.group(9) != null) {
        kind = SyntaxTokenKind.operator;
      } else {
        kind = SyntaxTokenKind.comment;
      }
      spans.add(TerminalSyntaxSpan(match.start, match.end, kind));
    }
    return spans;
  }
}

/// Picks the editor palette variant that has contrast against the terminal
/// profile background instead of blindly following the application theme.
Brightness terminalSyntaxBrightnessForBackground(int backgroundArgb) {
  final color = Color(0xFF000000 | (backgroundArgb & 0x00FFFFFF));
  return color.computeLuminance() > 0.5 ? Brightness.light : Brightness.dark;
}

/// Computes foreground overrides for terminal cells whose source SGR left the
/// foreground at the terminal default (flag bit 8 from the Rust frame
/// projection). Explicitly colored cells, continuation slots, reverse video
/// and blank cells are never overridden.
///
/// Callers should cache the returned list per frame revision and profile
/// background; [TerminalSurface] does so to keep repaints allocation-free.
/// Returns `null` when no cell on the visible frame needs coloring.
List<int>? terminalAutoForegrounds(TerminalFrame frame, Brightness brightness) {
  final rows = frame.rows;
  final cols = frame.cols;
  if (rows <= 0 || cols <= 0 || frame.cells.length < rows * cols) return null;
  final palette = SyntaxPalette.of(brightness);
  List<int>? overrides;

  for (var row = 0; row < rows; row++) {
    final rowBase = row * cols;
    var hasDefault = false;
    var lastNonSpace = -1;
    for (var col = 0; col < cols; col++) {
      final cell = frame.cells[rowBase + col];
      if (cell.code != 0 && cell.code != 32) lastNonSpace = col;
      if ((cell.flags & 0x80) == 0 &&
          (cell.flags & 0x100) != 0 &&
          (cell.flags & 0x10) == 0 &&
          cell.code != 0 &&
          cell.code != 32) {
        hasDefault = true;
      }
    }
    if (!hasDefault || lastNonSpace < 0) continue;

    final buffer = StringBuffer();
    final starts = List<int>.filled(cols, -1);
    final ends = List<int>.filled(cols, -1);
    var offset = 0;
    for (var col = 0; col <= lastNonSpace; col++) {
      final cell = frame.cells[rowBase + col];
      if ((cell.flags & 0x80) != 0) continue;
      final code = cell.code == 0 ? 32 : cell.code;
      final char = String.fromCharCode(code);
      starts[col] = offset;
      offset += char.length;
      ends[col] = offset;
      buffer.write(char);
    }
    final spans = TerminalSyntaxCache.tokenize(buffer.toString());
    if (spans.isEmpty) continue;

    var spanIndex = 0;
    for (var col = 0; col <= lastNonSpace; col++) {
      final cell = frame.cells[rowBase + col];
      if (starts[col] < 0 ||
          cell.code == 0 ||
          cell.code == 32 ||
          (cell.flags & 0x80) != 0 ||
          (cell.flags & 0x100) == 0 ||
          (cell.flags & 0x10) != 0) {
        continue;
      }
      final start = starts[col];
      final end = ends[col];
      while (spanIndex < spans.length && spans[spanIndex].end <= start) {
        spanIndex++;
      }
      if (spanIndex >= spans.length) break;
      final span = spans[spanIndex];
      if (span.start < end && span.end > start) {
        overrides ??= List<int>.filled(rows * cols, 0);
        overrides[rowBase + col] = palette.colorFor(span.kind).toARGB32();
      }
    }
  }
  return overrides;
}
