import 'package:material_ui/material_ui.dart';

/// Semantic sidebar/navigation glyphs drawn as one cohesive vector family.
/// All glyphs share a 24×24 grid, rounded stroke caps and the same optical box.
enum AppNavGlyph { home, sessions, connections, commands, files, monitor }

class AppNavGlyphIcon extends StatelessWidget {
  const AppNavGlyphIcon({
    super.key,
    required this.glyph,
    this.active = false,
    this.size = 20,
    this.color,
  });

  final AppNavGlyph glyph;
  final bool active;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final resolved =
        color ??
        (active ? scheme.onSecondaryContainer : scheme.onSurfaceVariant);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _AppNavGlyphPainter(
            glyph: glyph,
            color: resolved,
            active: active,
          ),
        ),
      ),
    );
  }
}

class _AppNavGlyphPainter extends CustomPainter {
  const _AppNavGlyphPainter({
    required this.glyph,
    required this.color,
    required this.active,
  });

  final AppNavGlyph glyph;
  final Color color;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = active ? 2.0 : 1.75
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color.withValues(alpha: active ? .16 : 0)
      ..style = PaintingStyle.fill;
    switch (glyph) {
      case AppNavGlyph.home:
        _home(canvas, stroke, fill);
      case AppNavGlyph.sessions:
        _sessions(canvas, stroke, fill);
      case AppNavGlyph.connections:
        _connections(canvas, stroke, fill);
      case AppNavGlyph.commands:
        _commands(canvas, stroke, fill);
      case AppNavGlyph.files:
        _files(canvas, stroke, fill);
      case AppNavGlyph.monitor:
        _monitor(canvas, stroke, fill);
    }
    canvas.restore();
  }

  void _home(Canvas canvas, Paint stroke, Paint fill) {
    final body = Path()
      ..moveTo(5.0, 10.4)
      ..lineTo(5.0, 18.9)
      ..quadraticBezierTo(5.0, 20.4, 6.5, 20.4)
      ..lineTo(17.5, 20.4)
      ..quadraticBezierTo(19.0, 20.4, 19.0, 18.9)
      ..lineTo(19.0, 10.4);
    if (active) canvas.drawPath(body, fill);
    canvas.drawPath(body, stroke);
    final roof = Path()
      ..moveTo(3.6, 11.0)
      ..lineTo(11.2, 4.1)
      ..quadraticBezierTo(12.0, 3.4, 12.8, 4.1)
      ..lineTo(20.4, 11.0);
    canvas.drawPath(roof, stroke);
    final door = Path()
      ..moveTo(10.2, 20.4)
      ..lineTo(10.2, 15.3)
      ..quadraticBezierTo(10.2, 14.3, 11.2, 14.3)
      ..lineTo(12.8, 14.3)
      ..quadraticBezierTo(13.8, 14.3, 13.8, 15.3)
      ..lineTo(13.8, 20.4);
    canvas.drawPath(door, stroke);
  }

  void _sessions(Canvas canvas, Paint stroke, Paint fill) {
    final back = RRect.fromRectAndRadius(
      const Rect.fromLTRB(3.8, 6.4, 16.2, 19.2),
      const Radius.circular(2.4),
    );
    canvas.drawRRect(back, stroke);
    final front = RRect.fromRectAndRadius(
      const Rect.fromLTRB(8.0, 4.5, 20.3, 17.3),
      const Radius.circular(2.4),
    );
    if (active) canvas.drawRRect(front, fill);
    canvas.drawRRect(front, stroke);
    canvas.drawLine(const Offset(8.2, 8.3), const Offset(20.1, 8.3), stroke);
    canvas.drawLine(const Offset(10.7, 11.2), const Offset(16.2, 11.2), stroke);
  }

  void _connections(Canvas canvas, Paint stroke, Paint fill) {
    final links = Path()
      ..moveTo(7.5, 11.1)
      ..cubicTo(9.6, 10.1, 12.0, 8.6, 15.8, 7.4)
      ..moveTo(7.5, 12.9)
      ..cubicTo(9.6, 13.9, 12.0, 15.4, 15.8, 16.6);
    canvas.drawPath(links, stroke);
    final left = const Offset(5.4, 12.0);
    final top = const Offset(18.2, 6.8);
    final bottom = const Offset(18.2, 17.2);
    for (final center in [left, top, bottom]) {
      if (active) canvas.drawCircle(center, 2.15, fill);
      canvas.drawCircle(center, 2.15, stroke);
    }
  }

  void _commands(Canvas canvas, Paint stroke, Paint fill) {
    canvas.drawLine(const Offset(4.0, 7.0), const Offset(11.4, 7.0), stroke);
    canvas.drawLine(const Offset(4.0, 12.0), const Offset(9.6, 12.0), stroke);
    canvas.drawLine(const Offset(4.0, 17.0), const Offset(11.9, 17.0), stroke);
    final play = Path()
      ..moveTo(14.6, 8.5)
      ..lineTo(20.0, 12.0)
      ..lineTo(14.6, 15.5)
      ..close();
    if (active) canvas.drawPath(play, fill);
    canvas.drawPath(play, stroke);
  }

  void _files(Canvas canvas, Paint stroke, Paint fill) {
    final folder = Path()
      ..moveTo(3.7, 8.2)
      ..quadraticBezierTo(3.7, 6.5, 5.4, 6.5)
      ..lineTo(9.1, 6.5)
      ..lineTo(11.0, 8.4)
      ..lineTo(18.6, 8.4)
      ..quadraticBezierTo(20.3, 8.4, 20.3, 10.1)
      ..lineTo(20.3, 16.8)
      ..quadraticBezierTo(20.3, 18.5, 18.6, 18.5)
      ..lineTo(5.4, 18.5)
      ..quadraticBezierTo(3.7, 18.5, 3.7, 16.8)
      ..close();
    if (active) canvas.drawPath(folder, fill);
    canvas.drawPath(folder, stroke);
    final edge = Path()
      ..moveTo(3.9, 10.4)
      ..quadraticBezierTo(8.0, 11.7, 12.0, 10.7)
      ..quadraticBezierTo(16.0, 9.8, 20.1, 10.4);
    canvas.drawPath(edge, stroke);
  }

  void _monitor(Canvas canvas, Paint stroke, Paint fill) {
    final screen = RRect.fromRectAndRadius(
      const Rect.fromLTRB(3.7, 5.0, 20.3, 16.4),
      const Radius.circular(2.2),
    );
    if (active) canvas.drawRRect(screen, fill);
    canvas.drawRRect(screen, stroke);
    canvas.drawLine(const Offset(12.0, 16.4), const Offset(12.0, 19.4), stroke);
    canvas.drawLine(const Offset(8.4, 19.5), const Offset(15.6, 19.5), stroke);
    final pulse = Path()
      ..moveTo(6.7, 11.1)
      ..lineTo(9.3, 11.1)
      ..lineTo(10.7, 8.6)
      ..lineTo(12.6, 13.8)
      ..lineTo(14.0, 11.1)
      ..lineTo(17.3, 11.1);
    canvas.drawPath(pulse, stroke);
  }

  @override
  bool shouldRepaint(covariant _AppNavGlyphPainter oldDelegate) =>
      oldDelegate.glyph != glyph ||
      oldDelegate.color != color ||
      oldDelegate.active != active;
}
