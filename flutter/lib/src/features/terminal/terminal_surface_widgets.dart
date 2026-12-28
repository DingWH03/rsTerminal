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
          ).copyWith(fontFamilyFallback: appFontFamilyFallback),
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

class _ImePreviewLayout extends SingleChildLayoutDelegate {
  const _ImePreviewLayout({required this.anchor, required this.cellHeight});

  /// Cursor cell top-left in terminal-local coordinates, or null to center.
  final Offset? anchor;
  final double cellHeight;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const margin = 8.0;
    final cursor = anchor;
    if (cursor == null || childSize.isEmpty) {
      return Offset(
        (size.width - childSize.width) / 2,
        (size.height - childSize.height) / 2,
      );
    }
    final maxX = math.max(margin, size.width - childSize.width - margin);
    var x = cursor.dx;
    if (x + childSize.width > size.width - margin) {
      x = size.width - childSize.width - margin;
    }
    x = x.clamp(margin, maxX).toDouble();
    const gap = 4.0;
    final cursorMidY = cursor.dy + cellHeight / 2;
    final preferBelow = cursorMidY <= size.height / 2;
    final belowY = cursor.dy + cellHeight + gap;
    final fitsBelow = belowY + childSize.height <= size.height - margin;
    final fitsAbove = cursor.dy - childSize.height >= margin;
    var placeBelow = preferBelow;
    if (placeBelow && !fitsBelow && fitsAbove) placeBelow = false;
    if (!placeBelow && !fitsAbove && fitsBelow) placeBelow = true;
    double y;
    if (placeBelow) {
      // Upper half: preview sits just below the cursor; the IME candidate is
      // anchored beyond the preview's bottom edge.
      y = belowY;
    } else {
      // Lower half: leave a small candidate band between the cursor and the
      // preview so the candidate window sits above the cursor while the
      // preview remains directly above it.
      final reserve = math.min(72.0, math.max(40.0, cellHeight * 3));
      final available = math.max(0.0, cursor.dy - margin - childSize.height);
      y = cursor.dy - math.min(reserve, available) - childSize.height;
    }
    final maxY = math.max(margin, size.height - childSize.height - margin);
    y = y.clamp(margin, maxY).toDouble();
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(covariant _ImePreviewLayout oldDelegate) =>
      oldDelegate.anchor != anchor || oldDelegate.cellHeight != cellHeight;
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
      fontFamilyFallback: appFontFamilyFallback,
      fontSize: fontSize,
      height: 1,
    );
    final tp = TextPainter(
      text: TextSpan(text: 'M', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = math.max(1.0, tp.width * profile.cellWidthScale);
    // Integer logical row height plus a tiny paint overlap avoids sub-pixel
    // seams between adjacent background/selection rows on fractional DPRs.
    final height = math
        .max(fontSize, fontSize * profile.lineSpacing * 1.28)
        .roundToDouble();
    return _CellMetrics(width, height, fontSize, fontFamily);
  }
}

class _TerminalGlyphCache {
  static final Map<String, TextPainter> _entries = {};
  static const int _maxEntries = 4096;

  static TextPainter get(String key, TextStyle style, String text) {
    final cached = _entries[key];
    if (cached != null) return cached;
    if (_entries.length >= _maxEntries) _entries.clear();
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    _entries[key] = tp;
    return tp;
  }
}

class _TerminalPainter extends CustomPainter {
  _TerminalPainter({
    required this.frame,
    required this.profile,
    required this.metrics,
    required this.selection,
    required this.searchMatches,
    required this.searchCurrentIndex,
    required this.autoHighlight,
    required this.brightness,
  });

  final TerminalFrame frame;
  final ProfileData profile;
  final _CellMetrics metrics;
  final (CellPos, CellPos)? selection;
  final List<TextSearchMatchData> searchMatches;
  final int searchCurrentIndex;
  final bool autoHighlight;
  final Brightness brightness;

  int _cellIndex(int row, int col) => row * frame.cols + col;

  TextStyle _style(int fg, int flags) => TextStyle(
    fontFamily: metrics.fontFamily,
    fontFamilyFallback: appFontFamilyFallback,
    fontSize: metrics.fontSize,
    height: 1,
    color: Color(fg),
    fontWeight: flags & 1 != 0 ? FontWeight.w700 : FontWeight.w400,
    fontStyle: flags & 2 != 0 ? FontStyle.italic : FontStyle.normal,
  );

  void _paintDecorations(
    Canvas canvas,
    double x,
    double y,
    double width,
    int fg,
    int flags,
  ) {
    final color = Color(fg);
    if (flags & 4 != 0) {
      canvas.drawLine(
        Offset(x, y + metrics.height * .84),
        Offset(x + width, y + metrics.height * .84),
        Paint()
          ..color = color
          ..strokeWidth = 1,
      );
    }
    if (flags & 0x40 != 0) {
      canvas.drawLine(
        Offset(x, y + metrics.height * .55),
        Offset(x + width, y + metrics.height * .55),
        Paint()
          ..color = color
          ..strokeWidth = 1,
      );
    }
  }

  /// Paint one glyph at its exact grid column. Fallback fonts (Braille, CJK,
  /// symbol fonts) can have different advance widths from the primary mono
  /// font, so always anchor at the cell x and horizontally fit when needed.
  void _paintGlyph(
    Canvas canvas,
    int code,
    int fg,
    int flags,
    double x,
    double y,
    double expectedWidth,
  ) {
    final style = _style(fg, flags);
    final key = '${metrics.fontFamily}|${metrics.fontSize}|$fg|$flags|$code';
    final tp = _TerminalGlyphCache.get(key, style, String.fromCharCode(code));
    final dy = y + (metrics.height - tp.height) / 2;
    final scaleX = tp.width > 0.01 ? expectedWidth / tp.width : 1.0;
    if ((scaleX - 1.0).abs() > 0.05) {
      canvas.save();
      canvas.translate(x, dy);
      canvas.scale(scaleX, 1.0);
      tp.paint(canvas, Offset.zero);
      canvas.restore();
    } else {
      tp.paint(canvas, Offset(x, dy));
    }
    _paintDecorations(canvas, x, y, expectedWidth, fg, flags);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final theme = profile.theme;
    final bgPaint = Paint()..color = argb(theme.bg);
    canvas.drawRect(Offset.zero & size, bgPaint);

    _paintSearchMatches(canvas);
    _paintSelection(canvas);
    final autoColors = autoHighlight
        ? terminalAutoForegrounds(frame, brightness)
        : null;
    int effectiveFg(int index, int fg) {
      final override = autoColors?[index] ?? 0;
      return override != 0 ? override : fg;
    }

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
              metrics.height + 0.5,
            ),
            Paint()..color = Color(cellBg),
          );
        }
      }

      col = 0;
      while (col < frame.cols) {
        final cell = _cellAt(row, col);
        if (cell == null) break;
        if (cell.flags & 0x80 != 0) {
          col++;
          continue;
        }
        final code = cell.code == 0 ? 32 : cell.code;
        if (code == 32) {
          col++;
          continue;
        }
        final fg = effectiveFg(_cellIndex(row, col), cell.fg);
        final flags = cell.flags & 0x7F;

        if (code >= 0x20 && code <= 0x7E) {
          final start = col;
          final buffer = StringBuffer();
          var cur = col;
          while (cur < frame.cols) {
            final next = _cellAt(row, cur);
            if (next == null || next.flags & 0x80 != 0) break;
            final nextCode = next.code == 0 ? 32 : next.code;
            if (nextCode < 0x20 || nextCode > 0x7E) break;
            final nextFg = effectiveFg(_cellIndex(row, cur), next.fg);
            if (nextFg != fg || (next.flags & 0x7F) != flags) break;
            buffer.writeCharCode(nextCode);
            cur++;
          }
          final style = _style(fg, flags);
          final key = '$fg|$flags|${metrics.fontSize}|${metrics.fontFamily}';
          final tp = regular.putIfAbsent(key, () {
            return TextPainter(
              text: TextSpan(text: '', style: style),
              textDirection: TextDirection.ltr,
            );
          });
          tp.text = TextSpan(text: buffer.toString(), style: style);
          tp.layout();
          final expected = (cur - start) * metrics.width;
          if ((tp.width - expected).abs() > 0.5) {
            // User cell width scaling or a fallback font made the run wider or
            // narrower than the grid: paint per cell to prevent drift.
            for (var c = start; c < cur; c++) {
              final cc = _cellAt(row, c);
              if (cc == null) continue;
              final ccCode = cc.code == 0 ? 32 : cc.code;
              if (ccCode == 32) continue;
              _paintGlyph(
                canvas,
                ccCode,
                effectiveFg(_cellIndex(row, c), cc.fg),
                cc.flags & 0x7F,
                c * metrics.width,
                y,
                metrics.width,
              );
            }
          } else {
            final dx = start * metrics.width;
            final dy = y + (metrics.height - tp.height) / 2;
            tp.paint(canvas, Offset(dx, dy));
            _paintDecorations(canvas, dx, y, expected, fg, flags);
          }
          col = cur;
        } else {
          final nextIsContinuation =
              col + 1 < frame.cols &&
              ((_cellAt(row, col + 1)?.flags ?? 0) & 0x80) != 0;
          final span = nextIsContinuation ? 2 : 1;
          _paintGlyph(
            canvas,
            code,
            fg,
            flags,
            col * metrics.width,
            y,
            span * metrics.width,
          );
          col += span;
        }
      }
    }
    _paintLinkUnderlines(canvas);
  }

  TerminalCellData? _cellAt(int row, int col) {
    final index = _cellIndex(row, col);
    if (index < 0 || index >= frame.cells.length) return null;
    return frame.cells[index];
  }

  void _paintSearchMatches(Canvas canvas) {
    if (searchMatches.isEmpty) return;
    final base = Color(profile.theme.yellow);
    for (var index = 0; index < searchMatches.length; index++) {
      final match = searchMatches[index];
      final row = match.pageIndex - frame.viewportStart;
      if (row < 0 || row >= frame.rows) continue;
      final from = match.offset.clamp(0, frame.cols - 1);
      final to = (match.offset + match.length - 1).clamp(from, frame.cols - 1);
      final current = index == searchCurrentIndex;
      canvas.drawRect(
        Rect.fromLTWH(
          from * metrics.width,
          row * metrics.height,
          (to - from + 1) * metrics.width,
          metrics.height + 0.5,
        ),
        Paint()..color = base.withValues(alpha: current ? .58 : .28),
      );
      if (current) {
        canvas.drawRect(
          Rect.fromLTWH(
            from * metrics.width,
            row * metrics.height,
            (to - from + 1) * metrics.width,
            metrics.height,
          ),
          Paint()
            ..color = base.withValues(alpha: .95)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
    }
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
          metrics.height + 0.5,
        ),
        Paint()..color = color,
      );
    }
  }

  void _paintLinkUnderlines(Canvas canvas) {
    if (frame.links.isEmpty) return;
    final color = Color(profile.theme.cyan).withValues(alpha: .65);
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (final link in frame.links) {
      final row = link.row;
      if (row < 0 || row >= frame.rows) continue;
      final x = link.col * metrics.width;
      final width = link.length * metrics.width;
      final y = (row + 1) * metrics.height - 1.5;
      canvas.drawLine(Offset(x, y), Offset(x + width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _TerminalPainter old) {
    return old.frame.revision != frame.revision ||
        old.selection != selection ||
        old.frame.links != frame.links ||
        !identical(old.searchMatches, searchMatches) ||
        old.searchCurrentIndex != searchCurrentIndex ||
        old.metrics.width != metrics.width ||
        old.metrics.height != metrics.height ||
        old.profile.theme != profile.theme ||
        old.autoHighlight != autoHighlight ||
        old.brightness != brightness;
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
    final color = Color(frame.cursorColor ?? profile.theme.cursor);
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
        old.frame.cursorColor != frame.cursorColor ||
        old.profile.theme.cursor != profile.theme.cursor;
  }
}
