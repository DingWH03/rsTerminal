import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Scroll behavior that can optionally include mouse-drag scrolling.
///
/// Sidebar file lists disable mouse drag scrolling so a left-button drag on a
/// file row can start a native file drag instead of competing with scrolling.
/// Touch, pen and trackpad scrolling stay enabled in both modes.
class AppDragScrollBehavior extends MaterialScrollBehavior {
  const AppDragScrollBehavior({this.includeMouse = true});

  final bool includeMouse;

  @override
  Set<PointerDeviceKind> get dragDevices => includeMouse
      ? const {
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
          PointerDeviceKind.trackpad,
        }
      : const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
          PointerDeviceKind.trackpad,
        };
}
