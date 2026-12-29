import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_tokens.dart';
import '../../app/models.dart';
import '../../app/app_icons.dart';
import '../../rust/api/types.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/widgets.dart';
import '../connections/connection_editor.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key, this.embedded = false});

  final bool embedded;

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
    if (embedded) return _EmbeddedHome(connections: connections);
    return _WorkspaceHome(controller: controller, connections: connections);
  }
}

class _EmbeddedHome extends StatelessWidget {
  const _EmbeddedHome({required this.connections});

  final List<ConnectionData> connections;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 10),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 2, 3),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.t('home_saved_connections'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              SizedBox(
                width: 26,
                height: 26,
                child: IconButton(
                  tooltip: l10n.t('new_connection'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 26,
                    height: 26,
                  ),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(26, 26),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  onPressed: () => editConnection(context, null),
                  icon: const Icon(Icons.add, size: 16),
                ),
              ),
            ],
          ),
        ),
        if (connections.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
            child: Column(
              children: [
                Icon(
                  AppIcons.connections,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(height: 6),
                Text(
                  l10n.t('home_no_connections'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          )
        else
          for (final c in connections.take(8))
            _ConnectionCard(connection: c, compact: true),
      ],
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
    final colors = AppColors.of(context);
    final items = <_QuickActionData>[
      _QuickActionData(
        icon: AppIcons.sessionsActive,
        title: l10n.t('home_local_terminal'),
        subtitle: l10n.t('home_local_terminal_desc'),
        color: colors.success,
        onTap: () => controller.openLocalTerminal(),
      ),
      _QuickActionData(
        icon: AppIcons.filesActive,
        title: l10n.t('home_file_manager'),
        subtitle: l10n.t('home_file_manager_desc'),
        color: colors.info,
        onTap: () => controller.openFileManager(null),
      ),
      _QuickActionData(
        icon: AppIcons.connectionsActive,
        title: l10n.t('home_new_connection'),
        subtitle: l10n.t('home_new_connection_desc'),
        color: colors.accent,
        onTap: () => editConnection(context, null),
      ),
      if (controller.sessions.isNotEmpty)
        _QuickActionData(
          icon: Icons.layers_outlined,
          title: l10n.t('sidebar_tab_active'),
          subtitle: l10n.t('home_active_desc'),
          color: colors.warning,
          onTap: () {
            final id = controller.activeSessionId;
            if (id != null) {
              Navigator.of(context).maybePop();
            }
          },
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final maxColumns = width >= 780
            ? 4
            : width >= 500
            ? 2
            : 1;
        final columns = math.min(items.length, maxColumns);
        const spacing = 10.0;
        final tileWidth = (width - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final item in items)
              SizedBox(
                width: tileWidth,
                child: _QuickAction(data: item),
              ),
          ],
        );
      },
    );
  }
}

class _QuickActionData {
  const _QuickActionData({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({required this.data});

  final _QuickActionData data;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 104,
      child: Material(
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .45)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: data.onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: data.color.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(data.icon, size: 18, color: data.color),
                ),
                const Spacer(),
                Text(
                  data.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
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
    final radius = BorderRadius.circular(compact ? 8 : 12);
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
        color: scheme.surfaceContainerHigh,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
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
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 6 : 10,
              vertical: compact ? 5 : 8,
            ),
            child: Row(
              children: [
                Container(
                  width: compact ? 26 : 34,
                  height: compact ? 26 : 34,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(compact ? 7 : 9),
                  ),
                  child: Icon(
                    connectionIcon(connection.connType),
                    color: color,
                    size: compact ? 15 : 18,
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
                                fontSize: compact ? 12.5 : 13,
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
                          fontSize: compact ? 10.5 : 11.5,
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
                      child: Icon(Icons.more_vert, size: compact ? 16 : 18),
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
