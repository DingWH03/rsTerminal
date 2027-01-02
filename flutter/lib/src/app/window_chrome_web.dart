import 'package:flutter/widgets.dart';

const double kDesktopMinWidth = 420;
const double kDesktopMinHeight = 480;

final DesktopWindowController desktopWindow = DesktopWindowController();

class DesktopWindowController extends ChangeNotifier {
  bool get active => false;
  bool get maximized => false;
  bool get fullScreen => false;
  bool get isBackground => false;
  bool get platformSupported => false;

  Future<void> init({
    double maxInitialWidth = 1280,
    double maxInitialHeight = 800,
    Size minimumSize = const Size(kDesktopMinWidth, kDesktopMinHeight),
    String title = 'RsTerminal',
    bool preventClose = false,
    bool resizable = true,
    bool nativeTitleBar = false,
  }) async {}

  Future<void> minimize() async {}
  Future<void> toggleMaximize() async {}
  Future<void> close() async {}
  Future<void> setFullScreen(bool value) async {}
  Future<void> toggleFullScreen() async {}
  Future<void> startDragging() async {}
}

class DesktopResizeArea extends StatelessWidget {
  const DesktopResizeArea({
    super.key,
    required this.resizeEdgeSize,
    required this.child,
  });

  final double resizeEdgeSize;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
