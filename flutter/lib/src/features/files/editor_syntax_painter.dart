import 'package:material_ui/material_ui.dart';

import 'syntax/highlighting_text_controller.dart';
import 'syntax/syntax_highlighter.dart';

/// Paints syntax and search colors only for the visible slice of a large page.
///
/// The [TextField] underneath renders plain (transparent) text, so Flutter
/// still owns cursor, selection, IME and accessibility while its expensive
/// paragraph layout never carries thousands of styled text runs.
class EditorSyntaxOverlayPainter extends CustomPainter {
  EditorSyntaxOverlayPainter({
    required this.controller,
    required this.fileName,
    required this.textStyle,
    required this.strutStyle,
    required this.lineHeight,
    required this.lineStarts,
    required this.scrollController,
    required this.palette,
  }) : super(repaint: Listenable.merge([controller, scrollController]));

  final HighlightingTextEditingController controller;
  final String fileName;
  final TextStyle textStyle;
  final StrutStyle strutStyle;
  final double lineHeight;
  final List<int> lineStarts;
  final ScrollController scrollController;
  final SyntaxPalette palette;

  static const int _overscanLines = 16;

  TextPainter? _painter;
  String? _cachedText;
  List<int>? _cachedLineStarts;
  int? _cachedFirstLine;
  int? _cachedLastLine;
  int? _cachedSearchVersion;
  int? _cachedStartOffset;
  double? _cachedWidth;
  Color? _cachedNormalColor;
  Color? _cachedCurrentColor;

  void _disposePainter() {
    _painter?.dispose();
    _painter = null;
  }

  bool _needsRebuild({
    required String text,
    required int first,
    required int last,
    required int startOffset,
    required double width,
    required int searchVersion,
    required Color? normalColor,
    required Color? currentColor,
  }) {
    return _painter == null ||
        !identical(_cachedText, text) ||
        !identical(_cachedLineStarts, lineStarts) ||
        _cachedFirstLine != first ||
        _cachedLastLine != last ||
        _cachedStartOffset != startOffset ||
        _cachedWidth != width ||
        _cachedSearchVersion != searchVersion ||
        _cachedNormalColor != normalColor ||
        _cachedCurrentColor != currentColor;
  }

  TextPainter _buildPainter({
    required String text,
    required int first,
    required int last,
    required double width,
    required int searchVersion,
    required Color? normalColor,
    required Color? currentColor,
  }) {
    final startOffset = lineStarts[first];
    final endOffset = last + 1 < lineStarts.length
        ? lineStarts[last + 1]
        : text.length;
    final windowText = text.substring(startOffset, endOffset);
    final highlighter = SyntaxHighlighterRegistry.instance.forFile(fileName);
    var spans = highlighter == null
        ? <InlineSpan>[TextSpan(text: windowText, style: textStyle)]
        : highlighter.highlight(
            windowText,
            baseStyle: textStyle,
            palette: palette,
          );
    final normal = normalColor;
    if (normal != null) {
      final ranges = <(int, int)>[];
      for (final range in controller.searchRanges) {
        final start = range.$1 < startOffset ? startOffset : range.$1;
        final end = range.$2 > endOffset ? endOffset : range.$2;
        if (end > start) {
          ranges.add((start - startOffset, end - startOffset));
        }
      }
      final rawCurrent = controller.currentSearchRange;
      (int, int)? current;
      if (rawCurrent != null) {
        final start = rawCurrent.$1 < startOffset ? startOffset : rawCurrent.$1;
        final end = rawCurrent.$2 > endOffset ? endOffset : rawCurrent.$2;
        if (end > start) current = (start - startOffset, end - startOffset);
      }
      if (ranges.isNotEmpty || current != null) {
        spans = applySearchHighlightsToSyntaxSpans(
          text: windowText,
          syntaxSpans: spans,
          base: textStyle,
          ranges: ranges,
          current: current,
          normalColor: normal,
          currentColor: currentColor ?? normal,
        );
      }
    }
    final painter = TextPainter(
      text: TextSpan(style: textStyle, children: spans),
      textDirection: TextDirection.ltr,
      strutStyle: strutStyle,
      textHeightBehavior: const TextHeightBehavior(),
    )..layout(maxWidth: width);
    _cachedText = text;
    _cachedLineStarts = lineStarts;
    _cachedFirstLine = first;
    _cachedLastLine = last;
    _cachedStartOffset = startOffset;
    _cachedWidth = width;
    _cachedSearchVersion = searchVersion;
    _cachedNormalColor = normalColor;
    _cachedCurrentColor = currentColor;
    return painter;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final text = controller.text;
    if (text.isEmpty || lineStarts.isEmpty || lineHeight <= 0) return;
    final offset = scrollController.hasClients ? scrollController.offset : 0.0;
    final firstVisible = (offset / lineHeight).floor().clamp(
      0,
      lineStarts.length - 1,
    );
    final lastVisible = ((offset + size.height) / lineHeight).ceil().clamp(
      firstVisible,
      lineStarts.length - 1,
    );
    final first = (firstVisible - _overscanLines).clamp(
      0,
      lineStarts.length - 1,
    );
    final last = (lastVisible + _overscanLines).clamp(
      first,
      lineStarts.length - 1,
    );
    final width = size.width > 0 ? size.width : 1.0;
    final searchVersion = controller.searchVersion;
    final normalColor = controller.searchHighlightColor;
    final currentColor = controller.currentSearchHighlightColor;
    if (_needsRebuild(
      text: text,
      first: first,
      last: last,
      startOffset: lineStarts[first],
      width: width,
      searchVersion: searchVersion,
      normalColor: normalColor,
      currentColor: currentColor,
    )) {
      _disposePainter();
      _painter = _buildPainter(
        text: text,
        first: first,
        last: last,
        width: width,
        searchVersion: searchVersion,
        normalColor: normalColor,
        currentColor: currentColor,
      );
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    _painter!.paint(canvas, Offset(0, first * lineHeight - offset));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant EditorSyntaxOverlayPainter oldDelegate) {
    return oldDelegate.controller != controller ||
        oldDelegate.fileName != fileName ||
        oldDelegate.textStyle != textStyle ||
        oldDelegate.strutStyle != strutStyle ||
        oldDelegate.lineHeight != lineHeight ||
        !identical(oldDelegate.lineStarts, lineStarts) ||
        oldDelegate.scrollController != scrollController ||
        oldDelegate.palette != palette;
  }
}
