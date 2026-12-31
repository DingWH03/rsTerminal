import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_tokens.dart';
import '../../app/models.dart';
import '../../app/app_icons.dart';
import '../../rust/api/types.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/ui.dart';
import '../../shared/widgets.dart';
import '../connections/connection_editor.dart';
import '../settings/settings_page.dart';

class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    this.embedded = false,
    this.onOpenConnections,
    this.onOpenCommands,
    this.onOpenFiles,
    this.onOpenMonitor,
  });

  final bool embedded;
  final VoidCallback? onOpenConnections;
  final VoidCallback? onOpenCommands;
  final VoidCallback? onOpenFiles;
  final VoidCallback? onOpenMonitor;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final connections = [...controller.connections]
      ..sort((a, b) {
        final fav = b.favorite.toString().compareTo(a.favorite.toString());
        if (fav != 0) return fav;
        final last = (b.lastConnected ?? '').compareTo(a.lastConnected ?? '');
        if (last != 0) return last;
        return a
            .displayName(l10n, controller.users)
            .toLowerCase()
            .compareTo(b.displayName(l10n, controller.users).toLowerCase());
      });
    if (embedded) {
      return _EmbeddedHome(
        connections: connections,
        onOpenConnections: onOpenConnections,
        onOpenCommands: onOpenCommands,
        onOpenFiles: onOpenFiles,
        onOpenMonitor: onOpenMonitor,
      );
    }
    return _WorkspaceHome(controller: controller, connections: connections);
  }
}

class _EmbeddedHome extends StatelessWidget {
  const _EmbeddedHome({
    required this.connections,
    this.onOpenConnections,
    this.onOpenCommands,
    this.onOpenFiles,
    this.onOpenMonitor,
  });

  final List<ConnectionData> connections;
  final VoidCallback? onOpenConnections;
  final VoidCallback? onOpenCommands;
  final VoidCallback? onOpenFiles;
  final VoidCallback? onOpenMonitor;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final colors = AppColors.of(context);
    final session = controller.focusedSession;
    final recent = connections.take(4).toList(growable: false);
    final quickActions = <_HomeQuickActionData>[
      _HomeQuickActionData(
        icon: AppIcons.sessionsActive,
        title: l10n.t('home_local_terminal'),
        color: colors.success,
        onTap: () => controller.openLocalTerminal(),
      ),
      _HomeQuickActionData(
        icon: AppIcons.filesActive,
        title: l10n.t('home_file_manager'),
        color: colors.info,
        onTap: () => controller.openFileManager(null),
      ),
      _HomeQuickActionData(
        icon: AppIcons.connectionsActive,
        title: l10n.t('home_new_connection'),
        color: colors.accent,
        onTap: () => editConnection(context, null),
      ),
      _HomeQuickActionData(
        icon: AppIcons.commandsActive,
        title: l10n.t('sidebar_tab_commands'),
        color: colors.warning,
        onTap: onOpenCommands,
      ),
    ];
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
            children: [
              SidebarSectionHeader(title: l10n.t('home_quick_start')),
              const SizedBox(height: 2),
              LayoutBuilder(
                builder: (context, constraints) {
                  const spacing = 4.0;
                  final tileWidth = (constraints.maxWidth - spacing) / 2;
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (final action in quickActions)
                        SizedBox(
                          width: tileWidth,
                          child: _HomeQuickActionTile(data: action),
                        ),
                    ],
                  );
                },
              ),
              if (session != null) ...[
                const SizedBox(height: 8),
                SidebarSectionHeader(title: l10n.t('home_current_session')),
                const SizedBox(height: 2),
                _CurrentSessionCard(
                  session: session,
                  controller: controller,
                  onOpenFiles: onOpenFiles,
                  onOpenMonitor: onOpenMonitor,
                ),
              ],
              const SizedBox(height: 8),
              SidebarSectionHeader(
                title: l10n.t('home_recent_connections'),
                trailing: connections.isEmpty
                    ? null
                    : _HomeViewAllLink(
                        label: l10n.t('home_view_all'),
                        onTap: onOpenConnections,
                      ),
              ),
              const SizedBox(height: 2),
              if (connections.isEmpty)
                SizedBox(
                  height: 140,
                  child: EmptyState(
                    dense: true,
                    icon: AppIcons.connections,
                    title: l10n.t('home_no_connections'),
                  ),
                )
              else
                for (final c in recent)
                  _ConnectionCard(connection: c, compact: true),
            ],
          ),
        ),
        _HomeSettingsButton(
          onTap: () {
            final scaffold = Scaffold.maybeOf(context);
            if (scaffold != null && scaffold.isDrawerOpen) {
              scaffold.closeDrawer();
            }
            unawaited(openSettings(context));
          },
        ),
      ],
    );
  }
}

class _HomeSettingsButton extends StatelessWidget {
  const _HomeSettingsButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppScope.l10n(context);
    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: scheme.outlineVariant.withValues(alpha: .45)),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(4, 3, 4, 4),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.control),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('sidebar-home-settings'),
          borderRadius: BorderRadius.circular(AppRadii.control),
          hoverColor: scheme.onSurface.withValues(alpha: .05),
          onTap: onTap,
          child: SizedBox(
            height: 30,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.settings_outlined,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    l10n.t('settings'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeQuickActionData {
  const _HomeQuickActionData({
    required this.icon,
    required this.title,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final Color color;
  final VoidCallback? onTap;
}

class _HomeQuickActionTile extends StatelessWidget {
  const _HomeQuickActionTile({required this.data});

  final _HomeQuickActionData data;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = data.onTap != null;
    return Material(
      color: scheme.surfaceContainerHigh.withValues(alpha: .38),
      borderRadius: BorderRadius.circular(AppRadii.control),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        hoverColor: scheme.onSurface.withValues(alpha: .05),
        onTap: data.onTap,
        child: SizedBox(
          height: 34,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                Icon(
                  data.icon,
                  size: 16,
                  color: enabled
                      ? data.color
                      : scheme.onSurfaceVariant.withValues(alpha: .55),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    data.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: enabled
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant.withValues(alpha: .65),
                    ),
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

class _HomeViewAllLink extends StatelessWidget {
  const _HomeViewAllLink({required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = onTap == null
        ? scheme.onSurfaceVariant.withValues(alpha: .5)
        : scheme.primary;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 14, color: color),
          ],
        ),
      ),
    );
  }
}

class _CurrentSessionCard extends StatelessWidget {
  const _CurrentSessionCard({
    required this.session,
    required this.controller,
    this.onOpenFiles,
    this.onOpenMonitor,
  });

  final SessionInfo session;
  final AppController controller;
  final VoidCallback? onOpenFiles;
  final VoidCallback? onOpenMonitor;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final colors = AppColors.of(context);
    final disconnected =
        session.state == 'error' ||
        session.state == 'lost' ||
        session.state == 'closed';
    final statusColor = session.state == 'connected'
        ? colors.success
        : disconnected
        ? scheme.error
        : colors.warning;
    final isFiles = session.kind == 'files';
    final accent = isFiles
        ? colors.info
        : connectionColor(context, session.connType);
    final icon = isFiles
        ? Icons.folder_outlined
        : connectionIcon(session.connType);
    final subtitle = session.state == 'connected'
        ? session.sessionSubtitle()
        : l10n.t(session.state == 'connecting' ? 'connecting' : 'disconnected');
    final showTerminalActions = session.kind == 'terminal';
    return Material(
      color: scheme.secondaryContainer.withValues(alpha: .32),
      borderRadius: BorderRadius.circular(AppRadii.control),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        hoverColor: scheme.onSurface.withValues(alpha: .05),
        borderRadius: BorderRadius.circular(AppRadii.control),
        onTap: () {
          controller.focusSession(session.id);
          Scaffold.maybeOf(context)?.closeDrawer();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 5, 4, 5),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(icon, size: 14, color: accent),
                  ),
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: scheme.surfaceContainerLow,
                          width: 1.3,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      session.displayNumberedIdentity(l10n),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        height: 1.15,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.15,
                        color: disconnected
                            ? scheme.error
                            : scheme.onSurfaceVariant,
                        fontWeight: disconnected
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              ),
              if (showTerminalActions && onOpenFiles != null)
                AppCompactIconButton(
                  tooltip: l10n.t('sidebar_tab_files'),
                  icon: Icons.folder_outlined,
                  size: 24,
                  iconSize: 14,
                  onPressed: onOpenFiles!,
                ),
              if (showTerminalActions && onOpenMonitor != null)
                AppCompactIconButton(
                  tooltip: l10n.t('sidebar_tab_monitor'),
                  icon: Icons.monitor_heart_outlined,
                  size: 24,
                  iconSize: 14,
                  onPressed: onOpenMonitor!,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceHome extends StatelessWidget {
  const _WorkspaceHome({required this.controller, required this.connections});

  final AppController controller;
  final List<ConnectionData> connections;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxContentWidth = math.min(920.0, constraints.maxWidth - 48);
        final availableHeight = math.max(0.0, constraints.maxHeight - 40);
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: availableHeight,
              maxWidth: constraints.maxWidth,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxContentWidth),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _HomeHero(l10n: l10n),
                    const SizedBox(height: 22),
                    _HomeSectionLabel(label: l10n.t('home_quick_start')),
                    const SizedBox(height: 10),
                    _QuickActions(controller: controller, l10n: l10n),
                    const SizedBox(height: 20),
                    _SavedConnectionsHeader(
                      l10n: l10n,
                      count: connections.length,
                    ),
                    const SizedBox(height: 10),
                    if (connections.isEmpty)
                      _NoConnectionsCard(l10n: l10n)
                    else
                      _ConnectionGrid(connections: connections),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HomeHero extends StatelessWidget {
  const _HomeHero({required this.l10n});

  final dynamic l10n;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Icon(
            Icons.terminal_rounded,
            size: 28,
            color: scheme.onPrimaryContainer,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'RsTerminal',
          style: Theme.of(context).textTheme.headlineSmall
              ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.3),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.t('home_tagline'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _HomeSectionLabel extends StatelessWidget {
  const _HomeSectionLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Text(
      label,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        letterSpacing: .2,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({required this.controller, required this.l10n});

  final AppController controller;
  final dynamic l10n;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = <_QuickActionData>[
      _QuickActionData(
        icon: AppIcons.sessionsActive,
        title: l10n.t('home_local_terminal'),
        subtitle: l10n.t('home_local_terminal_desc'),
        onTap: () => controller.openLocalTerminal(),
      ),
      _QuickActionData(
        icon: AppIcons.filesActive,
        title: l10n.t('home_file_manager'),
        subtitle: l10n.t('home_file_manager_desc'),
        onTap: () => controller.openFileManager(null),
      ),
      _QuickActionData(
        icon: AppIcons.connectionsActive,
        title: l10n.t('home_new_connection'),
        subtitle: l10n.t('home_new_connection_desc'),
        onTap: () => editConnection(context, null),
      ),
      if (controller.sessions.isNotEmpty)
        _QuickActionData(
          icon: Icons.layers_outlined,
          title: l10n.t('sidebar_tab_active'),
          subtitle: l10n.t('home_active_desc'),
          onTap: () {
            final id = controller.activeSessionId;
            if (id != null) {
              Navigator.of(context).maybePop();
            }
          },
        ),
    ];
    final divider = scheme.outlineVariant.withValues(alpha: .45);
    return Material(
      key: const ValueKey('quick-start-panel'),
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.card),
        side: BorderSide(color: divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 620) {
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < items.length; i++) ...[
                    if (i > 0)
                      VerticalDivider(width: 1, thickness: 1, color: divider),
                    Expanded(child: _QuickAction(data: items[i])),
                  ],
                ],
              ),
            );
          }
          return Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: divider),
                _QuickAction(data: items[i]),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _QuickActionData {
  const _QuickActionData({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({required this.data});

  final _QuickActionData data;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 58),
      child: InkWell(
        hoverColor: scheme.onSurface.withValues(alpha: .04),
        onTap: data.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: .11),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Icon(data.icon, size: 16, color: scheme.primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      data.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      data.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.25,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.arrow_forward_rounded,
                size: 15,
                color: scheme.onSurfaceVariant.withValues(alpha: .5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SavedConnectionsHeader extends StatelessWidget {
  const _SavedConnectionsHeader({required this.l10n, required this.count});

  final dynamic l10n;
  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Text(
          l10n.t('home_saved_connections'),
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        if (count > 0) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$count',
              style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
        const Spacer(),
        TextButton.icon(
          onPressed: () => editConnection(context, null),
          icon: const Icon(Icons.add, size: 16),
          label: Text(l10n.t('new_connection')),
        ),
      ],
    );
  }
}

class _NoConnectionsCard extends StatelessWidget {
  const _NoConnectionsCard({required this.l10n});

  final dynamic l10n;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .45)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.connections, size: 24, color: scheme.onSurfaceVariant),
          const SizedBox(height: 8),
          Text(
            l10n.t('home_no_connections'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            l10n.t('home_no_connections_hint'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _ConnectionGrid extends StatelessWidget {
  const _ConnectionGrid({required this.connections});

  final List<ConnectionData> connections;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 700 ? 2 : 1;
        const spacing = 10.0;
        final tileWidth = (width - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final connection in connections.take(40))
              SizedBox(
                width: tileWidth,
                child: _ConnectionCard(connection: connection),
              ),
          ],
        );
      },
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({required this.connection, this.compact = false});

  final ConnectionData connection;
  final bool compact;

  Future<void> _connectAndClose(BuildContext context) async {
    final sessionId = await AppScope.of(context).connect(connection.id);
    if (sessionId != null && context.mounted) {
      Scaffold.maybeOf(context)?.closeDrawer();
    }
  }

  Future<void> _openFilesAndClose(BuildContext context) async {
    final sessionId = await AppScope.of(context).openFileManager(connection.id);
    if (sessionId != null && context.mounted) {
      Scaffold.maybeOf(context)?.closeDrawer();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final title = connection.displayName(l10n, controller.users);
    final scheme = Theme.of(context).colorScheme;
    final color = connectionColor(context, connection.connType);
    final radius = BorderRadius.circular(
      compact ? AppRadii.control : AppRadii.card,
    );
    List<AnchoredMenuEntry> buildEntries() => [
      AnchoredMenuItem(
        label: l10n.t('connect'),
        icon: Icons.play_arrow_rounded,
        onSelected: () async => _connectAndClose(context),
      ),
      if (connection.connType == 'local' || connection.connType == 'ssh')
        AnchoredMenuItem(
          label: l10n.t('home_file_manager'),
          icon: Icons.folder_open_outlined,
          onSelected: () async => _openFilesAndClose(context),
        ),
      AnchoredMenuItem(
        label: l10n.t('edit'),
        icon: Icons.edit_outlined,
        onSelected: () async => editConnection(context, connection),
      ),
      AnchoredMenuItem(
        label: l10n.t('favorite'),
        icon: Icons.star_outline,
        onSelected: () async => controller.toggleFavorite(connection.id),
      ),
      AnchoredMenuItem(
        label: l10n.t('delete'),
        icon: Icons.delete_outline,
        onSelected: () async {
          final ok = await confirm(
            context,
            title: l10n.t('delete'),
            message: title,
            danger: true,
            confirmLabel: l10n.t('delete'),
          );
          if (ok) {
            await controller.deleteConnection(connection.id);
          }
        },
      ),
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: compact ? 2 : 0),
      child: Material(
        color: compact ? Colors.transparent : scheme.surfaceContainerHigh,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          hoverColor: scheme.onSurface.withValues(alpha: .05),
          onTap: () => _connectAndClose(context),
          onSecondaryTapDown: (details) => unawaited(
            showAnchoredMenuActionsAt(
              context,
              globalPosition: details.globalPosition,
              menuWidth: 180,
              entries: buildEntries(),
            ),
          ),
          child: Padding(
            padding: compact
                ? const EdgeInsets.symmetric(horizontal: 4, vertical: 4)
                : const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: compact ? 24 : 34,
                  height: compact ? 24 : 34,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(
                      compact ? 6 : AppRadii.control,
                    ),
                  ),
                  child: Icon(
                    connectionIcon(connection.connType),
                    color: color,
                    size: compact ? 14 : 18,
                  ),
                ),
                SizedBox(width: compact ? 6 : 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: compact ? 12 : 13,
                              ),
                            ),
                          ),
                          if (connection.favorite)
                            Padding(
                              padding: const EdgeInsets.only(left: 3),
                              child: Icon(
                                Icons.star_rounded,
                                size: compact ? 11 : 13,
                                color: AppColors.of(context).warning,
                              ),
                            ),
                        ],
                      ),
                      Text(
                        connectionSubtitle(connection),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 10 : 11.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!compact)
                  IconButton(
                    tooltip: l10n.t('connect'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _connectAndClose(context),
                    icon: Icon(Icons.play_arrow_rounded, color: color),
                  ),
                SizedBox(
                  width: compact ? 26 : 36,
                  height: compact ? 26 : 36,
                  child: AnchoredMenuButton(
                    tooltip: l10n.t('edit'),
                    menuWidth: 180,
                    entries: buildEntries(),
                    child: Center(
                      child: Icon(
                        compact ? Icons.more_horiz : Icons.more_vert,
                        size: compact ? 16 : 18,
                      ),
                    ),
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
