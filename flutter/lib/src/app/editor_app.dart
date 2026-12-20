// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/legacy.dart'
    show WindowListener, WindowOptions, windowManager;
import 'package:window_manager/window_manager.dart' as native;
import 'package:desktop_multi_window/desktop_multi_window.dart';

import '../features/files/text_editor_workspace.dart';
import 'app.dart';
import 'app_controller.dart';
import 'editor_window.dart';
import 'theme.dart';

class EditorWindowApp extends StatelessWidget {
  const EditorWindowApp({super.key, required this.windowId});

  final String windowId;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    return MaterialApp(
      title: controller.l10n.t('editor_window_title'),
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(brightness: Brightness.light),
      darkTheme: buildAppTheme(brightness: Brightness.dark),
      themeMode: controller.themeMode,
      locale: controller.l10n.isZh ? const Locale('zh') : const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('zh')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: EditorWindowShell(windowId: windowId),
    );
  }
}

class EditorWindowShell extends StatefulWidget {
  const EditorWindowShell({super.key, required this.windowId});

  final String windowId;

  @override
  State<EditorWindowShell> createState() => _EditorWindowShellState();
}

class _EditorWindowShellState extends State<EditorWindowShell>
    with WindowListener {
  AppController? _controller;
  WindowController? _windowController;
  native.Window? _nativeWindow;
  bool _handlerReady = false;
  bool _handshakeStarted = false;
  bool _closingWindow = false;
  bool _windowHidden = false;
  bool _windowSetupDone = false;
  String? _appliedTitle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_initWindow());
    });
  }

  Future<void> _initWindow() async {
    if (_windowSetupDone) return;
    _windowSetupDone = true;
    final controller = _controller;
    final title =
        controller?.l10n.t('editor_window_title') ?? 'RsTerminal Editor';
    try {
      await windowManager.ensureInitialized();
      final target = await _resolveOwnWindow();
      if (target != null) {
        _nativeWindow = target;
        windowManager.bindWindow(target);
        windowManager.addListener(this);
        await windowManager.setPreventClose(true);
        await windowManager.waitUntilReadyToShow(
          WindowOptions(
            size: const Size(900, 680),
            minimumSize: const Size(480, 360),
            center: true,
            title: title,
          ),
          () async {
            await windowManager.show();
            await windowManager.focus();
          },
        );
        _appliedTitle = title;
      }
    } catch (_) {
      // Fall back to the multi-window plugin's show/focus controls below.
    }
    final controllerWindow = WindowController.fromWindowId(widget.windowId);
    _windowController = controllerWindow;
    try {
      await controllerWindow.setWindowMethodHandler(_handleWindowMethod);
      _handlerReady = true;
    } catch (_) {}
    try {
      await controllerWindow.show();
    } catch (_) {}
    if (_nativeWindow == null) {
      try {
        await windowManager.ensureInitialized();
        await windowManager.show();
        await windowManager.focus();
      } catch (_) {}
    }
    _maybeStartHandshake();
  }

  Future<native.Window?> _resolveOwnWindow() async {
    for (var attempt = 0; attempt < 30; attempt++) {
      final windows = native.WindowManager.instance.getAll();
      // The main window is always titled `RsTerminal`; the freshly created
      // multi-window starts untitled.
      for (final window in windows.reversed) {
        final title = window.title ?? '';
        if (title.isEmpty) return window;
      }
      final current = native.WindowManager.instance.getCurrent();
      if (current != null) {
        final title = current.title ?? '';
        if (title != 'RsTerminal') return current;
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    return null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppScope.of(context);
    if (_controller != controller) {
      _controller?.removeListener(_onControllerChanged);
      _controller = controller;
      controller.addListener(_onControllerChanged);
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _syncTitle();
        });
      }
      _maybeStartHandshake();
    }
  }

  void _syncTitle() {
    final controller = _controller;
    if (controller == null) return;
    final title = controller.l10n.t('editor_window_title');
    if (_appliedTitle == title) return;
    _appliedTitle = title;
    if (_nativeWindow != null) {
      unawaited(windowManager.setTitle(title).catchError((_) {}));
    }
  }

  void _maybeStartHandshake() {
    if (_handshakeStarted || !_handlerReady || _controller == null) return;
    _handshakeStarted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_handshake());
    });
  }

  Future<void> _handshake() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      final bridge = const WindowMethodChannel(
        kEditorBridgeChannel,
        mode: ChannelMode.unidirectional,
      );
      final rawPrefs = await bridge.invokeMethod<dynamic>('getPrefs');
      if (rawPrefs is Map && mounted) {
        final language = rawPrefs['language'];
        final uiTheme = rawPrefs['uiTheme'];
        controller.updateEditorChrome(
          language: language is String ? language : controller.prefs.language,
          uiTheme: uiTheme is String ? uiTheme : null,
        );
        _syncTitle();
      }
      final pending = await bridge.invokeMethod<dynamic>('drainEvents');
      if (pending is List) {
        for (final raw in pending) {
          final event = textEditEventFromMap(raw);
          if (event != null) {
            unawaited(controller.handleTextEditEvent(event));
          }
        }
      }
      await bridge.invokeMethod('editorReady');
    } catch (_) {}
  }

  Future<dynamic> _handleWindowMethod(MethodCall call) async {
    final controller = _controller;
    switch (call.method) {
      case 'focus':
        _windowHidden = false;
        try {
          if (_nativeWindow != null) {
            await windowManager.show();
            await windowManager.focus();
          }
        } catch (_) {}
        try {
          await _windowController?.show();
        } catch (_) {}
        return true;
      case 'refresh':
        if (controller != null) {
          unawaited(controller.refreshEditorSnapshot());
        }
        return true;
      case 'prefs':
        final args = call.arguments;
        if (controller != null && args is Map) {
          final language = args['language'];
          final uiTheme = args['uiTheme'];
          controller.updateEditorChrome(
            language: language is String ? language : controller.prefs.language,
            uiTheme: uiTheme is String ? uiTheme : null,
          );
          _syncTitle();
        }
        return true;
      case 'textEditEvent':
        final event = textEditEventFromMap(call.arguments);
        if (controller != null && event != null) {
          unawaited(controller.handleTextEditEvent(event));
        }
        return true;
    }
    return null;
  }

  void _onControllerChanged() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    _syncTitle();
    if (_closingWindow) return;
    if (controller.editorInitialized && !controller.editorVisible) {
      unawaited(_hideWindow());
    }
  }

  @override
  void onWindowClose() {
    unawaited(_handleCloseRequest());
  }

  Future<void> _handleCloseRequest() async {
    final controller = _controller;
    if (controller == null || _closingWindow) return;
    _closingWindow = true;
    try {
      final closed = await controller.closeAllEditorDocuments();
      if (closed && mounted) {
        await _hideWindow();
      }
    } finally {
      _closingWindow = false;
    }
  }

  /// Hide instead of destroying the GTK window. Flutter's Linux embedder
  /// currently crashes with a GLX BadAccess when a second FlView is destroyed
  /// on X11; hiding and reusing the window keeps the app stable.
  Future<void> _hideWindow() async {
    if (_windowHidden) return;
    _windowHidden = true;
    try {
      if (_nativeWindow != null) {
        await windowManager.hide();
      } else {
        await _windowController?.hide();
      }
    } catch (_) {
      try {
        await _windowController?.hide();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onControllerChanged);
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(body: SafeArea(child: const TextEditorWorkspace()));
  }
}
