import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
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
    final scheme = Theme.of(context).colorScheme;

    final quick = Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        _QuickAction(
          icon: Icons.terminal_outlined,
          title: l10n.t('home_local_terminal'),
          color: const Color(0xFF3FB27F),
          onTap: () => controller.openLocalTerminal(),
        ),
        _QuickAction(
          icon: Icons.folder_open_outlined,
          title: l10n.t('home_file_manager'),
          color: const Color(0xFF3B8EEA),
          onTap: () => controller.openFileManager(null),
        ),
        _QuickAction(
          icon: Icons.add_link,
          title: l10n.t('home_new_connection'),
          color: const Color(0xFF8E7CF3),
          onTap: () => editConnection(context, null),
        ),
        if (controller.sessions.isNotEmpty)
          _QuickAction(
            icon: Icons.layers_outlined,
            title: l10n.t('sidebar_tab_active'),
            color: const Color(0xFFD99A2B),
            onTap: () {
              final id = controller.activeSessionId;
              if (id != null) {
                Navigator.of(context).maybePop();
              }
            },
          ),
      ],
    );

    final connections = [...controller.connections]
      ..sort((a, b) {
        final fav = b.favorite.toString().compareTo(a.favorite.toString());
        if (fav != 0) return fav;
        final last = (b.lastConnected ?? '').compareTo(a.lastConnected ?? '');
        if (last != 0) return last;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    if (embedded) {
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
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Text(
                l10n.t('home_no_connections'),
                style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            )
          else
            for (final c in connections.take(8))
              _ConnectionCard(connection: c, compact: true),
        ],
      );
    }

    final list = connections.isEmpty
        ? EmptyState(
            icon: Icons.cable_outlined,
            title: l10n.t('home_no_connections'),
            hint: l10n.t('open_terminal_hint'),
            action: FilledButton.icon(
              onPressed: () => editConnection(context, null),
              icon: const Icon(Icons.add),
              label: Text(l10n.t('new_connection')),
            ),
          )
        : Column(
            children: [
              for (final c in connections.take(40))
                _ConnectionCard(connection: c),
            ],
          );

    final body = ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              colors: [
                scheme.primaryContainer.withValues(alpha: .7),
                scheme.tertiaryContainer.withValues(alpha: .45),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.terminal_rounded,
                size: 44,
                color: scheme.onPrimaryContainer,
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'RsTerminal',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: scheme.onPrimaryContainer,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.t('about_placeholder'),
                      style: TextStyle(color: scheme.onPrimaryContainer),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SectionCard(title: l10n.t('new_connection'), child: quick),
        const SizedBox(height: 12),
        SectionCard(
          title: l10n.t('home_saved_connections'),
          trailing: TextButton.icon(
            onPressed: () => editConnection(context, null),
            icon: const Icon(Icons.add, size: 16),
            label: Text(l10n.t('new_connection')),
          ),
          child: list,
        ),
      ],
    );

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: body,
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.title,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withValues(alpha: .1),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          width: 170,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
          child: Row(
            children: [
              Icon(icon, color: color, size: 17),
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
            ],
          ),
        ),
      ),
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({required this.connection, this.compact = false});

  final dynamic connection;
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
    final scheme = Theme.of(context).colorScheme;
    final color = connectionColor(context, connection.connType);
    final radius = BorderRadius.circular(compact ? 8 : 12);
    return Padding(
      padding: EdgeInsets.only(bottom: compact ? 2 : 5),
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _connectAndClose(context),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 6 : 9,
              vertical: compact ? 5 : 6,
            ),
            child: Row(
              children: [
                Container(
                  width: compact ? 26 : 30,
                  height: compact ? 26 : 30,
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
                SizedBox(width: compact ? 6 : 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              connection.name,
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
                                Icons.star,
                                size: compact ? 11 : 13,
                                color: const Color(0xFFD99A2B),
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
                    onPressed: () => _connectAndClose(context),
                    icon: Icon(Icons.play_arrow_rounded, color: color),
                  ),
                SizedBox(
                  width: compact ? 26 : 40,
                  height: compact ? 26 : 40,
                  child: AnchoredMenuButton(
                    tooltip: l10n.t('edit'),
                    menuWidth: 180,
                    entries: [
                      AnchoredMenuItem(
                        label: l10n.t('connect'),
                        icon: Icons.play_arrow_rounded,
                        onSelected: () async => _connectAndClose(context),
                      ),
                      if (connection.connType == 'local' ||
                          connection.connType == 'ssh')
                        AnchoredMenuItem(
                          label: l10n.t('home_file_manager'),
                          icon: Icons.folder_open_outlined,
                          onSelected: () async => _openFilesAndClose(context),
                        ),
                      AnchoredMenuItem(
                        label: l10n.t('edit'),
                        icon: Icons.edit_outlined,
                        onSelected: () async =>
                            editConnection(context, connection),
                      ),
                      AnchoredMenuItem(
                        label: l10n.t('favorite'),
                        icon: Icons.star_outline,
                        onSelected: () async =>
                            controller.toggleFavorite(connection.id),
                      ),
                      AnchoredMenuItem(
                        label: l10n.t('delete'),
                        icon: Icons.delete_outline,
                        onSelected: () async {
                          final ok = await confirm(
                            context,
                            title: l10n.t('delete'),
                            message: connection.name,
                            danger: true,
                            confirmLabel: l10n.t('delete'),
                          );
                          if (ok) {
                            await controller.deleteConnection(connection.id);
                          }
                        },
                      ),
                    ],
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
