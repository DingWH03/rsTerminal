import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/legacy.dart' show DragToResizeArea;

import '../features/commands/commands_view.dart';
import '../features/connections/connection_editor.dart';
import '../features/connections/connections_view.dart';
import '../features/files/files_page.dart';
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
import '../shared/widgets.dart';
import 'app.dart';
import 'app_controller.dart';
import 'app_shortcuts.dart';
import '../rust/api/types.dart';
import 'window_chrome.dart';

part 'shell/menus.dart';
part 'shell/title_bar.dart';
part 'shell/sidebar.dart';
part 'shell/active_sessions.dart';
part 'shell/workspace.dart';
part 'shell/task_switcher.dart';

enum SidebarTab { home, active, connections, commands, files, monitor }

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  SidebarTab _tab = SidebarTab.active;
  bool _sidebarVisible = true;
  bool _taskSwitcherOpen = false;
  bool _terminalFullscreen = false;
  final GlobalKey<TaskSwitcherStageState> _switcherKey =
      GlobalKey<TaskSwitcherStageState>();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  AppController? _controller;
  String? _lastError;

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
      _controller!.addListener(_onControllerChanged);
      _registerGlobalShortcuts();
    }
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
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
    if (await _confirmQuit(controller) && mounted) {
      await desktopWindow.close();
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

  void _handleTitleTap() {
    if (_taskSwitcherOpen) {
      _switcherKey.currentState?.dismiss();
      return;
    }
    final controller = _controller;
    if (controller == null || controller.sessions.isEmpty) return;
    setState(() => _taskSwitcherOpen = true);
  }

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
      onTabChanged: (t) => setState(() => _tab = t),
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
    final Widget mainArea;
    if (splitEditor) {
      mainArea = Row(
        children: [
          Expanded(child: workspace),
          const VerticalDivider(width: 1),
          SizedBox(width: editorWidth, child: const TextEditorWorkspace()),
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
                child: const TextEditorWorkspace(),
              ),
            ),
          ),
        ],
      );
    } else {
      mainArea = workspace;
    }
    final body = Row(
      children: [
        if (wide && _sidebarVisible) ...[
          SizedBox(width: 260, child: sidebar),
          const VerticalDivider(width: 1),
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
    } else if (desktop) {
      scaffold = DragToResizeArea(
        resizeEdgeSize: 4,
        child: Column(
          children: [
            _DesktopTitleBar(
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
            ),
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
        ),
      );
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
          if (plain && event.logicalKey == LogicalKeyboardKey.keyR) {
            unawaited(controller.reconnect(session.id));
            return KeyEventResult.handled;
          }
          if (plain &&
              (event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
            unawaited(controller.closeSession(session.id));
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: PopScope(
        canPop: controller.sessions.isEmpty,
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
          if (await _confirmQuit(controller) && mounted) {
            SystemNavigator.pop();
          }
        },
        child: scaffold,
      ),
    );
  }

  bool sessionsEmpty(AppController controller) => controller.sessions.isEmpty;
}
