import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Touch-mode selection handle size. The Material default is 22 logical px,
/// which is awkward to drag on a phone; 30 px gives a noticeably larger knob
/// without covering much text.
const double appTouchSelectionHandleSize = 30.0;

/// Larger Material-style selection handles used in touch mode.
class AppTouchTextSelectionControls extends MaterialTextSelectionControls
    with TextSelectionHandleControls {
  AppTouchTextSelectionControls();

  @override
  Size getHandleSize(double textLineHeight) =>
      const Size(appTouchSelectionHandleSize, appTouchSelectionHandleSize);

  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textHeight, [
    VoidCallback? onTap,
  ]) {
    final theme = Theme.of(context);
    final handleColor =
        TextSelectionTheme.of(context).selectionHandleColor ??
        theme.colorScheme.primary;
    final handle = SizedBox.square(
      dimension: appTouchSelectionHandleSize,
      child: CustomPaint(
        painter: _AppTextSelectionHandlePainter(color: handleColor),
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.translucent,
        ),
      ),
    );

    // Match Material's onion handle pointing up / up-right / up-left.
    return switch (type) {
      TextSelectionHandleType.left => Transform.rotate(
        angle: math.pi / 2.0,
        child: handle,
      ),
      TextSelectionHandleType.right => handle,
      TextSelectionHandleType.collapsed => Transform.rotate(
        angle: math.pi / 4.0,
        child: handle,
      ),
    };
  }

  @override
  Offset getHandleAnchor(TextSelectionHandleType type, double textLineHeight) {
    return switch (type) {
      TextSelectionHandleType.collapsed => const Offset(
        appTouchSelectionHandleSize / 2,
        -4,
      ),
      TextSelectionHandleType.left => const Offset(
        appTouchSelectionHandleSize,
        0,
      ),
      TextSelectionHandleType.right => Offset.zero,
    };
  }
}

final TextSelectionControls appTouchTextSelectionControls =
    AppTouchTextSelectionControls();

class _AppTextSelectionHandlePainter extends CustomPainter {
  _AppTextSelectionHandlePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final radius = size.width / 2.0;
    final circle = Rect.fromCircle(
      center: Offset(radius, radius),
      radius: radius,
    );
    final point = Rect.fromLTWH(0.0, 0.0, radius, radius);
    final path = Path()
      ..addOval(circle)
      ..addRect(point);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _AppTextSelectionHandlePainter oldDelegate) =>
      oldDelegate.color != color;
}
