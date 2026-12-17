part of 'terminal_surface.dart';

class _OverlayLabel extends StatelessWidget {
  const _OverlayLabel({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: .62),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontFamily: 'RsTerminalMono',
          ),
        ),
      ),
    );
  }
}

class _Scrollbar extends StatelessWidget {
  const _Scrollbar({
    required this.offset,
    required this.maxOffset,
    required this.rows,
    required this.theme,
    required this.onChanged,
  });

  final int offset;
  final int maxOffset;
  final int rows;
  final ThemeColors theme;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;
        final total = maxOffset + rows;
        final thumbH = math.max(24.0, h * rows / math.max(1, total));
        final top = (h - thumbH) * (1 - offset / math.max(1, maxOffset));
        void move(double y) {
          final value = ((1 - y / math.max(1, h)) * maxOffset).round();
          onChanged(value.clamp(0, maxOffset));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => move(d.localPosition.dy),
          onVerticalDragUpdate: (d) => move(d.localPosition.dy),
          child: Stack(
            children: [
              Positioned(
                right: 3,
                top: 0,
                bottom: 0,
                width: 3,
                child: ColoredBox(
                  color: Color(theme.scrollbarThumb).withValues(alpha: .16),
                ),
              ),
              Positioned(
                right: 2,
                top: top,
                width: 5,
                height: thumbH,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(theme.scrollbarThumb),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CellMetrics {
  const _CellMetrics(this.width, this.height, this.fontSize, this.fontFamily);
  final double width;
  final double height;
  final double fontSize;
  final String fontFamily;

  static _CellMetrics measure(
    ProfileData profile,
    double zoom,
    String fontFamily,
  ) {
    final fontSize = profile.fontSize * zoom;
    final style = TextStyle(
      fontFamily: fontFamily,
      fontSize: fontSize,
      height: 1,
    );
    final tp = TextPainter(
      text: TextSpan(text: 'M', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = math.max(1.0, tp.width * profile.cellWidthScale);
    final height = math.max(fontSize, fontSize * profile.lineSpacing * 1.28);
    return _CellMetrics(width, height, fontSize, fontFamily);
  }
}

class _TerminalPainter extends CustomPainter {
  _TerminalPainter({
    required this.frame,
    required this.profile,
    required this.metrics,
    required this.selection,
  });

  final TerminalFrame frame;
  final ProfileData profile;
  final _CellMetrics metrics;
  final (CellPos, CellPos)? selection;

  int _cellIndex(int row, int col) => row * frame.cols + col;

  @override
  void paint(Canvas canvas, Size size) {
    final theme = profile.theme;
    final bgPaint = Paint()..color = argb(theme.bg);
    canvas.drawRect(Offset.zero & size, bgPaint);

    _paintSelection(canvas);

    final regular = <String, TextPainter>{};
    for (var row = 0; row < frame.rows; row++) {
      final y = row * metrics.height;
      var col = 0;
      while (col < frame.cols) {
        final cell = _cellAt(row, col);
        if (cell == null) break;
        final cellBg = cell.bg;
        final runStart = col;
        col++;
        while (col < frame.cols) {
          final next = _cellAt(row, col);
          if (next == null || next.bg != cellBg) break;
          col++;
        }
        if (cellBg != theme.bg && cellBg != 0) {
          canvas.drawRect(
            Rect.fromLTWH(
              runStart * metrics.width,
              y,
              (col - runStart) * metrics.width,
              metrics.height,
            ),
            Paint()..color = Color(cellBg),
          );
        }
      }

      col = 0;
      while (col < frame.cols) {
        var cell = _cellAt(row, col);
        if (cell == null) break;
        if (cell.flags & 0x80 != 0) {
          col++;
          continue;
        }
        final fg = cell.fg;
        final flags = cell.flags & 0x7F;
        final start = col;
        final buffer = StringBuffer();
        var hasVisible = false;
        while (col < frame.cols) {
          cell = _cellAt(row, col);
          if (cell == null) break;
          if (cell.flags & 0x80 != 0) {
            col++;
            continue;
          }
          if (cell.fg != fg || (cell.flags & 0x7F) != flags) break;
          final code = cell.code == 0 ? 32 : cell.code;
          if (code != 32) hasVisible = true;
          buffer.writeCharCode(code);
          col++;
        }
        if (buffer.isEmpty || !hasVisible) continue;
        final style = TextStyle(
          fontFamily: metrics.fontFamily,
          fontSize: metrics.fontSize,
          height: 1,
          color: Color(fg),
          fontWeight: flags & 1 != 0 ? FontWeight.w700 : FontWeight.w400,
          fontStyle: flags & 2 != 0 ? FontStyle.italic : FontStyle.normal,
          decoration: flags & 4 != 0
              ? TextDecoration.underline
              : (flags & 0x40 != 0 ? TextDecoration.lineThrough : null),
          decorationColor: Color(fg),
        );
        final key = '$fg|$flags|${metrics.fontSize}';
        final tp = regular.putIfAbsent(key, () {
          return TextPainter(
            text: TextSpan(text: '', style: style),
            textDirection: TextDirection.ltr,
          );
        });
        tp.text = TextSpan(text: buffer.toString(), style: style);
        tp.layout();
        final dx = start * metrics.width;
        final dy = y + (metrics.height - tp.height) / 2;
        tp.paint(canvas, Offset(dx, dy));
        if (flags & 4 != 0) {
          canvas.drawLine(
            Offset(dx, y + metrics.height * .84),
            Offset(dx + tp.width, y + metrics.height * .84),
            Paint()
              ..color = Color(fg)
              ..strokeWidth = 1,
          );
        }
        if (flags & 0x40 != 0) {
          canvas.drawLine(
            Offset(dx, y + metrics.height * .55),
            Offset(dx + tp.width, y + metrics.height * .55),
            Paint()
              ..color = Color(fg)
              ..strokeWidth = 1,
          );
        }
      }
    }
  }

  TerminalCellData? _cellAt(int row, int col) {
    final index = _cellIndex(row, col);
    if (index < 0 || index >= frame.cells.length) return null;
    return frame.cells[index];
  }

  void _paintSelection(Canvas canvas) {
    final sel = selection;
    if (sel == null) return;
    final (start, end) = sel;
    final color = Color(profile.theme.selection);
    for (var row = 0; row < frame.rows; row++) {
      final line = frame.viewportStart + row;
      if (line < start.line || line > end.line) continue;
      final from = line == start.line ? start.col : 0;
      final to = line == end.line ? end.col : frame.cols - 1;
      if (to < from) continue;
      canvas.drawRect(
        Rect.fromLTWH(
          from * metrics.width,
          row * metrics.height,
          (to - from + 1) * metrics.width,
          metrics.height,
        ),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TerminalPainter old) {
    return old.frame.revision != frame.revision ||
        old.selection != selection ||
        old.metrics.width != metrics.width ||
        old.metrics.height != metrics.height ||
        old.profile.theme != profile.theme;
  }
}

class _TerminalCursorPainter extends CustomPainter {
  _TerminalCursorPainter({
    required this.frame,
    required this.profile,
    required this.metrics,
    required this.cursorBlinkOn,
  });

  final TerminalFrame frame;
  final ProfileData profile;
  final _CellMetrics metrics;
  final bool cursorBlinkOn;

  @override
  void paint(Canvas canvas, Size size) {
    if (!frame.cursorVisible) return;
    final style = profile.cursorStyle;
    final blink = style.contains('blink');
    if (blink && !cursorBlinkOn) return;
    final row = frame.cursorRow;
    final col = frame.cursorCol;
    if (row < 0 || col < 0) return;
    final rect = Rect.fromLTWH(
      col * metrics.width,
      row * metrics.height,
      metrics.width,
      metrics.height,
    );
    final color = Color(profile.theme.cursor);
    if (style.startsWith('block')) {
      canvas.drawRect(rect, Paint()..color = color.withValues(alpha: .75));
    } else if (style.startsWith('underline')) {
      canvas.drawRect(
        Rect.fromLTWH(
          rect.left,
          rect.bottom - math.max(2, metrics.height * .08),
          rect.width,
          math.max(2, metrics.height * .08),
        ),
        Paint()..color = color,
      );
    } else {
      canvas.drawRect(
        Rect.fromLTWH(
          rect.left,
          rect.top,
          math.max(2, metrics.width * .12),
          rect.height,
        ),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TerminalCursorPainter old) {
    return old.frame.cursorVisible != frame.cursorVisible ||
        old.frame.cursorRow != frame.cursorRow ||
        old.frame.cursorCol != frame.cursorCol ||
        old.cursorBlinkOn != cursorBlinkOn ||
        old.metrics.width != metrics.width ||
        old.metrics.height != metrics.height ||
        old.profile.cursorStyle != profile.cursorStyle ||
        old.profile.theme.cursor != profile.theme.cursor;
  }
}
