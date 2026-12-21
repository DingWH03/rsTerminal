// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';

import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/legacy.dart'
    show WindowListener, WindowOptions, windowManager;

import '../features/files/text_editor_workspace.dart';
import '../rust/api/types.dart';
import 'app.dart';
import 'app_controller.dart';
import 'bridge.dart';
import 'editor_ipc.dart';
import 'l10n.dart';
import 'theme.dart';

/// Entry point for the standalone editor process. It connects to the main
/// RsTerminal instance over the local loopback protocol before creating the
/// editor controller.
class EditorConnectGate extends StatefulWidget {
  const EditorConnectGate({super.key, required this.endpointPath});

  final String endpointPath;

  @override
  State<EditorConnectGate> createState() => _EditorConnectGateState();
}

class _EditorConnectGateState extends State<EditorConnectGate> {
  RemoteEditorClient? _client;
  AppController? _controller;
  L10n? _fallbackL10n;
  bool _connecting = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadFallback());
    unawaited(_connect());
  }

  Future<void> _loadFallback() async {
    final l10n = await L10n.load('system');
    if (mounted) setState(() => _fallbackL10n = l10n);
  }

  Future<void> _connect() async {
    if (_connecting) return;
    setState(() {
      _connecting = true;
      _error = null;
    });
    final client = RemoteEditorClient(widget.endpointPath);
    try {
      final prefs = await client.connect();
      final l10n = await L10n.load(prefs.language);
      final bootstrap = BootstrapData(
        appVersion: '',
        configDir: prefs.configDir,
        homeDir: '',
        defaultShell: '',
        capabilities: const AppCapabilities(
          localTerminal: false,
          ssh: false,
          serial: false,
          ble: false,
          platform: '',
        ),
        prefs: prefs,
        profiles: const [],
        connections: const [],
        commands: const [],
        users: const [],
        sshKeys: const [],
        dbEncrypted: false,
      );
      final controller = AppController(
        bridge: Bridge.remote(client),
        bootstrap: bootstrap,
        l10n: l10n,
        editorUiHost: true,
        managesOpenJobs: false,
        runtimeTicker: false,
      );
      final pendingFocus = client.takePendingFocus();
      if (pendingFocus != null) controller.focusEditorDocument(pendingFocus);
      controller.startEditorWindowSync();
      if (!mounted) {
        client.dispose();
        return;
      }
      setState(() {
        _client = client;
        _controller = controller;
        _connecting = false;
      });
    } catch (e) {
      client.dispose();
      if (mounted) {
        setState(() {
          _error = e;
          _connecting = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _client?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller != null) {
      return AppScope(controller: controller, child: const EditorWindowApp());
    }
    final l10n = _fallbackL10n;
    final isZh = l10n?.isZh ?? false;
    final title = isZh ? 'RsTerminal 编辑器' : 'RsTerminal Editor';
    final connectingText = isZh
        ? '正在连接 RsTerminal 主程序…'
        : 'Connecting to RsTerminal…';
    final failedText = isZh
        ? '无法连接到 RsTerminal 主程序。请先启动主程序，然后重试。'
        : 'Could not connect to the RsTerminal main application. Start it and retry.';
    final retryText = isZh ? '重试' : 'Retry';
    final closeText = isZh ? '关闭' : 'Close';
    return MaterialApp(
      title: title,
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(brightness: Brightness.light),
      darkTheme: buildAppTheme(brightness: Brightness.dark),
      themeMode: ThemeMode.system,
      locale: isZh ? const Locale('zh') : const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('zh')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.edit_document, size: 36),
                const SizedBox(height: 12),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                if (_connecting)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (_error != null) ...[
                  Text(
                    failedText,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '$_error',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 10.5),
                  ),
                ] else
                  Text(connectingText, style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 16),
                if (!_connecting && _error != null) ...[
                  FilledButton(onPressed: _connect, child: Text(retryText)),
                  const SizedBox(height: 6),
                ],
                TextButton(onPressed: () => exit(0), child: Text(closeText)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class EditorWindowApp extends StatelessWidget {
  const EditorWindowApp({super.key});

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
      home: const EditorWindowShell(),
    );
  }
}

class EditorWindowShell extends StatefulWidget {
  const EditorWindowShell({super.key});

  @override
  State<EditorWindowShell> createState() => _EditorWindowShellState();
}

class _EditorWindowShellState extends State<EditorWindowShell>
    with WindowListener {
  AppController? _controller;
  bool _closingWindow = false;
  bool _exiting = false;
  bool _hadDocuments = false;
  bool _windowReady = false;
  String? _appliedTitle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_initWindow());
    });
  }

  Future<void> _initWindow() async {
    final controller = _controller;
    final title =
        controller?.l10n.t('editor_window_title') ?? 'RsTerminal Editor';
    try {
      await windowManager.ensureInitialized();
      windowManager.addListener(this);
      await windowManager.setPreventClose(true);
      await windowManager.waitUntilReadyToShow(
        WindowOptions(
          size: const Size(860, 640),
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
      _windowReady = true;
      _maybeExitWhenEmpty();
    } catch (_) {
      _windowReady = true;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppScope.of(context);
    if (_controller != controller) {
      _controller?.removeListener(_onControllerChanged);
      _controller = controller;
      controller.addListener(_onControllerChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncTitle();
      });
    }
  }

  void _syncTitle() {
    final controller = _controller;
    if (controller == null) return;
    final title = controller.l10n.t('editor_window_title');
    if (_appliedTitle == title) return;
    _appliedTitle = title;
    if (_windowReady) {
      unawaited(windowManager.setTitle(title).catchError((_) {}));
    }
  }

  void _onControllerChanged() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    _syncTitle();
    if (controller.editorVisible) _hadDocuments = true;
    _maybeExitWhenEmpty();
  }

  void _maybeExitWhenEmpty() {
    final controller = _controller;
    if (controller == null || !_windowReady) return;
    if (_hadDocuments &&
        controller.editorInitialized &&
        !controller.editorVisible &&
        !_closingWindow &&
        !_exiting) {
      unawaited(_closeApp());
    }
  }

  @override
  void onWindowClose() {
    unawaited(_handleCloseRequest());
  }

  Future<void> _handleCloseRequest() async {
    final controller = _controller;
    if (controller == null || _closingWindow || _exiting) return;
    _closingWindow = true;
    try {
      final closed = await controller.closeAllEditorDocuments();
      if (closed && mounted) await _closeApp();
    } finally {
      _closingWindow = false;
    }
  }

  Future<void> _closeApp() async {
    if (_exiting) return;
    _exiting = true;
    try {
      await windowManager.destroy();
    } catch (_) {}
    Future<void>.delayed(const Duration(milliseconds: 120), () => exit(0));
  }

  @override
  void dispose() {
    _controller?.removeListener(_onControllerChanged);
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final l10n = controller.l10n;
    return Scaffold(
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            const TextEditorWorkspace(),
            if (!controller.editorVisible)
              ColoredBox(
                color: scheme.surface,
                child: Center(
                  child: controller.editorInitialized
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.description_outlined,
                              size: 36,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              l10n.t('editor_empty_title'),
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              l10n.t('editor_empty_hint'),
                              style: TextStyle(
                                fontSize: 11.5,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        )
                      : const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
