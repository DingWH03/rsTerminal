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

class _Scrollbar extends StatefulWidget {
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
  State<_Scrollbar> createState() => _ScrollbarState();
}

class _ScrollbarState extends State<_Scrollbar> {
  static const _thumbWidth = 5.0;
  static const _activeThumbWidth = 7.0;
  // Keep the thumb centered over the same right-edge gutter as it widens.
  static const _thumbCenter = 4.5;

  bool _hovering = false;
  bool _dragging = false;
  bool _pressing = false;

  bool get _active => _hovering || _dragging || _pressing;

  void _setHovering(bool value) {
    if (_hovering == value) return;
    setState(() => _hovering = value);
  }

  void _setDragging(bool value) {
    if (_dragging == value) return;
    setState(() => _dragging = value);
  }

  void _setPressing(bool value) {
    if (_pressing == value) return;
    setState(() => _pressing = value);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;
        final total = widget.maxOffset + widget.rows;
        final thumbH = math.max(24.0, h * widget.rows / math.max(1, total));
        final top =
            (h - thumbH) * (1 - widget.offset / math.max(1, widget.maxOffset));
        final thumbWidth = _active ? _activeThumbWidth : _thumbWidth;
        final thumbRight = _thumbCenter - thumbWidth / 2;
        void move(double y) {
          final value = ((1 - y / math.max(1, h)) * widget.maxOffset).round();
          widget.onChanged(value.clamp(0, widget.maxOffset));
        }

        return MouseRegion(
          onEnter: (_) => _setHovering(true),
          onExit: (_) => _setHovering(false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) {
              _setPressing(true);
              move(d.localPosition.dy);
            },
            onTapUp: (_) => _setPressing(false),
            onTapCancel: () => _setPressing(false),
            onVerticalDragStart: (_) => _setDragging(true),
            onVerticalDragUpdate: (d) => move(d.localPosition.dy),
            onVerticalDragEnd: (_) => _setDragging(false),
            onVerticalDragCancel: () => _setDragging(false),
            child: Stack(
              children: [
                Positioned(
                  right: 3,
                  top: 0,
                  bottom: 0,
                  width: 3,
                  child: ColoredBox(
                    color: Color(widget.theme.scrollbarThumb)
                        .withValues(alpha: .16),
                  ),
                ),
                Positioned(
                  right: thumbRight,
                  top: top,
                  width: thumbWidth,
                  height: thumbH,
                  child: DecoratedBox(
                    key: const ValueKey('terminal-scrollbar-thumb'),
                    decoration: BoxDecoration(
                      color: Color(widget.theme.scrollbarThumb),
                      borderRadius: BorderRadius.circular(thumbWidth / 2),
                    ),
                  ),
                ),
              ],
            ),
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
  static final Map<(String, double, double, double), _CellMetrics> _cache = {};

  static _CellMetrics measure(
    ProfileData profile,
    double zoom,
    String fontFamily,
  ) {
    final fontSize = profile.fontSize * zoom;
    final key = (
      fontFamily,
      fontSize,
      profile.cellWidthScale,
      profile.lineSpacing,
    );
    final cached = _cache[key];
    if (cached != null) return cached;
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
    tp.dispose();
    // Integer logical row height plus a tiny paint overlap avoids sub-pixel
    // seams between adjacent background/selection rows on fractional DPRs.
    final height = math
        .max(fontSize, fontSize * profile.lineSpacing * 1.28)
        .roundToDouble();
    final metrics = _CellMetrics(width, height, fontSize, fontFamily);
    if (_cache.length >= 32) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = metrics;
    return metrics;
  }
}

class _TerminalGlyphCache {
  static const int _maxEntries = ClientMemoryDiagnostics.glyphCacheMaxEntries;
  static const int _maxWeight = ClientMemoryDiagnostics.glyphCacheMaxWeight;
  static final WeightedLruCache<String, TextPainter> _entries =
      WeightedLruCache<String, TextPainter>(
        maxWeight: _maxWeight,
        maxEntries: _maxEntries,
        weightOf: (key, painter) =>
            64 + key.length * 4 + painter.width.round().clamp(0, 4096),
        onEvict: (painter) => painter.dispose(),
      );

  static TextPainter get(String key, TextStyle style, String text) {
    final cached = _entries.get(key);
    if (cached != null) return cached;
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    _entries.put(key, tp);
    _reportStats();
    return tp;
  }

  static void clear() {
    _entries.clear();
    _reportStats();
  }

  static void _reportStats() {
    ClientMemoryDiagnostics.updateGlyphCache(
      entries: _entries.length,
      weight: _entries.totalWeight,
    );
  }

  static int get cachedEntries => _entries.length;
  static int get cachedWeight => _entries.totalWeight;
}

/// Test/diagnostic hooks for the bounded terminal glyph layout cache.
int debugTerminalGlyphCacheEntries() => _TerminalGlyphCache.cachedEntries;
int debugTerminalGlyphCacheWeight() => _TerminalGlyphCache.cachedWeight;
void debugTerminalGlyphCacheClear() => _TerminalGlyphCache.clear();

class _TerminalPainter extends CustomPainter {
  _TerminalPainter({
    required this.frame,
    required this.profile,
    required this.metrics,
    required this.selection,
    required this.rectangularSelection,
    required this.searchMatches,
    required this.searchCurrentIndex,
    required this.images,
  });

  final TerminalFrame frame;
  final ProfileData profile;
  final _CellMetrics metrics;
  final (CellPos, CellPos)? selection;
  final bool rectangularSelection;
  final List<TextSearchMatchData> searchMatches;
  final int searchCurrentIndex;
  final Map<int, ui.Image> images;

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
    int underlineColor,
  ) {
    final color = Color(fg);
    final lineY = y + metrics.height * .84;
    if (flags & 4 != 0) {
      final style = (flags >> 11) & 7;
      final paint = Paint()
        ..color = underlineColor == 0 ? color : Color(underlineColor)
        ..strokeWidth = 1;
      if (style == 1) {
        // Double underline.
        canvas.drawLine(Offset(x, lineY), Offset(x + width, lineY), paint);
        canvas.drawLine(
          Offset(x, lineY - 2),
          Offset(x + width, lineY - 2),
          paint,
        );
      } else if (style == 2) {
        // Curly underline as a small quadratic wave.
        final path = Path();
        final step = math.max(3.0, metrics.width / 2);
        var cur = x;
        var up = true;
        path.moveTo(cur, lineY);
        while (cur < x + width) {
          final next = math.min(x + width, cur + step);
          path.quadraticBezierTo(
            (cur + next) / 2,
            lineY + (up ? -2.0 : 2.0),
            next,
            lineY,
          );
          cur = next;
          up = !up;
        }
        canvas.drawPath(
          path,
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      } else if (style == 3 || style == 4) {
        // Dotted / dashed underline.
        final dash = style == 3 ? 1.5 : 4.0;
        final gap = style == 3 ? 2.5 : 2.5;
        var cur = x;
        while (cur < x + width) {
          final end = math.min(x + width, cur + dash);
          canvas.drawLine(Offset(cur, lineY), Offset(end, lineY), paint);
          cur += dash + gap;
        }
      } else {
        canvas.drawLine(Offset(x, lineY), Offset(x + width, lineY), paint);
      }
    }
    if (flags & 0x400 != 0) {
      canvas.drawLine(
        Offset(x, y + 1),
        Offset(x + width, y + 1),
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
  /// font, so center the natural glyph in its cell span and only compress
  /// glyphs that exceed the available width (never stretch CJK wider).
  void _paintGlyph(
    Canvas canvas,
    String text,
    int fg,
    int flags,
    double x,
    double y,
    double expectedWidth,
    int underlineColor,
  ) {
    final style = _style(fg, flags);
    final key = '${metrics.fontFamily}|${metrics.fontSize}|$fg|$flags|$text';
    final tp = _TerminalGlyphCache.get(key, style, text);
    final dy = y + (metrics.height - tp.height) / 2;
    final placement = placeTerminalGlyph(
      cellX: x,
      cellWidth: expectedWidth,
      glyphWidth: tp.width,
    );
    if (placement.scaleX < 1.0) {
      canvas.save();
      canvas.translate(placement.dx, dy);
      canvas.scale(placement.scaleX, 1.0);
      tp.paint(canvas, Offset.zero);
      canvas.restore();
    } else {
      tp.paint(canvas, Offset(placement.dx, dy));
    }
    _paintDecorations(canvas, x, y, expectedWidth, fg, flags, underlineColor);
  }

  void _paintImages(Canvas canvas, Size size) {
    if (frame.images.isEmpty || images.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (final image in frame.images) {
      final decoded = images[image.imageId];
      if (decoded == null) continue;
      final dst = Rect.fromLTWH(
        image.col * metrics.width,
        image.row * metrics.height,
        image.cols * metrics.width,
        image.rows * metrics.height,
      );
      canvas.drawImageRect(
        decoded,
        Rect.fromLTWH(
          0,
          0,
          decoded.width.toDouble(),
          decoded.height.toDouble(),
        ),
        dst,
        Paint()..filterQuality = FilterQuality.medium,
      );
    }
    canvas.restore();
  }

  TextDecoration? _decorationFor(int flags) {
    final decorations = <TextDecoration>[];
    if (flags & 4 != 0) decorations.add(TextDecoration.underline);
    if (flags & 0x40 != 0) decorations.add(TextDecoration.lineThrough);
    if (flags & 0x400 != 0) decorations.add(TextDecoration.overline);
    if (decorations.isEmpty) return null;
    return TextDecoration.combine(decorations);
  }

  TextDecorationStyle _decorationStyleFor(int flags) {
    final style = (flags >> 11) & 7;
    return switch (style) {
      1 => TextDecorationStyle.double,
      2 => TextDecorationStyle.solid,
      3 => TextDecorationStyle.dotted,
      4 => TextDecorationStyle.dashed,
      _ => TextDecorationStyle.solid,
    };
  }

  TextStyle _spanStyle(int fg, int flags, int underlineColor) {
    final base = _style(fg, flags);
    final decoration = _decorationFor(flags);
    if (decoration == null) return base;
    final color = underlineColor == 0 ? Color(fg) : Color(underlineColor);
    return base.copyWith(
      decoration: decoration,
      decorationColor: color,
      decorationStyle: _decorationStyleFor(flags),
    );
  }

  /// Paint a row containing RTL text following Rust's visual-order runs. Each
  /// run is shaped in its own direction and placed at its visual column; style
  /// changes inside a run stay in logical order for the paragraph shaper.
  void _paintRtlRow(
    Canvas canvas,
    int rowIndex,
    TerminalBidiRowData layout,
    double y,
  ) {
    final cellCount = frame.cells.length;
    final rowBase = rowIndex * frame.cols;
    for (final run in layout.runs) {
      final startCol = run.startCol.clamp(0, frame.cols);
      final runEnd = (run.startCol + run.cols).clamp(startCol, frame.cols);
      if (runEnd <= startCol) continue;
      final spans = <InlineSpan>[];
      final buffer = StringBuffer();
      var runFg = -1;
      var runFlags = -1;
      var runUnderline = -1;
      var hasContent = false;
      void flush() {
        if (buffer.isEmpty) return;
        spans.add(
          TextSpan(
            text: buffer.toString(),
            style: _spanStyle(runFg, runFlags, runUnderline),
          ),
        );
        buffer.clear();
      }

      var col = startCol;
      while (col < runEnd) {
        final index = rowBase + col;
        if (index < 0 || index >= cellCount) break;
        final flags = frame.cellFlagsAt(index);
        if (flags & 0x80 != 0) {
          col++;
          continue;
        }
        final nextIndex = rowBase + col + 1;
        final wide =
            col + 1 < frame.cols &&
            nextIndex < cellCount &&
            (frame.cellFlagsAt(nextIndex) & 0x80) != 0;
        final span = wide ? 2 : 1;
        final fg = frame.cellFgAt(index);
        final styleFlags = flags & 0x3E7F;
        final underline = frame.cellUnderlineColorAt(index);
        if (fg != runFg ||
            styleFlags != runFlags ||
            underline != runUnderline) {
          flush();
          runFg = fg;
          runFlags = styleFlags;
          runUnderline = underline;
        }
        final rawCode = frame.cellCodeAt(index);
        final code = rawCode == 0 ? 32 : rawCode;
        final grapheme = frame.cellGraphemeAt(index);
        String text;
        if (flags & 0x200 != 0) {
          text = ' ';
        } else {
          text = frame.clusterText(grapheme) ?? String.fromCharCode(code);
        }
        if (code != 32 || grapheme != 0) hasContent = true;
        buffer.write(text);
        col += span;
      }
      flush();
      if (!hasContent || spans.isEmpty) continue;
      final runWidth = run.cols * metrics.width;
      final direction = run.level.isOdd ? TextDirection.rtl : TextDirection.ltr;
      final tp = TextPainter(
        text: TextSpan(
          children: spans,
          style: _style(
            runFg < 0 ? frame.cellFgAt(rowBase + startCol) : runFg,
            0,
          ),
        ),
        textDirection: direction,
        maxLines: 1,
        textAlign: TextAlign.start,
      );
      tp.layout(minWidth: runWidth, maxWidth: runWidth);
      tp.paint(
        canvas,
        Offset(
          run.visualCol * metrics.width,
          y + (metrics.height - tp.height) / 2,
        ),
      );
      tp.dispose();
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final theme = profile.theme;
    final bgPaint = Paint()..color = argb(theme.bg);
    canvas.drawRect(Offset.zero & size, bgPaint);

    final cellCount = frame.cells.length;
    // Pass 1: cell background runs.
    for (var row = 0; row < frame.rows; row++) {
      final y = row * metrics.height;
      final rowIndex = row * frame.cols;
      var col = 0;
      while (col < frame.cols) {
        final index = rowIndex + col;
        if (index < 0 || index >= cellCount) break;
        final cellBg = frame.cellBgAt(index);
        final runStart = col;
        col++;
        while (col < frame.cols) {
          final nextIndex = rowIndex + col;
          if (nextIndex < 0 ||
              nextIndex >= cellCount ||
              frame.cellBgAt(nextIndex) != cellBg) {
            break;
          }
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
    }

    _paintImages(canvas, size);
    _paintSearchMatches(canvas);
    _paintSelection(canvas);

    final regular = <String, TextPainter>{};
    // Pass 2: glyphs and decorations.
    for (var row = 0; row < frame.rows; row++) {
      final y = row * metrics.height;
      final rowIndex = row * frame.cols;
      final bidiRow = frame.bidiRowAt(row);
      if (bidiRow != null && bidiRow.runs.isNotEmpty) {
        _paintRtlRow(canvas, rowIndex, bidiRow, y);
        continue;
      }
      var col = 0;
      while (col < frame.cols) {
        final index = rowIndex + col;
        if (index < 0 || index >= cellCount) break;
        final flags = frame.cellFlagsAt(index);
        if (flags & 0x80 != 0) {
          col++;
          continue;
        }
        if (flags & 0x200 != 0) {
          final nextIndex = rowIndex + col + 1;
          final wide =
              col + 1 < frame.cols &&
              nextIndex < cellCount &&
              (frame.cellFlagsAt(nextIndex) & 0x80) != 0;
          col += wide ? 2 : 1;
          continue;
        }
        final fg = frame.cellFgAt(index);
        final styleFlags = flags & 0x3E7F;
        final underlineColor = frame.cellUnderlineColorAt(index);
        final start = col;
        final buffer = StringBuffer();
        var cur = col;
        var expected = 0.0;
        var hasContent = false;
        while (cur < frame.cols) {
          final ci = rowIndex + cur;
          if (ci < 0 || ci >= cellCount) break;
          final cf = frame.cellFlagsAt(ci);
          if (cf & 0x80 != 0 || cf & 0x200 != 0) break;
          final cg = frame.cellGraphemeAt(ci);
          final cr = frame.cellCodeAt(ci);
          final cc = cr == 0 ? 32 : cr;
          if (frame.cellFgAt(ci) != fg ||
              (cf & 0x3E7F) != styleFlags ||
              frame.cellUnderlineColorAt(ci) != underlineColor) {
            break;
          }
          final isBlank = cc == 32 && cg == 0;
          if (isBlank && cur > start) {
            final ni = rowIndex + cur + 1;
            if (ni >= cellCount || (ni % frame.cols) == 0) break;
            final nf = frame.cellFlagsAt(ni);
            if ((nf & 0x80) != 0 || (nf & 0x200) != 0) break;
            final ng = frame.cellGraphemeAt(ni);
            final nr = frame.cellCodeAt(ni);
            final nc = nr == 0 ? 32 : nr;
            if (nc == 32 && ng == 0) break;
            if (frame.cellFgAt(ni) != fg ||
                (nf & 0x3E7F) != styleFlags ||
                frame.cellUnderlineColorAt(ni) != underlineColor) {
              break;
            }
          }
          if (!isBlank) hasContent = true;
          final nextIndex = rowIndex + cur + 1;
          final wide =
              cur + 1 < frame.cols &&
              nextIndex < cellCount &&
              (frame.cellFlagsAt(nextIndex) & 0x80) != 0;
          final span = wide ? 2 : 1;
          final cluster = frame.clusterText(cg);
          if (cluster != null) {
            buffer.write(cluster);
          } else if (cc == 32) {
            buffer.write(' ');
          } else {
            buffer.writeCharCode(cc);
          }
          expected += span * metrics.width;
          cur += span;
        }
        if (!hasContent) {
          col = cur > start ? cur : start + 1;
          continue;
        }
        final text = buffer.toString();
        final style = _style(fg, styleFlags);
        final key = '$fg|$styleFlags|${metrics.fontSize}|${metrics.fontFamily}';
        final tp = regular.putIfAbsent(key, () {
          return TextPainter(
            text: TextSpan(text: '', style: style),
            textDirection: TextDirection.ltr,
          );
        });
        tp.text = TextSpan(text: text, style: style);
        tp.layout();
        if ((tp.width - expected).abs() > 0.5) {
          var c = start;
          while (c < cur) {
            final ci = rowIndex + c;
            if (ci < 0 || ci >= cellCount) {
              c++;
              continue;
            }
            final cf = frame.cellFlagsAt(ci);
            if ((cf & 0x80) != 0 || (cf & 0x200) != 0) {
              c++;
              continue;
            }
            final cg = frame.cellGraphemeAt(ci);
            final cr = frame.cellCodeAt(ci);
            final cc = cr == 0 ? 32 : cr;
            final nextIndex = rowIndex + c + 1;
            final wide =
                c + 1 < frame.cols &&
                nextIndex < cellCount &&
                (frame.cellFlagsAt(nextIndex) & 0x80) != 0;
            final span = wide ? 2 : 1;
            if (!(cc == 32 && cg == 0)) {
              final txt = frame.clusterText(cg) ?? String.fromCharCode(cc);
              _paintGlyph(
                canvas,
                txt,
                frame.cellFgAt(ci),
                frame.cellFlagsAt(ci) & 0x3E7F,
                c * metrics.width,
                y,
                span * metrics.width,
                frame.cellUnderlineColorAt(ci),
              );
            }
            c += span;
          }
        } else {
          final dx = start * metrics.width;
          final dy = y + (metrics.height - tp.height) / 2;
          tp.paint(canvas, Offset(dx, dy));
          _paintDecorations(
            canvas,
            dx,
            y,
            expected,
            fg,
            styleFlags,
            underlineColor,
          );
        }
        col = cur;
      }
    }
    for (final tp in regular.values) {
      tp.dispose();
    }
    _paintLinkUnderlines(canvas);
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
      for (final span in frame.visualSpansForLogicalSpan(
        row,
        from,
        to - from + 1,
      )) {
        final (spanFrom, spanTo) = span;
        canvas.drawRect(
          Rect.fromLTWH(
            spanFrom * metrics.width,
            row * metrics.height,
            (spanTo - spanFrom + 1) * metrics.width,
            metrics.height + 0.5,
          ),
          Paint()..color = base.withValues(alpha: current ? .58 : .28),
        );
        if (current) {
          canvas.drawRect(
            Rect.fromLTWH(
              spanFrom * metrics.width,
              row * metrics.height,
              (spanTo - spanFrom + 1) * metrics.width,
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
  }

  void _paintSelection(Canvas canvas) {
    final sel = selection;
    if (sel == null) return;
    final (start, end) = sel;
    final color = Color(profile.theme.selection);
    void paintLogicalRange(int row, int from, int to) {
      if (to < from) return;
      for (final span in frame.visualSpansForLogicalRange(row, from, to)) {
        final (spanFrom, spanTo) = span;
        canvas.drawRect(
          Rect.fromLTWH(
            spanFrom * metrics.width,
            row * metrics.height,
            (spanTo - spanFrom + 1) * metrics.width,
            metrics.height + 0.5,
          ),
          Paint()..color = color,
        );
      }
    }

    if (rectangularSelection) {
      final firstLine = math.min(start.line, end.line);
      final lastLine = math.max(start.line, end.line);
      final from = math.min(start.col, end.col).clamp(0, frame.cols - 1);
      final to = math.max(start.col, end.col).clamp(0, frame.cols - 1);
      for (var row = 0; row < frame.rows; row++) {
        final line = frame.viewportStart + row;
        if (line < firstLine || line > lastLine) continue;
        paintLogicalRange(row, from, to);
      }
      return;
    }
    for (var row = 0; row < frame.rows; row++) {
      final line = frame.viewportStart + row;
      if (line < start.line || line > end.line) continue;
      final from = line == start.line ? start.col : 0;
      final to = line == end.line ? end.col : frame.cols - 1;
      paintLogicalRange(row, from, to);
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
      final y = (row + 1) * metrics.height - 1.5;
      for (final span in frame.visualSpansForLogicalSpan(
        row,
        link.col,
        link.length,
      )) {
        final (from, to) = span;
        canvas.drawLine(
          Offset(from * metrics.width, y),
          Offset((to + 1) * metrics.width, y),
          paint,
        );
      }
    }
  }

  bool _sameImages(Map<int, ui.Image> a, Map<int, ui.Image> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!identical(b[entry.key], entry.value)) return false;
    }
    return true;
  }

  @override
  bool shouldRepaint(covariant _TerminalPainter old) {
    return old.frame.revision != frame.revision ||
        old.selection != selection ||
        old.rectangularSelection != rectangularSelection ||
        !_sameImages(old.images, images) ||
        old.frame.links != frame.links ||
        !identical(old.searchMatches, searchMatches) ||
        old.searchCurrentIndex != searchCurrentIndex ||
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
    String shape;
    bool blink;
    if (frame.cursorStyle != 0) {
      final cs = frame.cursorStyle.clamp(1, 6);
      blink = cs.isOdd;
      shape = switch ((cs + 1) ~/ 2) {
        1 => 'block',
        2 => 'underline',
        _ => 'bar',
      };
    } else {
      final style = profile.cursorStyle;
      blink = style.contains('blink');
      shape = style.startsWith('block')
          ? 'block'
          : style.startsWith('underline')
          ? 'underline'
          : 'bar';
    }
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
    if (shape == 'block') {
      canvas.drawRect(rect, Paint()..color = color.withValues(alpha: .75));
    } else if (shape == 'underline') {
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
        old.frame.cursorStyle != frame.cursorStyle ||
        old.profile.theme.cursor != profile.theme.cursor;
  }
}
