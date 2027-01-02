import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../features/commands/commands_view.dart';
import '../features/connections/connection_editor.dart';
import '../features/connections/connections_view.dart';
import '../features/files/files_page.dart';
import '../features/files/open_jobs_progress_card.dart';
import '../features/files/sidebar_files_view.dart';
import '../features/files/text_editor_workspace.dart';
import '../features/home/home_page.dart';
import '../features/monitor/monitor_view.dart';
import '../features/settings/settings_page.dart';
import '../features/settings/ssh_key_manager.dart';
import '../features/terminal/terminal_page.dart';
import '../shared/anchored_menu.dart';
import '../shared/disconnected_overlay.dart';
import '../shared/scroll_behavior.dart';
import '../shared/ui.dart';
import '../shared/widgets.dart';
import '../shared/motion.dart';
import '../shared/window_title_bar.dart';
import 'app.dart';
import 'app_log.dart';
import 'app_icons.dart';
import 'app_nav_icons.dart';
import 'app_tokens.dart';
import 'client_memory_stats.dart';
import 'app_shortcuts.dart';
import 'editor_chrome.dart';
import 'platform_info.dart';
import 'terminal_frame_wire.dart';
import 'standalone_editor_page.dart';
import 'editor_ipc.dart';
import 'models.dart';
import '../rust/api/types.dart';
import 'theme.dart';
import 'window_chrome.dart';

part 'shell/menus.dart';
part 'shell/title_bar.dart';
part 'shell/sidebar.dart';
part 'shell/active_sessions.dart';
part 'shell/workspace.dart';
part 'shell/task_switcher.dart';
part 'shell/task_switcher_cards.dart';

enum SidebarTab { home, active, connections, commands, files, monitor }

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  SidebarTab _tab = SidebarTab.home;
  bool _sidebarVisible = true;
  bool _taskSwitcherOpen = false;
  bool _terminalFullscreen = false;
  double? _sidebarWidth;
  double _sidebarDragWidth = 260;
  static const double _minSidebarWidth = 260;
  final GlobalKey<TaskSwitcherStageState> _switcherKey =
      GlobalKey<TaskSwitcherStageState>();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  AppController? _controller;
  String? _lastError;
  String? _notifiedUpdateVersion;
  bool _autoUpdateCheckStarted = false;
  bool _updateConsentPromptShown = false;
  bool _closingWindow = false;

  @override
  void initState() {
    super.initState();
    desktopWindow.addListener(_onDesktopWindowChanged);
  }

  void _onDesktopWindowChanged() {
    if (!mounted) return;
    final fs = desktopWindow.active && desktopWindow.fullScreen;
    if (fs != _terminalFullscreen) {
      setState(() => _terminalFullscreen = fs);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppScope.of(context);
    if (_controller != controller) {
      _controller?.removeListener(_onControllerChanged);
      _controller = controller;
      controller.onRequestSshKeyPassphrase = (key, allowPasswordFallback) {
        if (!mounted) return Future.value(false);
        return promptSshKeyPassphrase(
          context,
          key,
          allowPasswordFallback: allowPasswordFallback,
        );
      };
      controller.onRequestHostKeyConfirm = (prompt) {
        if (!mounted) return Future.value(false);
        return _confirmSshHostKey(prompt);
      };
      _controller!.addListener(_onControllerChanged);
      _sidebarWidth ??= controller.prefs.functionPaneWidth;
      _registerGlobalShortcuts();
      if (shouldPromptForUpdateConsent(
        enabled: controller.prefs.checkUpdates,
        prompted: controller.prefs.updateCheckPrompted,
      )) {
        if (!_updateConsentPromptShown) {
          _updateConsentPromptShown = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _controller != controller) return;
            unawaited(_promptUpdateCheckConsent(controller));
          });
        }
      } else if (shouldAutoCheckForUpdates(
        enabled: controller.prefs.checkUpdates,
        alreadyStarted: _autoUpdateCheckStarted,
      )) {
        _autoUpdateCheckStarted = true;
        unawaited(_checkUpdatesAfterStartup());
      }
    }
  }

  Future<void> _promptUpdateCheckConsent(AppController controller) async {
    final l10n = controller.l10n;
    final enable = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AppDialogFrame(
        title: l10n.t('update_consent_title'),
        leading: const Icon(Icons.system_update_alt, size: 18),
        maxWidth: 460,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.t('update_consent_off')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.t('update_consent_enable')),
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.t('update_consent_body'),
              style: const TextStyle(fontSize: 12.5, height: 1.4),
            ),
            const SizedBox(height: 10),
            AppMessageBanner(
              message: l10n.t('update_consent_privacy'),
              error: false,
              icon: Icons.privacy_tip_outlined,
            ),
            const SizedBox(height: 8),
            Text(
              l10n.t('update_consent_settings_hint'),
              style: TextStyle(
                fontSize: 11.5,
                color: Theme.of(dialogContext).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
    if (!mounted || _controller != controller) return;
    await controller.resolveUpdateCheckPrompt(enable == true);
    if (!mounted || _controller != controller) return;
    if (shouldAutoCheckForUpdates(
      enabled: controller.prefs.checkUpdates,
      alreadyStarted: _autoUpdateCheckStarted,
    )) {
      _autoUpdateCheckStarted = true;
      unawaited(_checkUpdatesAfterStartup());
    }
  }

  Future<void> _checkUpdatesAfterStartup() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    final controller = _controller;
    if (controller == null) return;
    final result = await controller.checkForUpdates();
    if (!mounted || !result.isAvailable) return;
    final info = result.info!;
    if (_notifiedUpdateVersion == info.version) return;
    _notifiedUpdateVersion = info.version;
    final l10n = controller.l10n;
    showAppToast(
      context,
      l10n.t('update_available_message', {'version': info.version}),
      duration: const Duration(seconds: 6),
      action: AppToastAction(
        label: l10n.t('update_view'),
        onPressed: () =>
            unawaited(controller.bridge.openExternalUrl(info.releaseUrl)),
      ),
    );
  }

  Future<bool> _confirmSshHostKey(HostKeyPromptData prompt) async {
    final controller = _controller;
    if (controller == null) return false;
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(l10n.t('ssh_host_key_title')),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${prompt.host}:${prompt.port}',
                style: const TextStyle(
                  fontFamily: 'RsTerminalMono',
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.t('ssh_host_key_key_type', {'type': prompt.keyType}),
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              SelectableText(
                prompt.fingerprint,
                style: const TextStyle(
                  fontFamily: 'RsTerminalMono',
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                l10n.t('ssh_host_key_warning'),
                style: TextStyle(fontSize: 11.5, color: scheme.error),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.t('ssh_host_key_reject')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.t('ssh_host_key_trust')),
          ),
        ],
      ),
    );
    return accepted == true;
  }

  void _registerGlobalShortcuts() {
    AppShortcutRegistry.instance.setGlobalHandlers(this, {
      'app.openSettings': () {
        if (mounted) unawaited(openSettings(context));
      },
      'app.newLocalTerminal': () {
        final controller = _controller;
        if (controller != null) unawaited(controller.openLocalTerminal());
      },
      'app.toggleTaskSwitcher': _toggleTaskSwitcher,
      'app.nextSession': () => _switchSession(1),
      'app.prevSession': () => _switchSession(-1),
      'app.toggleSidebar': _toggleSidebarShortcut,
      'app.toggleFullscreen': () => unawaited(_toggleTerminalFullscreen()),
    });
  }

  void _switchSession(int delta) {
    final controller = _controller;
    if (controller == null || controller.sessions.isEmpty) return;
    final sessions = controller.sessions;
    final activeId = controller.activeSessionId;
    var index = sessions.indexWhere((s) => s.id == activeId);
    if (index < 0) index = 0;
    final next = (index + delta + sessions.length) % sessions.length;
    unawaited(controller.focusSession(sessions[next].id));
  }

  Future<void> _setTerminalFullscreen(bool value) async {
    if (!mounted || _terminalFullscreen == value) return;
    final controller = _controller;
    if (value && controller?.focusedSession?.kind != 'terminal') return;
    if (value && _taskSwitcherOpen) {
      _switcherKey.currentState?.dismiss();
    }
    setState(() => _terminalFullscreen = value);
    if (desktopWindow.platformSupported) {
      await desktopWindow.setFullScreen(value);
    } else {
      await SystemChrome.setEnabledSystemUIMode(
        value ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    }
  }

  Future<void> _toggleTerminalFullscreen() =>
      _setTerminalFullscreen(!_terminalFullscreen);

  void _toggleSidebarShortcut() {
    if (!mounted) return;
    if (MediaQuery.sizeOf(context).width >= 980) {
      setState(() => _sidebarVisible = !_sidebarVisible);
    } else {
      final scaffold = _scaffoldKey.currentState;
      if (scaffold?.isDrawerOpen == true) {
        scaffold?.closeDrawer();
      } else {
        scaffold?.openDrawer();
      }
    }
  }

  @override
  void dispose() {
    AppShortcutRegistry.instance.clearGlobalHandlers(this);
    desktopWindow.removeListener(_onDesktopWindowChanged);
    _controller?.removeListener(_onControllerChanged);
    if (_terminalFullscreen && !desktopWindow.platformSupported) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  void _onControllerChanged() {
    final controller = _controller;
    if (_terminalFullscreen &&
        controller != null &&
        controller.focusedSession?.kind != 'terminal') {
      unawaited(_setTerminalFullscreen(false));
    }
    final error = controller?.lastError;
    if (error == null || error == _lastError) return;
    _lastError = error;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showAppToast(context, error, kind: AppToastKind.error);
      _controller?.clearError();
      _lastError = null;
    });
  }

  Future<bool> _confirmQuit(AppController controller) async {
    if (controller.sessions.isEmpty) return true;
    final l10n = controller.l10n;
    return confirm(
      context,
      title: l10n.t('quit_with_sessions_title'),
      message: l10n.t('quit_with_sessions_body', {
        'count': controller.sessions.length,
      }),
      confirmLabel: l10n.t('quit_with_sessions_confirm'),
      danger: true,
    );
  }

  Future<void> _closeWindow(AppController controller) async {
    if (_closingWindow) return;
    _closingWindow = true;
    try {
      if (!await _confirmQuit(controller) || !mounted) return;
      if (!await controller.requestCloseDocumentsForSession(null)) return;
      if (!mounted) return;
      await EditorIpcServer.instance.stop();
      await desktopWindow.close().timeout(
        const Duration(seconds: 3),
        onTimeout: () async {
          AppLog.warn(
            'desktop window close timed out; forcing process exit',
            target: 'rsterm::window',
          );
          await controller.exitApp();
        },
      );
    } catch (e) {
      AppLog.warn('window close failed: $e', target: 'rsterm::window');
    } finally {
      _closingWindow = false;
    }
  }

  void _openSidebarTab(SidebarTab tab, {required bool openDrawer}) {
    setState(() {
      _tab = tab;
      if (!openDrawer) _sidebarVisible = true;
    });
    if (!openDrawer) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scaffoldKey.currentState?.openDrawer();
    });
  }

  void _openDrawer() => _scaffoldKey.currentState?.openDrawer();

  void _toggleTaskSwitcher() {
    if (!mounted) return;
    if (_taskSwitcherOpen) {
      _switcherKey.currentState?.dismiss();
      return;
    }
    final controller = _controller;
    if (controller == null || controller.sessions.isEmpty) return;
    setState(() => _taskSwitcherOpen = true);
  }

  void _handleTitleTap() => _toggleTaskSwitcher();

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final desktop = desktopWindow.active;
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 980;
    final fullscreen =
        _terminalFullscreen && controller.focusedSession?.kind == 'terminal';
    final sidebar = _Sidebar(
      tab: _tab,
      onTabChanged: (t) {
        if (t == _tab) return;
        setState(() => _tab = t);
      },
      onSessionSelected: () {
        if (_taskSwitcherOpen) _switcherKey.currentState?.dismiss();
      },
    );
    final workspace = TaskSwitcherStage(
      key: _switcherKey,
      controller: controller,
      open: _taskSwitcherOpen,
      onClosed: () {
        if (mounted) setState(() => _taskSwitcherOpen = false);
      },
      child: sessionsEmpty(controller)
          ? const HomePage()
          : const WorkspaceView(),
    );
    final showEditor = controller.editorVisible && !fullscreen;
    final splitEditor = showEditor && wide && width >= 1120;
    final editorWidth = math.min(640.0, math.max(420.0, width * 0.40));
    final editorPane = EditorShortcutLayer(
      controller: controller,
      registerGlobalShortcuts: false,
      onOpenSettings: () => unawaited(openEditorSettings(context)),
      child: const TextEditorWorkspace(),
    );
    final Widget mainArea;
    if (splitEditor) {
      mainArea = Row(
        children: [
          Expanded(child: workspace),
          const VerticalDivider(width: 1),
          SizedBox(width: editorWidth, child: editorPane),
        ],
      );
    } else if (showEditor) {
      mainArea = Stack(
        children: [
          Positioned.fill(child: workspace),
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Material(
                elevation: 8,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: editorPane,
              ),
            ),
          ),
        ],
      );
    } else {
      mainArea = workspace;
    }
    final maxSidebarWidth = math.max(_minSidebarWidth, width * 0.75);
    final sidebarWidth = (_sidebarWidth ?? _minSidebarWidth).clamp(
      _minSidebarWidth,
      maxSidebarWidth,
    );
    Widget sidebarHandle() {
      final scheme = Theme.of(context).colorScheme;
      return MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) {
            _sidebarDragWidth = sidebarWidth;
          },
          onHorizontalDragUpdate: (details) {
            final delta = details.primaryDelta ?? 0;
            _sidebarDragWidth = (_sidebarDragWidth + delta).clamp(
              0.0,
              maxSidebarWidth,
            );
            if (_sidebarDragWidth < _minSidebarWidth) {
              setState(() {
                _sidebarVisible = false;
                _sidebarWidth = _minSidebarWidth;
              });
              final controller = _controller;
              if (controller != null) {
                unawaited(controller.setFunctionPaneWidth(_minSidebarWidth));
              }
            } else {
              setState(() => _sidebarWidth = _sidebarDragWidth);
            }
          },
          onHorizontalDragEnd: (_) {
            final controller = _controller;
            final value = _sidebarDragWidth < _minSidebarWidth
                ? _minSidebarWidth
                : _sidebarDragWidth.clamp(_minSidebarWidth, maxSidebarWidth);
            if (controller != null) {
              unawaited(controller.setFunctionPaneWidth(value));
            }
          },
          child: SizedBox(
            width: 5,
            child: Center(
              child: Container(width: 1, color: scheme.outlineVariant),
            ),
          ),
        ),
      );
    }

    final body = Row(
      children: [
        if (wide && _sidebarVisible) ...[
          SizedBox(width: sidebarWidth, child: sidebar),
          sidebarHandle(),
        ],
        Expanded(child: mainArea),
      ],
    );

    Widget scaffold;
    if (fullscreen) {
      scaffold = Scaffold(
        key: _scaffoldKey,
        body: SafeArea(
          top: false,
          child: Stack(
            children: [
              Positioned.fill(child: workspace),
              Positioned(
                top: 4,
                right: 6,
                child: SafeArea(
                  child: _FullscreenExitButton(
                    onPressed: () => unawaited(_setTerminalFullscreen(false)),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } else if (desktop || appIsWeb) {
      final titleBar = _DesktopTitleBar(
        wide: wide,
        onHome: () => _openSidebarTab(SidebarTab.home, openDrawer: !wide),
        onOpenSidebar: (tab) => _openSidebarTab(tab, openDrawer: !wide),
        onOpenDrawer: _openDrawer,
        onClose: () => _closeWindow(controller),
        sidebarVisible: _sidebarVisible,
        onToggleSidebar: () =>
            setState(() => _sidebarVisible = !_sidebarVisible),
        taskSwitcherOpen: _taskSwitcherOpen,
        onToggleTaskSwitcher: _handleTitleTap,
        terminalFullscreen: _terminalFullscreen,
        onToggleFullscreen: () => unawaited(_toggleTerminalFullscreen()),
        showWindowControls: desktop,
      );
      final shell = Column(
        children: [
          titleBar,
          Expanded(
            child: Scaffold(
              key: _scaffoldKey,
              drawer: wide
                  ? null
                  : Drawer(width: 268, child: SafeArea(child: sidebar)),
              body: SafeArea(top: false, child: body),
            ),
          ),
        ],
      );
      scaffold = desktop
          ? DesktopResizeArea(resizeEdgeSize: 4, child: shell)
          : shell;
    } else {
      scaffold = Scaffold(
        key: _scaffoldKey,
        appBar: _AppBar(
          wide: wide,
          onHome: () => _openSidebarTab(SidebarTab.home, openDrawer: !wide),
          onOpenSidebar: (tab) => _openSidebarTab(tab, openDrawer: !wide),
          taskSwitcherOpen: _taskSwitcherOpen,
          onToggleTaskSwitcher: _handleTitleTap,
          terminalFullscreen: _terminalFullscreen,
          onToggleFullscreen: () => unawaited(_toggleTerminalFullscreen()),
        ),
        drawer: wide
            ? null
            : Drawer(width: 268, child: SafeArea(child: sidebar)),
        body: SafeArea(top: false, child: body),
      );
    }

    if (controller.editorOpenJobs.isNotEmpty) {
      scaffold = Stack(
        children: [
          Positioned.fill(child: scaffold),
          Positioned(
            top: (desktop || appIsWeb) && !fullscreen
                ? kDesktopTitleBarHeight + 8
                : 54,
            right: 12,
            child: SafeArea(
              child: OpenJobsProgressCard(
                l10n: controller.l10n,
                jobs: controller.editorOpenJobs.values.toList(growable: false),
                onCancel: controller.cancelOpenJob,
              ),
            ),
          ),
        ],
      );
    }
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final handled = AppShortcutRegistry.instance.handle(
          event,
          ShortcutScope.global,
          (_) => false,
        );
        if (handled) return KeyEventResult.handled;
        final controller = _controller;
        final session = controller?.focusedSession;
        if (controller != null &&
            session != null &&
            isSessionDisconnected(session)) {
          final keyboard = HardwareKeyboard.instance;
          final plain =
              !keyboard.isControlPressed &&
              !keyboard.isAltPressed &&
              !keyboard.isMetaPressed;
          if (event is KeyDownEvent && plain) {
            if (event.logicalKey == LogicalKeyboardKey.keyR) {
              unawaited(controller.reconnect(session.id));
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter) {
              unawaited(controller.closeSession(session.id));
              return KeyEventResult.handled;
            }
          }
        }
        return KeyEventResult.ignored;
      },
      child: PopScope(
        canPop:
            controller.sessions.isEmpty && !controller.hasDirtyEditorDocuments,
        onPopInvokedWithResult: (didPop, result) async {
          if (didPop) return;
          if (_terminalFullscreen) {
            await _setTerminalFullscreen(false);
            return;
          }
          if (_taskSwitcherOpen) {
            _switcherKey.currentState?.dismiss();
            return;
          }
          if (!await _confirmQuit(controller) || !mounted) return;
          if (!await controller.requestCloseDocumentsForSession(null)) return;
          if (mounted) SystemNavigator.pop();
        },
        child: scaffold,
      ),
    );
  }

  bool sessionsEmpty(AppController controller) => controller.sessions.isEmpty;
}
