import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Cohesive file-manager glyph family.
///
/// Shares the sidebar navigation icon language: 24×24 optical grid, rounded
/// strokes, consistent caps/joins and compact proportions. `filled` adds a
/// subtle tint for containers such as folders without becoming heavy.
enum AppFileGlyph {
  back,
  forward,
  up,
  refresh,
  folderPlus,
  paste,
  transfers,
  sliders,
  search,
  close,
  copy,
  cut,
  rename,
  delete,
  folder,
  file,
  link,
  chevronRight,
  chevronDown,
  arrowUp,
  arrowDown,
  cloud,
  local,
  check,
  alert,
  stop,
  select,
  info,
  clock,
}

class AppFileGlyphIcon extends StatelessWidget {
  const AppFileGlyphIcon(
    this.glyph, {
    super.key,
    this.size = 20,
    this.color,
    this.filled = false,
    this.strokeWidth = 1.75,
  });

  final AppFileGlyph glyph;
  final double size;
  final Color? color;
  final bool filled;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final resolved =
        color ??
        iconTheme.color ??
        Theme.of(context).colorScheme.onSurfaceVariant;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _AppFileGlyphPainter(
            glyph: glyph,
            color: resolved,
            filled: filled,
            strokeWidth: strokeWidth,
          ),
        ),
      ),
    );
  }
}

class _AppFileGlyphPainter extends CustomPainter {
  const _AppFileGlyphPainter({
    required this.glyph,
    required this.color,
    required this.filled,
    required this.strokeWidth,
  });

  final AppFileGlyph glyph;
  final Color color;
  final bool filled;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    // Keep every glyph square and optically centered even when a layout box
    // is only tight in one axis (for example the expand/collapse tree gutter).
    final scale = math.min(size.width, size.height) / 24;
    final offsetX = (size.width - 24 * scale) / 2;
    final offsetY = (size.height - 24 * scale) / 2;
    canvas.translate(offsetX, offsetY);
    canvas.scale(scale);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color.withValues(alpha: .15)
      ..style = PaintingStyle.fill;
    final solid = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    switch (glyph) {
      case AppFileGlyph.back:
        _back(canvas, stroke);
      case AppFileGlyph.forward:
        _forward(canvas, stroke);
      case AppFileGlyph.up:
        _up(canvas, stroke);
      case AppFileGlyph.refresh:
        _refresh(canvas, stroke, solid);
      case AppFileGlyph.folderPlus:
        _folderPlus(canvas, stroke);
      case AppFileGlyph.paste:
        _paste(canvas, stroke);
      case AppFileGlyph.transfers:
        _transfers(canvas, stroke);
      case AppFileGlyph.sliders:
        _sliders(canvas, stroke);
      case AppFileGlyph.search:
        _search(canvas, stroke);
      case AppFileGlyph.close:
        _close(canvas, stroke);
      case AppFileGlyph.copy:
        _copy(canvas, stroke);
      case AppFileGlyph.cut:
        _cut(canvas, stroke);
      case AppFileGlyph.rename:
        _rename(canvas, stroke);
      case AppFileGlyph.delete:
        _delete(canvas, stroke);
      case AppFileGlyph.folder:
        _folder(canvas, stroke, fill);
      case AppFileGlyph.file:
        _file(canvas, stroke, fill);
      case AppFileGlyph.link:
        _link(canvas, stroke);
      case AppFileGlyph.chevronRight:
        _chevronRight(canvas, stroke);
      case AppFileGlyph.chevronDown:
        _chevronDown(canvas, stroke);
      case AppFileGlyph.arrowUp:
        _arrowUp(canvas, stroke);
      case AppFileGlyph.arrowDown:
        _arrowDown(canvas, stroke);
      case AppFileGlyph.cloud:
        _cloud(canvas, stroke);
      case AppFileGlyph.local:
        _local(canvas, stroke);
      case AppFileGlyph.check:
        _check(canvas, stroke);
      case AppFileGlyph.alert:
        _alert(canvas, stroke, solid);
      case AppFileGlyph.stop:
        _stop(canvas, stroke, solid);
      case AppFileGlyph.select:
        _select(canvas, stroke);
      case AppFileGlyph.info:
        _info(canvas, stroke, solid);
      case AppFileGlyph.clock:
        _clock(canvas, stroke);
    }
    canvas.restore();
  }

  void _back(Canvas canvas, Paint stroke) {
    final path = Path()
      ..moveTo(18.8, 12.0)
      ..lineTo(5.4, 12.0)
      ..moveTo(10.8, 6.6)
      ..lineTo(5.4, 12.0)
      ..lineTo(10.8, 17.4);
    canvas.drawPath(path, stroke);
  }

  void _forward(Canvas canvas, Paint stroke) {
    final path = Path()
      ..moveTo(5.2, 12.0)
      ..lineTo(18.6, 12.0)
      ..moveTo(13.2, 6.6)
      ..lineTo(18.6, 12.0)
      ..lineTo(13.2, 17.4);
    canvas.drawPath(path, stroke);
  }

  void _up(Canvas canvas, Paint stroke) {
    final path = Path()
      ..moveTo(12.0, 18.8)
      ..lineTo(12.0, 5.4)
      ..moveTo(6.6, 10.8)
      ..lineTo(12.0, 5.4)
      ..lineTo(17.4, 10.8);
    canvas.drawPath(path, stroke);
  }

  void _refresh(Canvas canvas, Paint stroke, Paint solid) {
    const radius = 7.2;
    final rect = Rect.fromCircle(
      center: const Offset(12.0, 12.0),
      radius: radius,
    );
    const start = math.pi * 0.28;
    const sweep = math.pi * 1.48;
    canvas.drawArc(rect, start, sweep, false, stroke);
    final endAngle = start + sweep;
    final end = Offset(
      12.0 + radius * math.cos(endAngle),
      12.0 + radius * math.sin(endAngle),
    );
    final tangent = Offset(-math.sin(endAngle), math.cos(endAngle));
    final normal = Offset(-tangent.dy, tangent.dx);
    final base = end - tangent * 3.1;
    final wing1 = base + normal * 2.0;
    final wing2 = base - normal * 2.0;
    final head = Path()
      ..moveTo(end.dx, end.dy)
      ..lineTo(wing1.dx, wing1.dy)
      ..lineTo(wing2.dx, wing2.dy)
      ..close();
    canvas.drawPath(head, solid);
  }

  Path _folderPath() => Path()
    ..moveTo(3.8, 8.2)
    ..quadraticBezierTo(3.8, 6.6, 5.4, 6.6)
    ..lineTo(9.1, 6.6)
    ..lineTo(11.1, 8.5)
    ..lineTo(18.6, 8.5)
    ..quadraticBezierTo(20.2, 8.5, 20.2, 10.1)
    ..lineTo(20.2, 16.8)
    ..quadraticBezierTo(20.2, 18.4, 18.6, 18.4)
    ..lineTo(5.4, 18.4)
    ..quadraticBezierTo(3.8, 18.4, 3.8, 16.8)
    ..close();

  void _folder(Canvas canvas, Paint stroke, Paint fill) {
    final path = _folderPath();
    if (filled) canvas.drawPath(path, fill);
    canvas.drawPath(path, stroke);
  }

  void _folderPlus(Canvas canvas, Paint stroke) {
    final path = Path()
      ..moveTo(3.8, 8.0)
      ..quadraticBezierTo(3.8, 6.4, 5.4, 6.4)
      ..lineTo(9.1, 6.4)
      ..lineTo(11.1, 8.3)
      ..lineTo(18.6, 8.3)
      ..quadraticBezierTo(20.2, 8.3, 20.2, 9.9)
      ..lineTo(20.2, 16.9)
      ..quadraticBezierTo(20.2, 18.5, 18.6, 18.5)
      ..lineTo(5.4, 18.5)
      ..quadraticBezierTo(3.8, 18.5, 3.8, 16.9)
      ..close();
    canvas.drawPath(path, stroke);
    canvas.drawLine(const Offset(9.4, 13.4), const Offset(14.6, 13.4), stroke);
    canvas.drawLine(const Offset(12.0, 10.8), const Offset(12.0, 16.0), stroke);
  }

  void _paste(Canvas canvas, Paint stroke) {
    final board = RRect.fromRectAndRadius(
      const Rect.fromLTRB(5.2, 5.2, 18.8, 20.0),
      const Radius.circular(2.4),
    );
    final clip = RRect.fromRectAndRadius(
      const Rect.fromLTRB(8.4, 3.4, 15.6, 7.5),
      const Radius.circular(1.6),
    );
    canvas.drawRRect(board, stroke);
    canvas.drawRRect(clip, stroke);
    canvas.drawLine(const Offset(8.9, 12.4), const Offset(15.1, 12.4), stroke);
    canvas.drawLine(const Offset(8.9, 15.8), const Offset(13.4, 15.8), stroke);
  }

  void _transfers(Canvas canvas, Paint stroke) {
    final path = Path()
      ..moveTo(8.6, 18.2)
      ..lineTo(8.6, 5.8)
      ..moveTo(5.4, 9.0)
      ..lineTo(8.6, 5.8)
      ..lineTo(11.8, 9.0)
      ..moveTo(15.4, 5.8)
      ..lineTo(15.4, 18.2)
      ..moveTo(12.2, 15.0)
      ..lineTo(15.4, 18.2)
      ..lineTo(18.6, 15.0);
    canvas.drawPath(path, stroke);
  }

  void _sliders(Canvas canvas, Paint stroke) {
    void row(double y, double knobX, double leftEnd, double rightStart) {
      canvas.drawLine(Offset(4.0, y), Offset(leftEnd, y), stroke);
      canvas.drawLine(Offset(rightStart, y), Offset(20.0, y), stroke);
      canvas.drawCircle(Offset(knobX, y), 2.15, stroke);
    }

    row(6.6, 9.0, 6.8, 11.2);
    row(12.0, 15.0, 12.8, 17.2);
    row(17.4, 8.0, 5.8, 10.2);
  }

  void _search(Canvas canvas, Paint stroke) {
    canvas.drawCircle(const Offset(10.6, 10.6), 5.8, stroke);
    canvas.drawLine(const Offset(14.9, 14.9), const Offset(19.6, 19.6), stroke);
  }

  void _close(Canvas canvas, Paint stroke) {
    canvas.drawLine(const Offset(6.8, 6.8), const Offset(17.2, 17.2), stroke);
    canvas.drawLine(const Offset(17.2, 6.8), const Offset(6.8, 17.2), stroke);
  }

  void _copy(Canvas canvas, Paint stroke) {
    final front = RRect.fromRectAndRadius(
      const Rect.fromLTRB(8.6, 4.6, 19.2, 15.4),
      const Radius.circular(2.2),
    );
    final back = Path()
      ..moveTo(15.8, 8.0)
      ..lineTo(7.4, 8.0)
      ..quadraticBezierTo(5.4, 8.0, 5.4, 10.0)
      ..lineTo(5.4, 17.6)
      ..quadraticBezierTo(5.4, 19.6, 7.4, 19.6)
      ..lineTo(14.8, 19.6)
      ..quadraticBezierTo(16.8, 19.6, 16.8, 17.6)
      ..lineTo(16.8, 16.2);
    canvas.drawPath(back, stroke);
    canvas.drawRRect(front, stroke);
  }

  void _cut(Canvas canvas, Paint stroke) {
    canvas.drawCircle(const Offset(7.0, 7.0), 2.5, stroke);
    canvas.drawCircle(const Offset(7.0, 17.0), 2.5, stroke);
    canvas.drawLine(const Offset(8.9, 8.6), const Offset(19.0, 17.2), stroke);
    canvas.drawLine(const Offset(8.9, 15.4), const Offset(19.0, 6.8), stroke);
  }

  void _rename(Canvas canvas, Paint stroke) {
    final body = Path()
      ..moveTo(4.8, 19.2)
      ..lineTo(5.7, 15.2)
      ..lineTo(15.6, 5.3)
      ..lineTo(18.7, 8.4)
      ..lineTo(8.8, 18.3)
      ..close();
    canvas.drawPath(body, stroke);
    canvas.drawLine(const Offset(13.6, 7.3), const Offset(16.7, 10.4), stroke);
  }

  void _delete(Canvas canvas, Paint stroke) {
    final path = Path()
      ..moveTo(5.0, 7.2)
      ..lineTo(19.0, 7.2)
      ..moveTo(9.3, 7.2)
      ..lineTo(9.3, 5.4)
      ..quadraticBezierTo(9.3, 4.4, 10.3, 4.4)
      ..lineTo(13.7, 4.4)
      ..quadraticBezierTo(14.7, 4.4, 14.7, 5.4)
      ..lineTo(14.7, 7.2)
      ..moveTo(6.6, 7.4)
      ..lineTo(7.4, 18.4)
      ..quadraticBezierTo(7.5, 20.0, 9.1, 20.0)
      ..lineTo(14.9, 20.0)
      ..quadraticBezierTo(16.5, 20.0, 16.6, 18.4)
      ..lineTo(17.4, 7.4)
      ..moveTo(10.2, 10.8)
      ..lineTo(10.2, 16.2)
      ..moveTo(13.8, 10.8)
      ..lineTo(13.8, 16.2);
    canvas.drawPath(path, stroke);
  }

  void _file(Canvas canvas, Paint stroke, Paint fill) {
    final path = Path()
      ..moveTo(8.3, 3.8)
      ..lineTo(13.6, 3.8)
      ..lineTo(18.0, 8.2)
      ..lineTo(18.0, 18.1)
      ..quadraticBezierTo(18.0, 20.2, 15.9, 20.2)
      ..lineTo(8.1, 20.2)
      ..quadraticBezierTo(6.0, 20.2, 6.0, 18.1)
      ..lineTo(6.0, 6.0)
      ..quadraticBezierTo(6.0, 3.8, 8.3, 3.8)
      ..close();
    if (filled) canvas.drawPath(path, fill);
    canvas.drawPath(path, stroke);
    final fold = Path()
      ..moveTo(13.6, 3.8)
      ..lineTo(13.6, 8.2)
      ..lineTo(18.0, 8.2);
    canvas.drawPath(fold, stroke);
  }

  void _link(Canvas canvas, Paint stroke) {
    canvas.save();
    canvas.translate(12.0, 12.0);
    canvas.rotate(-math.pi / 4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-7.4, -2.0, 8.4, 4.0),
        const Radius.circular(2.0),
      ),
      stroke,
    );
    canvas.drawLine(const Offset(-1.4, 0.0), const Offset(1.4, 0.0), stroke);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-1.0, -2.0, 8.4, 4.0),
        const Radius.circular(2.0),
      ),
      stroke,
    );
    canvas.restore();
  }

  void _chevronRight(Canvas canvas, Paint stroke) {
    final path = Path()
      ..moveTo(9.4, 6.6)
      ..lineTo(14.6, 12.0)
      ..lineTo(9.4, 17.4);
    canvas.drawPath(path, stroke);
  }

  void _chevronDown(Canvas canvas, Paint stroke) {
    final path = Path()
      ..moveTo(6.6, 9.4)
      ..lineTo(12.0, 14.6)
      ..lineTo(17.4, 9.4);
    canvas.drawPath(path, stroke);
  }

  void _arrowUp(Canvas canvas, Paint stroke) {
    final path = Path()
      ..moveTo(12.0, 18.8)
      ..lineTo(12.0, 5.4)
      ..moveTo(6.6, 10.8)
      ..lineTo(12.0, 5.4)
      ..lineTo(17.4, 10.8);
    canvas.drawPath(path, stroke);
  }

  void _arrowDown(Canvas canvas, Paint stroke) {
    final path = Path()
      ..moveTo(12.0, 5.2)
      ..lineTo(12.0, 18.6)
      ..moveTo(6.6, 13.2)
      ..lineTo(12.0, 18.6)
      ..lineTo(17.4, 13.2);
    canvas.drawPath(path, stroke);
  }

  void _cloud(Canvas canvas, Paint stroke) {
    final path = Path()
      ..moveTo(7.2, 18.0)
      ..cubicTo(4.2, 18.0, 3.0, 15.9, 3.6, 13.6)
      ..cubicTo(4.0, 11.8, 5.7, 10.8, 7.4, 11.0)
      ..cubicTo(8.1, 8.6, 10.0, 7.2, 12.3, 7.2)
      ..cubicTo(15.1, 7.2, 17.3, 9.3, 17.5, 12.0)
      ..cubicTo(19.2, 12.2, 20.5, 13.6, 20.4, 15.2)
      ..cubicTo(20.3, 16.9, 18.9, 18.0, 17.2, 18.0)
      ..close();
    canvas.drawPath(path, stroke);
  }

  void _local(Canvas canvas, Paint stroke) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(3.6, 4.8, 20.4, 15.8),
        const Radius.circular(2.2),
      ),
      stroke,
    );
    final stand = Path()
      ..moveTo(12.0, 15.8)
      ..lineTo(12.0, 19.0)
      ..moveTo(8.4, 19.4)
      ..lineTo(15.6, 19.4);
    canvas.drawPath(stand, stroke);
  }

  void _check(Canvas canvas, Paint stroke) {
    final path = Path()
      ..moveTo(5.2, 12.6)
      ..lineTo(9.8, 17.2)
      ..lineTo(18.8, 7.6);
    canvas.drawPath(path, stroke);
  }

  void _alert(Canvas canvas, Paint stroke, Paint solid) {
    canvas.drawCircle(const Offset(12.0, 12.0), 8.0, stroke);
    canvas.drawLine(const Offset(12.0, 7.6), const Offset(12.0, 13.0), stroke);
    canvas.drawCircle(const Offset(12.0, 16.4), 0.9, solid);
  }

  void _stop(Canvas canvas, Paint stroke, Paint solid) {
    canvas.drawCircle(const Offset(12.0, 12.0), 8.0, stroke);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(9.2, 9.2, 14.8, 14.8),
        const Radius.circular(1.2),
      ),
      solid,
    );
  }

  void _select(Canvas canvas, Paint stroke) {
    final box = RRect.fromRectAndRadius(
      const Rect.fromLTRB(4.4, 4.4, 19.6, 19.6),
      const Radius.circular(4.0),
    );
    canvas.drawRRect(box, stroke);
    final check = Path()
      ..moveTo(8.4, 12.2)
      ..lineTo(11.1, 14.9)
      ..lineTo(15.8, 9.5);
    canvas.drawPath(check, stroke);
  }

  void _info(Canvas canvas, Paint stroke, Paint solid) {
    canvas.drawCircle(const Offset(12.0, 12.0), 8.0, stroke);
    canvas.drawLine(const Offset(12.0, 11.0), const Offset(12.0, 16.2), stroke);
    canvas.drawCircle(const Offset(12.0, 7.8), 0.9, solid);
  }

  void _clock(Canvas canvas, Paint stroke) {
    canvas.drawCircle(const Offset(12.0, 12.0), 8.0, stroke);
    final hands = Path()
      ..moveTo(12.0, 7.4)
      ..lineTo(12.0, 12.0)
      ..lineTo(15.4, 14.1);
    canvas.drawPath(hands, stroke);
  }

  @override
  bool shouldRepaint(covariant _AppFileGlyphPainter oldDelegate) =>
      oldDelegate.glyph != glyph ||
      oldDelegate.color != color ||
      oldDelegate.filled != filled ||
      oldDelegate.strokeWidth != strokeWidth;
}
