// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:window_manager/legacy.dart'
    show DragToResizeArea, WindowListener, windowManager;

import '../features/files/text_editor_workspace.dart';
import '../features/settings/settings_page.dart';
import '../rust/api/types.dart';
import 'app.dart';
import 'editor_chrome.dart';
import 'app_log.dart';
import 'bridge.dart';
import 'editor_ipc.dart';
import 'l10n.dart';
import 'window_chrome.dart';

/// Entry point for the standalone editor process. It connects to the main
/// RsTerminal instance over the local loopback protocol before creating the
/// editor controller.
class EditorConnectGate extends StatefulWidget {
  const EditorConnectGate({
    super.key,
    required this.endpointPath,
    this.stdio = false,
    this.token = '',
  });

  final String endpointPath;
  final bool stdio;
  final String token;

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
    final client = widget.stdio
        ? RemoteEditorClient.stdio(
            input: stdin,
            output: stdout,
            token: widget.token,
          )
        : RemoteEditorClient(widget.endpointPath);
    try {
      final prefs = await client.connect();
      AppLog.configure(
        sink: (level, target, message) => client.logMessage(
          level: level.name,
          target: target,
          message: message,
        ),
      );
      AppLog.installFlutterErrorHandlers();
      AppLog.info('editor process connected', target: 'rsterm::editor');
      final l10n = await L10n.load(prefs.language);
      final paletteDark = client.initialSyntaxPaletteDark;
      final paletteLight = client.initialSyntaxPaletteLight;
      if (paletteDark == null || paletteLight == null) {
        throw StateError('Editor handshake missing syntax palette');
      }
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
        syntaxPaletteDark: paletteDark,
        syntaxPaletteLight: paletteLight,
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
      client.onCloseDocumentsRequested = (sessionId) async {
        return controller.requestCloseDocumentsForSession(sessionId);
      };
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
    final title = l10n?.t('editor_window_title') ?? 'RsTerminal Editor';
    final connectingText =
        l10n?.t('editor_connecting') ?? 'Connecting to RsTerminal…';
    final failedText =
        l10n?.t('editor_connect_failed') ??
        'Could not connect to the RsTerminal main application. Start it and retry.';
    final retryText = l10n?.t('editor_retry') ?? 'Retry';
    final closeText = l10n?.t('close') ?? 'Close';
    return RsTermMaterialApp(
      title: title,
      themeMode: ThemeMode.system,
      isZh: isZh,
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
    return RsTermMaterialApp(
      title: controller.l10n.t('editor_window_title'),
      themeMode: controller.themeMode,
      isZh: controller.l10n.isZh,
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
  bool _settingsOpen = false;
  int _handledSettingsPulse = 0;
  String? _appliedTitle;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_syncTitle(force: true));
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppScope.of(context);
    if (_controller != controller) {
      _controller?.removeListener(_onControllerChanged);
      _controller?.settingsRequestPulse.removeListener(_onSettingsRequested);
      _controller = controller;
      _hadDocuments = _hadDocuments || controller.editorVisible;
      controller.addListener(_onControllerChanged);
      controller.settingsRequestPulse.addListener(_onSettingsRequested);
      final pulse = controller.settingsRequestPulse.value;
      if (pulse != _handledSettingsPulse) {
        _handledSettingsPulse = pulse;
        if (pulse > 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_openSettings());
          });
        }
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_syncTitle());
      });
    }
  }

  void _onSettingsRequested() {
    final controller = _controller;
    if (controller != null) {
      _handledSettingsPulse = controller.settingsRequestPulse.value;
    }
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openSettings());
    });
  }

  Future<void> _openSettings([SettingsTab tab = SettingsTab.general]) async {
    if (_settingsOpen || !mounted) return;
    _settingsOpen = true;
    try {
      await openEditorSettings(context, tab: tab);
    } finally {
      _settingsOpen = false;
    }
  }

  Future<void> _syncTitle({bool force = false}) async {
    final controller = _controller;
    if (controller == null) return;
    final title = controller.l10n.t('editor_window_title');
    if (!force && _appliedTitle == title) return;
    _appliedTitle = title;
    try {
      await windowManager.setTitle(title);
    } catch (_) {}
  }

  void _onControllerChanged() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    unawaited(_syncTitle());
    if (controller.editorVisible) _hadDocuments = true;
    _maybeExitWhenEmpty();
  }

  void _maybeExitWhenEmpty() {
    final controller = _controller;
    if (controller == null) return;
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
      await windowManager.destroy().timeout(const Duration(seconds: 2));
    } catch (e) {
      AppLog.warn('editor window destroy failed: $e', target: 'rsterm::window');
    }
    Future<void>.delayed(const Duration(milliseconds: 120), () => exit(0));
  }

  @override
  void dispose() {
    _controller?.settingsRequestPulse.removeListener(_onSettingsRequested);
    _controller?.removeListener(_onControllerChanged);
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final l10n = controller.l10n;
    final desktop = desktopWindow.active;
    final workspace = Stack(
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
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (desktop)
          AnimatedBuilder(
            animation: desktopWindow,
            builder: (context, _) => EditorTitleBar(
              controller: controller,
              l10n: l10n,
              onClose: _handleCloseRequest,
              onOpenSettings: (tab) => unawaited(_openSettings(tab)),
              showWindowControls: true,
            ),
          ),
        Expanded(child: workspace),
      ],
    );

    final contentWithKeys = EditorShortcutLayer(
      controller: controller,
      onOpenSettings: () => unawaited(_openSettings()),
      onToggleFullscreen: () => unawaited(desktopWindow.toggleFullScreen()),
      child: content,
    );

    final scaffold = Scaffold(
      body: SafeArea(top: !desktop, child: contentWithKeys),
    );
    if (desktop) {
      return DragToResizeArea(resizeEdgeSize: 4, child: scaffold);
    }
    return scaffold;
  }
}
