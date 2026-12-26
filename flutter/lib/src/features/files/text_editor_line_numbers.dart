part of 'text_editor_dialog.dart';

// Line number gutter and painter for paginated text documents.

/// Number of rows on the current page that should receive a line number.
///
/// A non-final page that ends with `\n` has a trailing empty row produced by
/// the newline at the page boundary. That row is really the start of the next
/// page's first line, so numbering it again would duplicate the boundary line.
int editorNumberedLineCount({
  required int lineCount,
  required bool hasNextPage,
  required bool endsWithNewline,
}) {
  if (lineCount <= 0) return 0;
  if (hasNextPage && endsWithNewline && lineCount > 1) {
    return lineCount - 1;
  }
  return lineCount;
}

class _LineNumberGutter extends StatelessWidget {
  const _LineNumberGutter({
    required this.lineCount,
    required this.lineHeight,
    required this.topPadding,
    required this.viewportHeight,
    required this.width,
    required this.height,
    required this.scrollController,
    required this.scheme,
    this.lineTops,
    this.startLine = 0,
    this.numberedLineCount,
  });

  final int lineCount;
  final double lineHeight;
  final double topPadding;
  final double viewportHeight;
  final double width;
  final double height;
  final ScrollController scrollController;
  final ColorScheme scheme;
  final List<double>? lineTops;
  final int startLine;
  final int? numberedLineCount;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(right: BorderSide(color: scheme.outlineVariant)),
      ),
      child: CustomPaint(
        painter: _LineNumberPainter(
          lineCount: lineCount,
          lineHeight: lineHeight,
          topPadding: topPadding,
          viewportHeight: viewportHeight,
          scrollController: scrollController,
          color: scheme.onSurfaceVariant.withValues(alpha: .72),
          lineTops: lineTops,
          startLine: startLine,
          numberedLineCount: numberedLineCount,
        ),
      ),
    );
  }
}

class _LineNumberPainter extends CustomPainter {
  _LineNumberPainter({
    required this.lineCount,
    required this.lineHeight,
    required this.topPadding,
    required this.viewportHeight,
    required this.scrollController,
    required this.color,
    this.lineTops,
    this.startLine = 0,
    this.numberedLineCount,
  }) : super(repaint: scrollController);

  final int lineCount;
  final double lineHeight;
  final double topPadding;
  final double viewportHeight;
  final ScrollController scrollController;
  final Color color;
  final List<double>? lineTops;
  final int startLine;
  final int? numberedLineCount;

  @override
  void paint(Canvas canvas, Size size) {
    final drawCount = (numberedLineCount ?? lineCount).clamp(0, lineCount);
    if (drawCount <= 0) return;
    final scrollOffset = scrollController.hasClients
        ? scrollController.offset
        : 0.0;
    final rawTops = lineTops;
    final tops = rawTops != null && rawTops.length == lineCount
        ? rawTops
        : null;
    var firstLine = 0;
    var lastLine = drawCount - 1;
    if (tops == null) {
      firstLine = ((scrollOffset - topPadding) / lineHeight).floor().clamp(
        0,
        drawCount - 1,
      );
      lastLine = ((scrollOffset + viewportHeight - topPadding) / lineHeight)
          .ceil()
          .clamp(firstLine, drawCount - 1);
    } else {
      final viewTop = scrollOffset - topPadding - lineHeight;
      final viewBottom =
          scrollOffset + viewportHeight - topPadding + lineHeight;
      var lo = 0;
      var hi = drawCount;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (tops[mid] + lineHeight < viewTop) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      firstLine = lo.clamp(0, drawCount - 1);
      lo = firstLine;
      hi = drawCount;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (tops[mid] <= viewBottom) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      lastLine = (lo - 1).clamp(firstLine, drawCount - 1);
    }
    final style = TextStyle(
      fontFamily: 'RsTerminalMono',
      fontSize: (lineHeight / 1.4).clamp(9.0, 11.0),
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    for (var i = firstLine; i <= lastLine; i++) {
      final painter = TextPainter(
        text: TextSpan(text: '${startLine + i + 1}', style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      final lineTop = tops == null ? i * lineHeight : tops[i];
      final y =
          topPadding +
          lineTop -
          scrollOffset +
          (lineHeight - painter.height) / 2;
      painter.paint(canvas, Offset(size.width - 8 - painter.width, y));
    }
  }

  @override
  bool shouldRepaint(covariant _LineNumberPainter oldDelegate) =>
      oldDelegate.lineCount != lineCount ||
      oldDelegate.lineHeight != lineHeight ||
      oldDelegate.topPadding != topPadding ||
      oldDelegate.viewportHeight != viewportHeight ||
      oldDelegate.color != color ||
      oldDelegate.scrollController != scrollController ||
      oldDelegate.lineTops != lineTops ||
      oldDelegate.startLine != startLine ||
      oldDelegate.numberedLineCount != numberedLineCount;
}
