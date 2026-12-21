// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/legacy.dart'
    show DragToResizeArea, WindowListener, windowManager;

import '../features/files/editor_state.dart';
import '../features/files/text_editor_workspace.dart';
import '../features/settings/settings_page.dart';
import '../shared/anchored_menu.dart';
import '../shared/window_title_bar.dart';
import '../rust/api/types.dart';
import 'app.dart';
import 'app_controller.dart';
import 'bridge.dart';
import 'editor_ipc.dart';
import 'app_shortcuts.dart';
import 'l10n.dart';
import 'window_chrome.dart';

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
      _registerShortcuts();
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

  void _registerShortcuts() {
    AppShortcutRegistry.instance.setGlobalHandlers(this, {
      'app.openSettings': () {
        if (mounted) unawaited(_openSettings());
      },
      'app.toggleFullscreen': () => unawaited(desktopWindow.toggleFullScreen()),
    });
  }

  bool _handleEditorAction(String action) {
    final controller = _controller;
    if (controller == null) return false;
    switch (action) {
      case 'editor.save':
        unawaited(controller.saveActiveEditorDocument());
        return true;
      case 'editor.saveAll':
        unawaited(controller.saveAllEditorDocuments());
        return true;
      case 'editor.close':
        controller.closeActiveEditorDocument();
        return true;
      case 'editor.closeAll':
        unawaited(controller.closeAllEditorDocuments());
        return true;
      case 'editor.find':
        unawaited(controller.focusActiveEditorSearch());
        return true;
      case 'editor.findNext':
        final next = controller.activeEditorDocument?.findNext;
        if (next != null) unawaited(next());
        return true;
      case 'editor.findPrev':
        final prev = controller.activeEditorDocument?.findPrev;
        if (prev != null) unawaited(prev());
        return true;
    }
    return false;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final handled = AppShortcutRegistry.instance.handle(
      event,
      ShortcutScope.editor,
      _handleEditorAction,
    );
    return handled ? KeyEventResult.handled : KeyEventResult.ignored;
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
      await windowManager.destroy();
    } catch (_) {}
    Future<void>.delayed(const Duration(milliseconds: 120), () => exit(0));
  }

  @override
  void dispose() {
    AppShortcutRegistry.instance.clearGlobalHandlers(this);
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
            builder: (context, _) => _EditorTitleBar(
              controller: controller,
              l10n: l10n,
              onClose: _handleCloseRequest,
              onOpenSettings: (tab) => unawaited(_openSettings(tab)),
            ),
          ),
        Expanded(child: workspace),
      ],
    );

    final contentWithKeys = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _handleKeyEvent,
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

class _EditorTitleBar extends StatelessWidget {
  const _EditorTitleBar({
    required this.controller,
    required this.l10n,
    required this.onClose,
    required this.onOpenSettings,
  });

  final AppController controller;
  final L10n l10n;
  final Future<void> Function() onClose;
  final ValueChanged<SettingsTab> onOpenSettings;

  String _shortcutLabel(String action) =>
      AppShortcutRegistry.instance.currentLabel(action);

  Widget? _shortcutTrailing(BuildContext context, String action) {
    final label = _shortcutLabel(action);
    if (label.isEmpty) return null;
    return Text(
      label,
      style: TextStyle(
        fontSize: 10,
        fontFamily: 'RsTerminalMono',
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = controller.activeEditorDocument;
    final hasDocs = controller.editorDocuments.isNotEmpty;
    final fontSize = controller.prefs.editorFontSize;
    final showSearch = controller.prefs.editorShowSearch;
    final activeName = active?.data.name.split(RegExp(r'[/\\]')).last;
    return Material(
      color: scheme.surfaceContainerLow,
      child: Container(
        height: 34,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
        ),
        child: Row(
          children: [
            const SizedBox(width: 2),
            TitleBarMenuButton(
              label: l10n.t('menu_file'),
              menuWidth: 240,
              entries: [
                AnchoredMenuItem(
                  label: l10n.t('shortcut_editor_save'),
                  icon: Icons.save_outlined,
                  trailing: _shortcutTrailing(context, 'editor.save'),
                  enabled: active != null,
                  onSelected: () =>
                      unawaited(controller.saveActiveEditorDocument()),
                ),
                AnchoredMenuItem(
                  label: l10n.t('shortcut_editor_save_all'),
                  icon: Icons.done_all,
                  trailing: _shortcutTrailing(context, 'editor.saveAll'),
                  enabled: hasDocs,
                  onSelected: () =>
                      unawaited(controller.saveAllEditorDocuments()),
                ),
                const AnchoredMenuDivider(),
                AnchoredMenuItem(
                  label: l10n.t('shortcut_editor_close'),
                  icon: Icons.close,
                  trailing: _shortcutTrailing(context, 'editor.close'),
                  enabled: active != null,
                  onSelected: controller.closeActiveEditorDocument,
                ),
                AnchoredMenuItem(
                  label: l10n.t('shortcut_editor_close_all'),
                  icon: Icons.close,
                  trailing: _shortcutTrailing(context, 'editor.closeAll'),
                  enabled: hasDocs,
                  onSelected: () =>
                      unawaited(controller.closeAllEditorDocuments()),
                ),
              ],
            ),
            TitleBarMenuButton(
              label: l10n.t('menu_edit'),
              menuWidth: 210,
              entries: [
                AnchoredMenuItem(
                  label: l10n.t('menu_edit_undo'),
                  icon: Icons.undo,
                  enabled: active != null,
                  onSelected: () =>
                      controller.runActiveEditorEditCommand('undo'),
                ),
                AnchoredMenuItem(
                  label: l10n.t('menu_edit_redo'),
                  icon: Icons.redo,
                  enabled: active != null,
                  onSelected: () =>
                      controller.runActiveEditorEditCommand('redo'),
                ),
                const AnchoredMenuDivider(),
                AnchoredMenuItem(
                  label: l10n.t('menu_edit_cut'),
                  icon: Icons.content_cut,
                  enabled: active != null,
                  onSelected: () =>
                      controller.runActiveEditorEditCommand('cut'),
                ),
                AnchoredMenuItem(
                  label: l10n.t('menu_edit_copy'),
                  icon: Icons.content_copy,
                  enabled: active != null,
                  onSelected: () =>
                      controller.runActiveEditorEditCommand('copy'),
                ),
                AnchoredMenuItem(
                  label: l10n.t('menu_edit_paste'),
                  icon: Icons.content_paste,
                  enabled: active != null,
                  onSelected: () =>
                      controller.runActiveEditorEditCommand('paste'),
                ),
                const AnchoredMenuDivider(),
                AnchoredMenuItem(
                  label: l10n.t('menu_edit_select_all'),
                  icon: Icons.select_all,
                  enabled: active != null,
                  onSelected: () =>
                      controller.runActiveEditorEditCommand('selectAll'),
                ),
              ],
            ),
            TitleBarMenuButton(
              label: l10n.t('menu_view'),
              menuWidth: 230,
              entries: [
                AnchoredMenuItem(
                  label: l10n.t('menu_view_search_sidebar'),
                  icon: Icons.manage_search,
                  checked: showSearch,
                  trailing: _shortcutTrailing(context, 'editor.find'),
                  onSelected: () {
                    if (showSearch) {
                      unawaited(controller.setEditorShowSearch(false));
                    } else {
                      unawaited(controller.focusActiveEditorSearch());
                    }
                  },
                ),
                const AnchoredMenuDivider(),
                AnchoredMenuItem(
                  label: l10n.t('editor_pref_font_larger'),
                  icon: Icons.text_increase,
                  enabled: fontSize < 32,
                  onSelected: () =>
                      unawaited(controller.adjustEditorFontSize(1)),
                ),
                AnchoredMenuItem(
                  label: l10n.t('editor_pref_font_smaller'),
                  icon: Icons.text_decrease,
                  enabled: fontSize > 8,
                  onSelected: () =>
                      unawaited(controller.adjustEditorFontSize(-1)),
                ),
                AnchoredMenuItem(
                  label: l10n.t('editor_pref_font_reset'),
                  icon: Icons.restart_alt,
                  enabled: fontSize != 12,
                  onSelected: () => unawaited(controller.resetEditorFontSize()),
                ),
                const AnchoredMenuDivider(),
                AnchoredMenuItem(
                  label: l10n.t(
                    desktopWindow.fullScreen
                        ? 'menu_view_exit_fullscreen'
                        : 'menu_view_fullscreen',
                  ),
                  icon: desktopWindow.fullScreen
                      ? Icons.fullscreen_exit
                      : Icons.fullscreen,
                  onSelected: () => unawaited(desktopWindow.toggleFullScreen()),
                ),
              ],
            ),
            TitleBarMenuButton(
              label: l10n.t('menu_preferences'),
              entries: [
                AnchoredMenuItem(
                  label: l10n.t('menu_settings'),
                  icon: Icons.settings_outlined,
                  onSelected: () => onOpenSettings(SettingsTab.general),
                ),
                AnchoredMenuItem(
                  label: l10n.t('settings_tab_shortcuts'),
                  icon: Icons.keyboard_outlined,
                  onSelected: () => onOpenSettings(SettingsTab.shortcuts),
                ),
                const AnchoredMenuDivider(),
                AnchoredMenuItem(
                  label: l10n.t('menu_about'),
                  icon: Icons.info_outline,
                  onSelected: () => onOpenSettings(SettingsTab.about),
                ),
              ],
            ),
            Expanded(
              child: _EditorSwitcherTitle(
                controller: controller,
                l10n: l10n,
                activeName: activeName,
              ),
            ),
            WindowControlButtons(l10n: l10n, onClose: onClose),
          ],
        ),
      ),
    );
  }
}

class _EditorSwitcherTitle extends StatefulWidget {
  const _EditorSwitcherTitle({
    required this.controller,
    required this.l10n,
    required this.activeName,
  });

  final AppController controller;
  final L10n l10n;
  final String? activeName;

  @override
  State<_EditorSwitcherTitle> createState() => _EditorSwitcherTitleState();
}

class _EditorSwitcherTitleState extends State<_EditorSwitcherTitle> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final controller = widget.controller;
    final hasDocs = controller.editorTabOrder.isNotEmpty;
    final title = widget.activeName == null
        ? widget.l10n.t('editor_window_title')
        : '${widget.activeName} — ${widget.l10n.t('editor_window_title')}';
    return Stack(
      alignment: Alignment.center,
      children: [
        // Separate drag / double-click region so single clicks on the title
        // chip never wait for the double-tap timeout.
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => unawaited(desktopWindow.startDragging()),
            onDoubleTap: () => unawaited(desktopWindow.toggleMaximize()),
            child: const SizedBox.expand(),
          ),
        ),
        MouseRegion(
          cursor: hasDocs ? SystemMouseCursors.click : SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: hasDocs
                ? () => unawaited(showEditorFileSwitcher(context, controller))
                : null,
            onPanStart: (_) => unawaited(desktopWindow.startDragging()),
            child: Tooltip(
              message: hasDocs
                  ? widget.l10n.t('editor_switcher_hint')
                  : widget.l10n.t('editor_window_title'),
              waitDuration: const Duration(milliseconds: 550),
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: _hover && hasDocs
                      ? scheme.onSurface.withValues(alpha: .06)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasDocs) ...[
                      Icon(
                        Icons.edit_document,
                        size: 14,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (hasDocs) ...[
                      const SizedBox(width: 3),
                      Icon(
                        Icons.expand_more,
                        size: 15,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Full-screen modal task switcher for files open in the standalone editor.
Future<void> showEditorFileSwitcher(
  BuildContext context,
  AppController controller,
) async {
  final docs = <({String key, EditorDocumentHandle handle})>[];
  for (final key in controller.editorTabOrder) {
    if (!key.startsWith('doc:')) continue;
    final handle = controller.editorDocuments[key.substring(4)];
    if (handle != null) docs.add((key: key, handle: handle));
  }
  if (docs.isEmpty) return;
  final l10n = controller.l10n;
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: .16),
    transitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (dialogContext, _, _) => SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: 44),
          child: _EditorSwitcherPanel(
            controller: controller,
            l10n: l10n,
            docs: docs,
          ),
        ),
      ),
    ),
    transitionBuilder: (context, animation, _, child) {
      final t = Curves.easeOutCubic.transform(animation.value);
      return Opacity(
        opacity: t,
        child: Transform.scale(
          scale: 0.96 + 0.04 * t,
          alignment: Alignment.topCenter,
          child: child,
        ),
      );
    },
  );
}

class _EditorSwitcherPanel extends StatefulWidget {
  const _EditorSwitcherPanel({
    required this.controller,
    required this.l10n,
    required this.docs,
  });

  final AppController controller;
  final L10n l10n;
  final List<({String key, EditorDocumentHandle handle})> docs;

  @override
  State<_EditorSwitcherPanel> createState() => _EditorSwitcherPanelState();
}

class _EditorSwitcherPanelState extends State<_EditorSwitcherPanel> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<({String key, EditorDocumentHandle handle})> get _filtered {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return widget.docs;
    return widget.docs
        .where((entry) {
          final handle = entry.handle;
          return handle.data.name.toLowerCase().contains(query) ||
              handle.data.localPath.toLowerCase().contains(query);
        })
        .toList(growable: false);
  }

  void _select(String key) {
    widget.controller.setActiveEditorTab(key);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = widget.l10n;
    final screen = MediaQuery.sizeOf(context);
    final width = (screen.width - 24).clamp(280.0, 440.0);
    final maxHeight = (screen.height * 0.6).clamp(240.0, 560.0);
    final docs = _filtered;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Material(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: 14,
        shadowColor: Colors.black.withValues(alpha: .3),
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width, maxHeight: maxHeight),
          child: SizedBox(
            width: width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.layers_outlined,
                        size: 17,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          l10n.t('editor_switcher_title'),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '${docs.length}',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: l10n.t('close'),
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.close, size: 15),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 26,
                          height: 26,
                        ),
                        style: IconButton.styleFrom(
                          minimumSize: const Size(26, 26),
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: scheme.outlineVariant),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                  child: TextField(
                    key: const ValueKey('editor-switcher-search'),
                    controller: _searchController,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) {
                      if (docs.isNotEmpty) _select(docs.first.key);
                    },
                    style: const TextStyle(fontSize: 12),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: l10n.t('editor_switcher_search_hint'),
                      hintStyle: const TextStyle(fontSize: 12),
                      prefixIcon: const Icon(Icons.search, size: 16),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 30,
                        minHeight: 30,
                      ),
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: l10n.t('close'),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.close, size: 14),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 28,
                                height: 28,
                              ),
                            ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                    ),
                  ),
                ),
                Divider(height: 1, color: scheme.outlineVariant),
                Flexible(
                  child: docs.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 22,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.search_off,
                                size: 24,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                l10n.t('editor_switcher_no_results'),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          itemCount: docs.length,
                          itemBuilder: (context, index) {
                            final entry = docs[index];
                            final handle = entry.handle;
                            final active =
                                widget.controller.activeEditorTabKey ==
                                entry.key;
                            final originalIndex = widget.docs.indexOf(entry);
                            final number = originalIndex >= 0
                                ? originalIndex + 1
                                : index + 1;
                            final name = handle.data.name
                                .split(RegExp(r'[/\\]'))
                                .last;
                            final path = handle.data.localPath.isNotEmpty
                                ? handle.data.localPath
                                : handle.data.name;
                            return ValueListenableBuilder<bool>(
                              valueListenable: handle.dirty,
                              builder: (context, dirty, _) => Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                ),
                                child: Material(
                                  color: active
                                      ? scheme.secondaryContainer.withValues(
                                          alpha: .72,
                                        )
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () => _select(entry.key),
                                    child: SizedBox(
                                      height: 46,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        child: Row(
                                          children: [
                                            SizedBox(
                                              width: 24,
                                              child: Text(
                                                '$number.',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: active
                                                      ? scheme
                                                            .onSecondaryContainer
                                                      : scheme.onSurfaceVariant,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            Icon(
                                              Icons.edit_document,
                                              size: 17,
                                              color: active
                                                  ? scheme.primary
                                                  : scheme.onSurfaceVariant,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Column(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Flexible(
                                                        child: Text(
                                                          name,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 12,
                                                            fontWeight: active
                                                                ? FontWeight
                                                                      .w600
                                                                : FontWeight
                                                                      .w500,
                                                          ),
                                                        ),
                                                      ),
                                                      if (dirty) ...[
                                                        const SizedBox(
                                                          width: 5,
                                                        ),
                                                        Semantics(
                                                          label: l10n.t(
                                                            'editor_tab_unsaved',
                                                          ),
                                                          child: Container(
                                                            width: 6.5,
                                                            height: 6.5,
                                                            decoration:
                                                                const BoxDecoration(
                                                                  color: Color(
                                                                    0xFFD99A2B,
                                                                  ),
                                                                  shape: BoxShape
                                                                      .circle,
                                                                ),
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                  Text(
                                                    path,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      color: scheme
                                                          .onSurfaceVariant,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            if (active)
                                              Icon(
                                                Icons.check_circle,
                                                size: 17,
                                                color: scheme.primary,
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
