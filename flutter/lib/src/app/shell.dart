import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../features/commands/commands_view.dart';
import '../features/connections/connection_editor.dart';
import '../features/connections/connections_view.dart';
import '../features/files/files_page.dart';
import '../features/files/sidebar_files_view.dart';
import '../features/home/home_page.dart';
import '../features/monitor/monitor_view.dart';
import '../features/settings/settings_page.dart';
import '../features/terminal/terminal_page.dart';
import '../shared/widgets.dart';
import 'app.dart';
import 'app_controller.dart';

enum SidebarTab { home, active, connections, commands, files, monitor }

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  SidebarTab _tab = SidebarTab.active;
  AppController? _controller;
  String? _lastError;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppScope.of(context);
    if (_controller != controller) {
      _controller?.removeListener(_onControllerChanged);
      _controller = controller;
      _controller!.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    final error = _controller?.lastError;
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
      message: l10n.t(
        'quit_with_sessions_body',
        {'count': controller.sessions.length},
      ),
      confirmLabel: l10n.t('quit_with_sessions_confirm'),
      danger: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 980;
    final sidebar = _Sidebar(
      tab: _tab,
      onTabChanged: (t) => setState(() => _tab = t),
      onHome: () => setState(() => _tab = SidebarTab.home),
    );

    return PopScope(
      canPop: controller.sessions.isEmpty,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (await _confirmQuit(controller) && mounted) {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
      appBar: _AppBar(
        wide: wide,
        onHome: () => setState(() => _tab = SidebarTab.home),
        onOpenSidebar: (tab) => setState(() => _tab = tab),
      ),
      drawer: wide ? null : Drawer(width: 300, child: SafeArea(child: sidebar)),
      body: Row(
        children: [
          if (wide) ...[
            SizedBox(width: 260, child: sidebar),
            const VerticalDivider(width: 1),
          ],
          Expanded(
            child: sessionsEmpty(controller)
                ? const HomePage()
                : const WorkspaceView(),
          ),
        ],
      ),
      ),
    );
  }

  bool sessionsEmpty(AppController controller) => controller.sessions.isEmpty;
}

class _AppBar extends StatelessWidget implements PreferredSizeWidget {
  const _AppBar({
    required this.wide,
    required this.onHome,
    required this.onOpenSidebar,
  });

  final bool wide;
  final VoidCallback onHome;
  final ValueChanged<SidebarTab> onOpenSidebar;

  @override
  Size get preferredSize => const Size.fromHeight(46);

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AppBar(
      titleSpacing: 8,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.terminal_rounded, color: scheme.primary, size: 22),
          const SizedBox(width: 8),
          if (wide) ...[
            Text(
              'rsTerminal',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(width: 14),
            _MenuBar(onOpenSidebar: onOpenSidebar, onHome: onHome),
          ],
        ],
      ),
      actions: [
        IconButton(
          tooltip: l10n.t('home_saved_connections'),
          onPressed: onHome,
          icon: const Icon(Icons.home_outlined),
        ),
        IconButton(
          tooltip: l10n.t('new_connection'),
          onPressed: () => editConnection(context, null),
          icon: const Icon(Icons.add_link),
        ),
        IconButton(
          tooltip: l10n.t('settings'),
          onPressed: () => openSettings(context),
          icon: const Icon(Icons.settings_outlined),
        ),
        PopupMenuButton<String>(
          tooltip: l10n.t('menu_help'),
          icon: const Icon(Icons.more_vert),
          onSelected: (value) async {
            switch (value) {
              case 'theme':
                final next = controller.prefs.uiTheme == 'dark'
                    ? 'light'
                    : 'dark';
                await controller.setUiTheme(next);
              case 'about':
                await showAbout(context);
              case 'connections':
                onOpenSidebar(SidebarTab.connections);
              case 'active':
                onOpenSidebar(SidebarTab.active);
              case 'commands':
                onOpenSidebar(SidebarTab.commands);
              case 'files':
                onOpenSidebar(SidebarTab.files);
              case 'monitor':
                onOpenSidebar(SidebarTab.monitor);
              case 'quit':
                break;
            }
          },
          itemBuilder: (context) => [
            PopupMenuItem(
              value: 'theme',
              child: ListTile(
                leading: Icon(
                  controller.themeMode == ThemeMode.dark
                      ? Icons.light_mode
                      : Icons.dark_mode,
                ),
                title: Text(l10n.t('settings_appearance_theme')),
              ),
            ),
            PopupMenuItem(
              value: 'connections',
              child: ListTile(
                leading: const Icon(Icons.cable_outlined),
                title: Text(l10n.t('sidebar_connections')),
              ),
            ),
            PopupMenuItem(
              value: 'commands',
              child: ListTile(
                leading: const Icon(Icons.bolt_outlined),
                title: Text(l10n.t('sidebar_tab_commands')),
              ),
            ),
            PopupMenuItem(
              value: 'files',
              child: ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(l10n.t('sidebar_tab_files')),
              ),
            ),
            PopupMenuItem(
              value: 'monitor',
              child: ListTile(
                leading: const Icon(Icons.monitor_heart_outlined),
                title: Text(l10n.t('sidebar_tab_monitor')),
              ),
            ),
            const PopupMenuDivider(),
            PopupMenuItem(
              value: 'about',
              child: ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(l10n.t('menu_about')),
              ),
            ),
          ],
        ),
        const SizedBox(width: 6),
      ],
    );
  }
}

class _MenuBar extends StatelessWidget {
  const _MenuBar({required this.onOpenSidebar, required this.onHome});

  final ValueChanged<SidebarTab> onOpenSidebar;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    final l10n = AppScope.l10n(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _MenuButton(
          label: l10n.t('menu_connection'),
          items: [
            _MenuItem(
              l10n.t('menu_connection_new'),
              () => editConnection(context, null),
            ),
            _MenuItem(
              l10n.t('menu_connection_open'),
              () => onOpenSidebar(SidebarTab.connections),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_commands'),
          items: [
            _MenuItem(
              l10n.t('menu_commands_new'),
              () => editCommand(context, null),
            ),
            _MenuItem(
              l10n.t('menu_commands_manage'),
              () => onOpenSidebar(SidebarTab.commands),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_view'),
          items: [
            _MenuItem(
              l10n.t('sidebar_tab_active'),
              () => onOpenSidebar(SidebarTab.active),
            ),
            _MenuItem(
              l10n.t('sidebar_tab_files'),
              () => onOpenSidebar(SidebarTab.files),
            ),
            _MenuItem(
              l10n.t('sidebar_tab_monitor'),
              () => onOpenSidebar(SidebarTab.monitor),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_preferences'),
          items: [
            _MenuItem(l10n.t('menu_settings'), () => openSettings(context)),
            _MenuItem(
              l10n.t('menu_preferences_users'),
              () => openSettings(context, tab: SettingsTab.users),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_help'),
          items: [_MenuItem(l10n.t('menu_about'), () => showAbout(context))],
        ),
      ],
    );
  }
}

class _MenuItem {
  const _MenuItem(this.label, this.onSelected);
  final String label;
  final VoidCallback onSelected;
}

class _MenuButton extends StatelessWidget {
  const _MenuButton({required this.label, required this.items});

  final String label;
  final List<_MenuItem> items;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      tooltip: label,
      position: PopupMenuPosition.under,
      onSelected: (i) => items[i].onSelected(),
      itemBuilder: (context) => [
        for (var i = 0; i < items.length; i++)
          PopupMenuItem(value: i, child: Text(items[i].label)),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Text(label),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.tab,
    required this.onTabChanged,
    required this.onHome,
  });

  final SidebarTab tab;
  final ValueChanged<SidebarTab> onTabChanged;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerLowest,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.t('sidebar_title'),
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  tooltip: l10n.t('new_connection'),
                  onPressed: () => editConnection(context, null),
                  icon: const Icon(Icons.add, size: 20),
                ),
              ],
            ),
          ),
          _SidebarTabs(tab: tab, onChanged: onTabChanged),
          const Divider(height: 1),
          Expanded(child: _sidebarBody(context, controller, tab, onTabChanged)),
        ],
      ),
    );
  }

  Widget _sidebarBody(
    BuildContext context,
    AppController controller,
    SidebarTab tab,
    ValueChanged<SidebarTab> onTabChanged,
  ) {
    switch (tab) {
      case SidebarTab.home:
        return HomePage(embedded: true);
      case SidebarTab.active:
        return const ActiveSessionsView();
      case SidebarTab.connections:
        return const ConnectionsView();
      case SidebarTab.commands:
        return const CommandsView();
      case SidebarTab.files:
        return const SidebarFilesView();
      case SidebarTab.monitor:
        return const MonitorView();
    }
  }
}

class _SidebarTabs extends StatelessWidget {
  const _SidebarTabs({required this.tab, required this.onChanged});

  final SidebarTab tab;
  final ValueChanged<SidebarTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppScope.l10n(context);
    final items = [
      (SidebarTab.home, Icons.home_outlined, l10n.t('sidebar_home')),
      (SidebarTab.active, Icons.layers_outlined, l10n.t('sidebar_tab_active')),
      (
        SidebarTab.connections,
        Icons.cable_outlined,
        l10n.t('sidebar_tab_connections'),
      ),
      (
        SidebarTab.commands,
        Icons.bolt_outlined,
        l10n.t('sidebar_tab_commands'),
      ),
      (SidebarTab.files, Icons.folder_outlined, l10n.t('sidebar_tab_files')),
      (
        SidebarTab.monitor,
        Icons.monitor_heart_outlined,
        l10n.t('sidebar_tab_monitor'),
      ),
    ];
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
      child: Row(
        children: [
          for (final (value, icon, label) in items)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Tooltip(
                message: label,
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: () => onChanged(value),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: tab == value
                          ? scheme.secondaryContainer
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      icon,
                      size: 17,
                      color: tab == value
                          ? scheme.onSecondaryContainer
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class ActiveSessionsView extends StatelessWidget {
  const ActiveSessionsView({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    if (controller.sessions.isEmpty) {
      return EmptyState(
        icon: Icons.layers_outlined,
        title: l10n.t('sidebar_no_sessions'),
        hint: l10n.t('open_terminal_hint'),
        action: FilledButton.icon(
          onPressed: () => editConnection(context, null),
          icon: const Icon(Icons.add),
          label: Text(l10n.t('new_connection')),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(6),
      itemCount: controller.sessions.length,
      separatorBuilder: (_, _) => const SizedBox(height: 4),
      itemBuilder: (context, index) {
        final s = controller.sessions[index];
        final active = s.id == controller.activeSessionId;
        final color = s.state == 'connected'
            ? const Color(0xFF3FB27F)
            : s.state == 'error' || s.state == 'lost'
            ? Theme.of(context).colorScheme.error
            : const Color(0xFFD99A2B);
        return Draggable<String>(
          data: s.id,
          feedback: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(s.label),
            ),
          ),
          child: ListTile(
          selected: active,
          leading: Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(
                s.kind == 'files'
                    ? Icons.folder_outlined
                    : connectionIcon(s.connType),
              ),
              Positioned(
                right: -1,
                bottom: -1,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.surface,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
          title: Text(s.label, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            s.state == 'connected'
                ? (s.cwd ?? s.connType)
                : l10n.t(
                    s.state == 'connecting'
                        ? 'connecting'
                        : s.state == 'lost' || s.state == 'error'
                        ? 'disconnected'
                        : 'disconnected',
                  ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (s.unread > 0) Badge(label: Text('${s.unread}')),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_horiz, size: 18),
                onSelected: (v) async {
                  switch (v) {
                    case 'duplicate':
                      await controller.duplicateSession(s.id);
                    case 'reconnect':
                      await controller.reconnect(s.id);
                    case 'close':
                      await controller.closeSession(s.id);
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'duplicate',
                    child: Text(l10n.t('duplicate')),
                  ),
                  PopupMenuItem(
                    value: 'reconnect',
                    child: Text(l10n.t('reconnect')),
                  ),
                  PopupMenuItem(value: 'close', child: Text(l10n.t('delete'))),
                ],
              ),
            ],
          ),
          onTap: () => controller.focusSession(s.id),
        ),
        );
      },
    );
  }
}

class WorkspaceView extends StatefulWidget {
  const WorkspaceView({super.key});

  @override
  State<WorkspaceView> createState() => _WorkspaceViewState();
}

class _WorkspaceViewState extends State<WorkspaceView> {
  double _ratio = .5;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final panes = controller.panes;
    final maximized = controller.maximizedPane;
    final count = panes.length;

    Widget workspace;
    if (maximized != null && maximized < count) {
      final id = panes[maximized].sessionId;
      workspace = id == null
          ? _EmptyPane(paneIndex: maximized, showHeader: true)
          : _SessionPane(
              sessionId: id,
              paneIndex: maximized,
              showHeader: true,
              maximized: true,
            );
    } else if (count > 1) {
      workspace = _buildSplit(context, controller);
    } else {
      final id = controller.activeSessionId;
      workspace = id == null
          ? _EmptyPane(paneIndex: 0, showHeader: false)
          : _SessionPane(
              sessionId: id,
              paneIndex: 0,
              showHeader: false,
            );
    }

    return Column(
      children: [
        _SessionTabs(controller: controller),
        Expanded(
          child: DragTarget<String>(
            onAcceptWithDetails: (details) {
              controller.addSessionPane(details.data);
            },
            builder: (context, candidates, rejected) {
              return DecoratedBox(
                decoration: BoxDecoration(
                  border: candidates.isNotEmpty
                      ? Border.all(
                          color: Theme.of(context).colorScheme.primary,
                          width: 2,
                        )
                      : null,
                ),
                child: workspace,
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSplit(BuildContext context, AppController controller) {
    final panes = controller.panes;
    if (panes.length == 2) {
      final direction =
          controller.splitDirection ?? SplitDirection.horizontal;
      final children = [
        Expanded(
          flex: (_ratio * 1000).round(),
          child: _paneSlot(controller, 0, showHeader: true),
        ),
        _divider(context, direction),
        Expanded(
          flex: ((1 - _ratio) * 1000).round(),
          child: _paneSlot(controller, 1, showHeader: true),
        ),
      ];
      return direction == SplitDirection.horizontal
          ? Row(children: children)
          : Column(children: children);
    }

    // 3–4 panes: 2×2 grid, equal sizes.
    final top = [0, 1].where((i) => i < panes.length).toList();
    final bottom = [2, 3].where((i) => i < panes.length).toList();
    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              for (var i = 0; i < top.length; i++) ...[
                if (i > 0) const VerticalDivider(width: 1),
                Expanded(child: _paneSlot(controller, top[i], showHeader: true)),
              ],
              if (top.length < 2) const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: Row(
            children: [
              for (var i = 0; i < bottom.length; i++) ...[
                if (i > 0) const VerticalDivider(width: 1),
                Expanded(
                  child: _paneSlot(controller, bottom[i], showHeader: true),
                ),
              ],
              if (bottom.length < 2) const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _paneSlot(
    AppController controller,
    int index, {
    required bool showHeader,
  }) {
    final id = controller.panes[index].sessionId;
    if (id == null) {
      return _EmptyPane(paneIndex: index, showHeader: showHeader);
    }
    return _SessionPane(
      sessionId: id,
      paneIndex: index,
      showHeader: showHeader,
    );
  }

  Widget _divider(BuildContext context, SplitDirection direction) {
    final horizontal = direction == SplitDirection.horizontal;
    return MouseRegion(
      cursor: horizontal
          ? SystemMouseCursors.resizeColumn
          : SystemMouseCursors.resizeRow,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (details) {
          final size = MediaQuery.sizeOf(context);
          setState(() {
            final delta = horizontal
                ? details.delta.dx / size.width
                : details.delta.dy / size.height;
            _ratio = (_ratio + delta).clamp(.2, .8);
          });
        },
        child: Container(
          width: horizontal ? 6 : double.infinity,
          height: horizontal ? double.infinity : 6,
          color: Theme.of(context).dividerColor,
        ),
      ),
    );
  }
}

class _EmptyPane extends StatelessWidget {
  const _EmptyPane({required this.paneIndex, required this.showHeader});

  final int paneIndex;
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    return GestureDetector(
      onTap: () => controller.selectPane(paneIndex),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(
            color: controller.paneColor(paneIndex).withValues(alpha: .4),
          ),
        ),
        child: Column(
          children: [
            if (showHeader)
              _PaneHeader(
                paneIndex: paneIndex,
                title: l10n.t('empty_pane'),
                color: controller.paneColor(paneIndex),
                empty: true,
              ),
            Expanded(
              child: EmptyState(
                icon: Icons.layers_outlined,
                title: l10n.t('empty_pane'),
                hint: l10n.t('open_terminal_hint'),
                action: FilledButton.icon(
                  onPressed: () => editConnection(context, null),
                  icon: const Icon(Icons.add),
                  label: Text(l10n.t('new_connection')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaneHeader extends StatelessWidget {
  const _PaneHeader({
    required this.paneIndex,
    required this.title,
    required this.color,
    this.icon = Icons.terminal,
    this.empty = false,
    this.maximized = false,
    this.onClose,
  });

  final int paneIndex;
  final String title;
  final Color color;
  final IconData icon;
  final bool empty;
  final bool maximized;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (!empty)
            IconButton(
              tooltip: maximized
                  ? l10n.t('exit_fullscreen')
                  : l10n.t('fullscreen'),
              onPressed: () => controller.toggleMaximizePane(paneIndex),
              icon: Icon(
                maximized ? Icons.fullscreen_exit : Icons.fullscreen,
                size: 16,
              ),
            ),
          IconButton(
            tooltip: l10n.t('minimize_pane'),
            onPressed: () {
              controller.selectPane(paneIndex);
              controller.closeActivePane();
            },
            icon: const Icon(Icons.remove, size: 16),
          ),
          if (onClose != null)
            IconButton(
              tooltip: l10n.t('close_session'),
              onPressed: onClose,
              icon: Icon(
                Icons.close,
                size: 16,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
        ],
      ),
    );
  }
}

class _SessionTabs extends StatelessWidget {
  const _SessionTabs({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 38,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              child: Row(
                children: [
                  for (final session in controller.sessions) ...[
                    Draggable<String>(
                      data: session.id,
                      feedback: Material(
                        elevation: 6,
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Text(session.label),
                        ),
                      ),
                      childWhenDragging: Opacity(
                        opacity: .35,
                        child: _SessionTab(
                          session: session,
                          selected: session.id == controller.activeSessionId,
                          onTap: () {},
                          onClose: () {},
                        ),
                      ),
                      child: _SessionTab(
                        session: session,
                        selected: session.id == controller.activeSessionId,
                        onTap: () => controller.focusSession(session.id),
                        onClose: () => controller.closeSession(session.id),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.t('split'),
            onPressed: () =>
                controller.splitActivePane(SplitDirection.horizontal),
            icon: const Icon(Icons.vertical_split, size: 18),
          ),
          IconButton(
            tooltip: l10n.t('split'),
            onPressed: () =>
                controller.splitActivePane(SplitDirection.vertical),
            icon: const Icon(Icons.horizontal_split, size: 18),
          ),
          IconButton(
            tooltip: l10n.t('new_connection'),
            onPressed: () => editConnection(context, null),
            icon: const Icon(Icons.add, size: 20),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class _SessionTab extends StatelessWidget {
  const _SessionTab({
    required this.session,
    required this.selected,
    required this.onTap,
    required this.onClose,
  });

  final dynamic session;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = connectionColor(context, session.connType);
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? scheme.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected ? color.withValues(alpha: .55) : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              session.kind == 'files'
                  ? Icons.folder_outlined
                  : connectionIcon(session.connType),
              size: 15,
              color: color,
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Text(
                session.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            const SizedBox(width: 4),
            InkWell(
              onTap: onClose,
              child: Icon(
                Icons.close,
                size: 14,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionPane extends StatelessWidget {
  const _SessionPane({
    required this.sessionId,
    required this.paneIndex,
    required this.showHeader,
    this.maximized = false,
  });

  final String sessionId;
  final int paneIndex;
  final bool showHeader;
  final bool maximized;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final session = controller.sessionById(sessionId);
    if (session == null) return const SizedBox.shrink();
    final isActive = controller.activePane == paneIndex;
    final accent = controller.paneColor(paneIndex);
    return GestureDetector(
      onTap: () => controller.selectPane(paneIndex),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(
            color: accent.withValues(alpha: isActive ? .85 : .38),
            width: isActive ? 1.5 : 1,
          ),
        ),
        child: Column(
          children: [
            if (showHeader)
              _PaneHeader(
                paneIndex: paneIndex,
                title: session.label,
                color: accent,
                icon: session.kind == 'files'
                    ? Icons.folder_outlined
                    : connectionIcon(session.connType),
                maximized: maximized,
                onClose: () => controller.closeSession(sessionId),
              ),
            Expanded(
              child: session.kind == 'files'
                  ? FilesPage(sessionId: sessionId)
                  : TerminalPage(sessionId: sessionId, compactHeader: true),
            ),
          ],
        ),
      ),
    );
  }
}
