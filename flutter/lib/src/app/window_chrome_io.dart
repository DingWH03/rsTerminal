// ignore_for_file: deprecated_member_use

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:screen_retriever/legacy.dart';
import 'package:window_manager/legacy.dart';

/// Desktop window minimums. Desktop windows may still shrink into the narrow
/// drawer layout; only screens smaller than this are scaled down as a fallback.
const double kDesktopMinWidth = 420;
const double kDesktopMinHeight = 480;

/// Owns the custom desktop title bar / window controls.
final DesktopWindowController desktopWindow = DesktopWindowController();

class DesktopWindowController extends ChangeNotifier {
  bool _active = false;
  bool _maximized = false;
  bool _fullScreen = false;
  bool _focused = true;
  bool _minimized = false;
  _WindowEvents? _listener;

  /// Whether desktop window customization initialized successfully.
  bool get active => _active;
  bool get maximized => _maximized;
  bool get fullScreen => _fullScreen;
  bool get isBackground => !_focused || _minimized;

  bool get platformSupported =>
      !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  Future<void> init({
    double maxInitialWidth = 1280,
    double maxInitialHeight = 800,
    Size minimumSize = const Size(kDesktopMinWidth, kDesktopMinHeight),
    String title = 'RsTerminal',
    bool preventClose = false,
    bool resizable = true,
    bool nativeTitleBar = false,
  }) async {
    if (!platformSupported || _active) return;
    try {
      await windowManager.ensureInitialized();
      if (preventClose) await windowManager.setPreventClose(true);
      if (!resizable) await windowManager.setResizable(false);
      var workSize = Size(maxInitialWidth, maxInitialHeight);
      var workOrigin = Offset.zero;
      try {
        final display = await screenRetriever.getPrimaryDisplay();
        workSize = display.visibleSize ?? display.size;
        workOrigin = display.visiblePosition ?? Offset.zero;
      } catch (_) {
        // Fall back to a sensible desktop size if display query fails.
      }
      final small =
          workSize.width < minimumSize.width ||
          workSize.height < minimumSize.height;
      final initial = small
          ? workSize
          : Size(
              math.min(maxInitialWidth, workSize.width),
              math.min(maxInitialHeight, workSize.height),
            );

      await windowManager.waitUntilReadyToShow(
        WindowOptions(
          size: initial,
          center: !small,
          minimumSize: small ? null : minimumSize,
          title: title,
          titleBarStyle: nativeTitleBar
              ? TitleBarStyle.normal
              : TitleBarStyle.hidden,
          windowButtonVisibility: nativeTitleBar,
        ),
        () async {
          if (small) {
            await windowManager.setPosition(workOrigin);
          }
          await windowManager.show();
          await windowManager.focus();
        },
      );
      _listener = _WindowEvents(this);
      windowManager.addListener(_listener!);
      _maximized = await windowManager.isMaximized();
      _fullScreen = await windowManager.isFullScreen();
      _active = true;
      notifyListeners();
    } catch (_) {
      // Fall back to the native title bar + standard AppBar.
      _active = false;
    }
  }

  Future<void> minimize() async {
    try {
      await windowManager.minimize();
    } catch (_) {}
  }

  Future<void> toggleMaximize() async {
    try {
      if (await windowManager.isMaximized()) {
        await windowManager.unmaximize();
        _maximized = false;
      } else {
        await windowManager.maximize();
        _maximized = true;
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> close() async {
    try {
      await windowManager.close();
    } catch (_) {}
  }

  Future<void> setFullScreen(bool value) async {
    if (_fullScreen == value) return;
    _fullScreen = value;
    notifyListeners();
    try {
      await windowManager.setFullScreen(value);
    } catch (_) {}
  }

  Future<void> toggleFullScreen() => setFullScreen(!_fullScreen);

  Future<void> startDragging() async {
    try {
      await windowManager.startDragging();
    } catch (_) {}
  }

  void _setMaximized(bool value) {
    if (_maximized == value) return;
    _maximized = value;
    notifyListeners();
  }

  void _setFullScreen(bool value) {
    if (_fullScreen == value) return;
    _fullScreen = value;
    notifyListeners();
  }

  void _setFocused(bool value) {
    if (_focused == value) return;
    _focused = value;
    notifyListeners();
  }

  void _setMinimized(bool value) {
    if (_minimized == value) return;
    _minimized = value;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_listener != null) {
      windowManager.removeListener(_listener!);
      _listener = null;
    }
    super.dispose();
  }
}

class _WindowEvents with WindowListener {
  _WindowEvents(this.controller);
  final DesktopWindowController controller;

  @override
  void onWindowMaximize() => controller._setMaximized(true);

  @override
  void onWindowUnmaximize() => controller._setMaximized(false);

  @override
  void onWindowEnterFullScreen() => controller._setFullScreen(true);

  @override
  void onWindowLeaveFullScreen() => controller._setFullScreen(false);

  @override
  void onWindowRestore() {
    controller._setMaximized(false);
    controller._setMinimized(false);
  }

  @override
  void onWindowFocus() => controller._setFocused(true);

  @override
  void onWindowBlur() => controller._setFocused(false);

  @override
  void onWindowMinimize() => controller._setMinimized(true);
}

/// Native desktop resize border. On web this is a transparent passthrough.
class DesktopResizeArea extends StatelessWidget {
  const DesktopResizeArea({
    super.key,
    required this.resizeEdgeSize,
    required this.child,
  });

  final double resizeEdgeSize;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DragToResizeArea(resizeEdgeSize: resizeEdgeSize, child: child);
  }
}
