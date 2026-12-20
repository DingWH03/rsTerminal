import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Scroll behavior that also allows dragging with a mouse, matching touch
/// scrolling on desktop.
class AppDragScrollBehavior extends MaterialScrollBehavior {
  const AppDragScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.trackpad,
  };
}
