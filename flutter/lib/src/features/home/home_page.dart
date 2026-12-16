import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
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
              for (final c in connections.take(embedded ? 8 : 40))
                _ConnectionCard(connection: c),
            ],
          );

    final body = ListView(
      padding: EdgeInsets.fromLTRB(
        embedded ? 8 : 16,
        embedded ? 6 : 10,
        embedded ? 8 : 16,
        16,
      ),
      children: [
        if (!embedded)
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
                        'rsTerminal',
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
        if (!embedded) ...[
          const SizedBox(height: 12),
          SectionCard(title: l10n.t('new_connection'), child: quick),
          const SizedBox(height: 12),
        ],
        SectionCard(
          title: l10n.t('home_saved_connections'),
          trailing: embedded
              ? null
              : TextButton.icon(
                  onPressed: () => editConnection(context, null),
                  icon: const Icon(Icons.add, size: 16),
                  label: Text(l10n.t('new_connection')),
                ),
          child: list,
        ),
      ],
    );

    if (embedded) return body;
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
  const _ConnectionCard({required this.connection});

  final dynamic connection;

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
    final color = connectionColor(context, connection.connType);
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _connectAndClose(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(
                    connectionIcon(connection.connType),
                    color: color,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              connection.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          if (connection.favorite)
                            const Padding(
                              padding: EdgeInsets.only(left: 4),
                              child: Icon(
                                Icons.star,
                                size: 13,
                                color: Color(0xFFD99A2B),
                              ),
                            ),
                        ],
                      ),
                      Text(
                        connectionSubtitle(connection),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: l10n.t('connect'),
                  onPressed: () => _connectAndClose(context),
                  icon: Icon(Icons.play_arrow_rounded, color: color),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert, size: 18),
                  onSelected: (v) async {
                    switch (v) {
                      case 'connect':
                        await _connectAndClose(context);
                      case 'files':
                        await _openFilesAndClose(context);
                      case 'edit':
                        await editConnection(context, connection);
                      case 'favorite':
                        await controller.toggleFavorite(connection.id);
                      case 'delete':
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
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'connect',
                      child: Text(l10n.t('connect')),
                    ),
                    if (connection.connType == 'local' ||
                        connection.connType == 'ssh')
                      PopupMenuItem(
                        value: 'files',
                        child: Text(l10n.t('home_file_manager')),
                      ),
                    PopupMenuItem(value: 'edit', child: Text(l10n.t('edit'))),
                    PopupMenuItem(
                      value: 'favorite',
                      child: Text(
                        connection.favorite ? l10n.t('delete') : l10n.t('add'),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Text(l10n.t('delete')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
