import 'package:material_ui/material_ui.dart';

import 'syntax_highlighter.dart';

class _StyledSlice {
  const _StyledSlice(this.start, this.end, this.style);

  final int start;
  final int end;
  final TextStyle? style;
}

/// Text controller that renders syntax-highlighted spans while preserving the
/// native editing, selection, IME and undo behavior of [TextField].
class HighlightingTextEditingController extends TextEditingController {
  HighlightingTextEditingController({
    super.text,
    required this.fileName,
    SyntaxPalette? lightPalette,
    SyntaxPalette? darkPalette,
  }) {
    _lightPalette = lightPalette;
    _darkPalette = darkPalette;
  }

  final String fileName;
  SyntaxPalette? _lightPalette;
  SyntaxPalette? _darkPalette;

  /// Update the palettes supplied by the Rust bootstrap. Clearing cached spans
  /// keeps theme switches immediate without duplicating color values in Dart.
  void setSyntaxPalettes({
    required SyntaxPalette light,
    required SyntaxPalette dark,
  }) {
    if (identical(_lightPalette, light) && identical(_darkPalette, dark)) {
      return;
    }
    _lightPalette = light;
    _darkPalette = dark;
    _cacheText = null;
    _cacheDark = null;
    _cacheBase = null;
    _cacheSpans = null;
    _cacheSearchText = null;
    _cacheSearchDark = null;
    _cacheSearchBase = null;
    _cacheSearchVersion = -1;
    _cacheSearchSpans = null;
    notifyListeners();
  }

  static const int maxHighlightChars = 2 * 1024 * 1024;
  static const int maxSyntaxSpans = 250000;

  /// When true the TextField renders plain text and a viewport painter draws
  /// syntax/search colors for only the visible lines.
  bool externalHighlight = false;

  int? _syntaxWindowStart;
  int? _syntaxWindowEnd;
  List<SyntaxToken> _syntaxTokens = const [];

  /// Replaces the syntax tokens rendered by this controller. Tokens use
  /// UTF-16 offsets relative to the controller's current text.
  void setSyntaxTokens(List<SyntaxToken> tokens) {
    if (_sameTokens(_syntaxTokens, tokens)) return;
    _syntaxTokens = tokens;
    _cacheText = null;
    _cacheSpans = null;
    _cacheSearchText = null;
    _cacheSearchSpans = null;
    _cacheSearchVersion = -1;
    notifyListeners();
  }

  bool _sameTokens(List<SyntaxToken> a, List<SyntaxToken> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].start != b[i].start ||
          a[i].end != b[i].end ||
          a[i].kind != b[i].kind) {
        return false;
      }
    }
    return true;
  }

  List<(int, int)> get searchRanges => _searchRanges;
  (int, int)? get currentSearchRange => _currentSearchRange;
  Color? get searchHighlightColor => _searchHighlightColor;
  Color? get currentSearchHighlightColor => _currentSearchHighlightColor;
  int get searchVersion => _searchHighlightVersion;

  /// Restricts syntax tokenization to the visible character window. The rest
  /// of the page stays a single plain span, so large files keep highlighting
  /// without building tens of thousands of styled runs.
  void setSyntaxWindow(int start, int end) {
    final length = text.length;
    final clampedStart = start.clamp(0, length);
    final clampedEnd = end.clamp(clampedStart, length);
    if (_syntaxWindowStart == clampedStart && _syntaxWindowEnd == clampedEnd) {
      return;
    }
    _syntaxWindowStart = clampedStart;
    _syntaxWindowEnd = clampedEnd;
    _cacheText = null;
    _cacheSpans = null;
    _cacheSearchText = null;
    _cacheSearchSpans = null;
    _cacheSearchVersion = -1;
    notifyListeners();
  }

  String? _cacheText;
  bool? _cacheDark;
  TextStyle? _cacheBase;
  List<InlineSpan>? _cacheSpans;

  List<(int, int)> _searchRanges = const [];
  (int, int)? _currentSearchRange;
  Color? _searchHighlightColor;
  Color? _currentSearchHighlightColor;
  int _searchHighlightVersion = 0;

  String? _cacheSearchText;
  bool? _cacheSearchDark;
  TextStyle? _cacheSearchBase;
  int _cacheSearchVersion = -1;
  List<InlineSpan>? _cacheSearchSpans;

  /// Replaces the active search highlight ranges (UTF-16 offsets in the
  /// current page) and refreshes the rendered spans.
  void setSearchHighlights({
    required List<(int, int)> ranges,
    (int, int)? current,
    required Color highlightColor,
    required Color currentColor,
  }) {
    final sameRanges = _sameRanges(_searchRanges, ranges);
    if (sameRanges &&
        _currentSearchRange == current &&
        _searchHighlightColor == highlightColor &&
        _currentSearchHighlightColor == currentColor) {
      return;
    }
    _searchRanges = ranges;
    _currentSearchRange = current;
    _searchHighlightColor = highlightColor;
    _currentSearchHighlightColor = currentColor;
    _searchHighlightVersion++;
    _cacheSearchVersion = -1;
    notifyListeners();
  }

  bool _sameRanges(List<(int, int)> a, List<(int, int)> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle();
    final text = value.text;
    if (externalHighlight) {
      return TextSpan(text: text, style: base);
    }
    final composing =
        withComposing &&
        value.composing.isValid &&
        !value.composing.isCollapsed;
    if (composing) {
      return TextSpan(
        style: base,
        children: [
          TextSpan(
            text: text,
            style: base.copyWith(decoration: TextDecoration.underline),
          ),
        ],
      );
    }
    if (text.length > maxHighlightChars) {
      return TextSpan(text: text, style: base);
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final syntaxSpans = _syntaxSpans(text, base, dark);
    final normalColor = _searchHighlightColor;
    if (normalColor == null ||
        (_searchRanges.isEmpty && _currentSearchRange == null)) {
      return TextSpan(style: base, children: syntaxSpans);
    }
    if (identical(_cacheSearchText, text) &&
        _cacheSearchDark == dark &&
        _cacheSearchBase == base &&
        _cacheSearchVersion == _searchHighlightVersion &&
        _cacheSearchSpans != null) {
      return TextSpan(style: base, children: _cacheSearchSpans);
    }
    final highlighted = _applySearchHighlights(text, syntaxSpans, base);
    _cacheSearchText = text;
    _cacheSearchDark = dark;
    _cacheSearchBase = base;
    _cacheSearchVersion = _searchHighlightVersion;
    _cacheSearchSpans = highlighted;
    return TextSpan(style: base, children: highlighted);
  }

  List<InlineSpan> _syntaxSpans(String text, TextStyle base, bool dark) {
    if (identical(_cacheText, text) &&
        _cacheDark == dark &&
        _cacheBase == base &&
        _cacheSpans != null) {
      return _cacheSpans!;
    }
    final palette = dark ? _darkPalette : _lightPalette;
    if (palette == null) {
      return <InlineSpan>[TextSpan(text: text, style: base)];
    }
    final spans = <InlineSpan>[];
    var cursor = 0;
    var rendered = 0;
    for (final token in _syntaxTokens) {
      if (token.start < cursor || token.start >= text.length) continue;
      final start = token.start.clamp(0, text.length);
      final end = token.end.clamp(start, text.length);
      if (end <= start) continue;
      if (start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, start), style: base));
      }
      spans.add(
        TextSpan(
          text: text.substring(start, end),
          style: base.copyWith(
            color: palette.colorFor(token.kind),
            fontWeight: palette.weightFor(token.kind) ?? base.fontWeight,
            fontStyle: palette.styleFor(token.kind) ?? base.fontStyle,
          ),
        ),
      );
      cursor = end;
      rendered++;
      if (rendered >= maxSyntaxSpans) break;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor), style: base));
    }
    if (spans.isEmpty) spans.add(TextSpan(text: text, style: base));
    _cacheText = text;
    _cacheDark = dark;
    _cacheBase = base;
    _cacheSpans = spans;
    return spans;
  }

  List<InlineSpan> _applySearchHighlights(
    String text,
    List<InlineSpan> syntaxSpans,
    TextStyle base,
  ) {
    final normalColor = _searchHighlightColor!;
    final currentColor = _currentSearchHighlightColor ?? normalColor;
    return applySearchHighlightsToSyntaxSpans(
      text: text,
      syntaxSpans: syntaxSpans,
      base: base,
      ranges: _searchRanges,
      current: _currentSearchRange,
      normalColor: normalColor,
      currentColor: currentColor,
      windowStart: _syntaxWindowStart ?? 0,
      windowEnd: _syntaxWindowEnd ?? text.length,
    );
  }
}

/// Applies search match backgrounds to a syntax-highlighted span list while
/// restricting work to [windowStart, windowEnd).
List<InlineSpan> applySearchHighlightsToSyntaxSpans({
  required String text,
  required List<InlineSpan> syntaxSpans,
  required TextStyle base,
  required List<(int, int)> ranges,
  required (int, int)? current,
  required Color normalColor,
  required Color currentColor,
  int windowStart = 0,
  int? windowEnd,
}) {
  final slices = <_StyledSlice>[];
  var offset = 0;
  int collect(InlineSpan span, TextStyle? inherited, int start) {
    if (span is! TextSpan) return start;
    final effective = span.style == null
        ? inherited
        : inherited == null
        ? span.style
        : inherited.merge(span.style);
    var pos = start;
    final spanText = span.text;
    if (spanText != null && spanText.isNotEmpty) {
      final end = (pos + spanText.length).clamp(0, text.length);
      if (end > pos) slices.add(_StyledSlice(pos, end, effective));
      pos = end;
    }
    final children = span.children;
    if (children != null) {
      for (final child in children) {
        pos = collect(child, effective, pos);
      }
    }
    return pos;
  }

  for (final span in syntaxSpans) {
    offset = collect(span, base, offset);
  }
  if (offset < text.length) {
    slices.add(_StyledSlice(offset, text.length, base));
  }

  final clampedWindowStart = windowStart.clamp(0, text.length);
  final clampedWindowEnd = (windowEnd ?? text.length).clamp(
    clampedWindowStart,
    text.length,
  );
  (int, int)? clipToWindow((int, int)? range) {
    final normalized = normalizeSearchRange(range, text.length);
    if (normalized == null) return null;
    final start = normalized.$1 < clampedWindowStart
        ? clampedWindowStart
        : normalized.$1;
    final end = normalized.$2 > clampedWindowEnd
        ? clampedWindowEnd
        : normalized.$2;
    if (end <= start) return null;
    return (start, end);
  }

  final activeCurrent = clipToWindow(current);
  final runs = <(int, int, Color)>[];

  void addRun(int start, int end, Color color) {
    final clampedStart = start.clamp(0, text.length);
    final clampedEnd = end.clamp(clampedStart, text.length);
    if (clampedEnd > clampedStart) {
      runs.add((clampedStart, clampedEnd, color));
    }
  }

  for (final range in ranges) {
    final normalized = clipToWindow(range);
    if (normalized == null) continue;
    final start = normalized.$1;
    final end = normalized.$2;
    if (activeCurrent != null &&
        start < activeCurrent.$2 &&
        end > activeCurrent.$1) {
      if (start < activeCurrent.$1) {
        addRun(start, activeCurrent.$1, normalColor);
      }
      if (end > activeCurrent.$2) {
        addRun(activeCurrent.$2, end, normalColor);
      }
    } else {
      addRun(start, end, normalColor);
    }
  }
  if (activeCurrent != null) {
    addRun(activeCurrent.$1, activeCurrent.$2, currentColor);
  }
  runs.sort((a, b) => a.$1.compareTo(b.$1));

  final result = <InlineSpan>[];
  var runIndex = 0;
  for (final slice in slices) {
    var pos = slice.start;
    while (pos < slice.end) {
      while (runIndex < runs.length && runs[runIndex].$2 <= pos) {
        runIndex++;
      }
      var next = slice.end;
      Color? background;
      if (runIndex < runs.length) {
        final run = runs[runIndex];
        if (run.$1 < slice.end && run.$2 > pos) {
          if (run.$1 <= pos) {
            background = run.$3;
            if (run.$2 < next) next = run.$2;
          } else if (run.$1 < next) {
            next = run.$1;
          }
        }
      }
      if (next <= pos) next = slice.end;
      final baseStyle = slice.style ?? base;
      result.add(
        TextSpan(
          text: text.substring(pos, next),
          style: background == null
              ? baseStyle
              : baseStyle.copyWith(backgroundColor: background),
        ),
      );
      pos = next;
    }
  }
  return result.isEmpty ? [TextSpan(text: text, style: base)] : result;
}

(int, int)? normalizeSearchRange((int, int)? range, int length) {
  if (range == null) return null;
  final start = range.$1.clamp(0, length);
  final end = range.$2.clamp(start, length);
  if (end <= start) return null;
  return (start, end);
}
