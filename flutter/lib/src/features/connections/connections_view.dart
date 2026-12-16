import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../shared/widgets.dart';
import 'connection_editor.dart';

class ConnectionsView extends StatefulWidget {
  const ConnectionsView({super.key});

  @override
  State<ConnectionsView> createState() => _ConnectionsViewState();
}

class _ConnectionsViewState extends State<ConnectionsView> {
  String _query = '';
  String? _filter;

  Future<void> _connectAndClose(BuildContext context, String id) async {
    final sessionId = await AppScope.of(context).connect(id);
    if (sessionId != null && context.mounted) {
      Scaffold.maybeOf(context)?.closeDrawer();
    }
  }

  Future<void> _openFilesAndClose(BuildContext context, String id) async {
    final sessionId = await AppScope.of(context).openFileManager(id);
    if (sessionId != null && context.mounted) {
      Scaffold.maybeOf(context)?.closeDrawer();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final types = <String?>[null, 'local', 'ssh', 'serial', 'ble'];
    final filtered =
        controller.connections.where((c) {
          if (_filter != null && c.connType != _filter) return false;
          if (_query.trim().isEmpty) return true;
          final q = _query.toLowerCase();
          return c.name.toLowerCase().contains(q) ||
              (c.sshHost ?? '').toLowerCase().contains(q) ||
              (c.serialPort ?? '').toLowerCase().contains(q) ||
              (c.bleDevice ?? '').toLowerCase().contains(q);
        }).toList()..sort((a, b) {
          final fav = b.favorite.toString().compareTo(a.favorite.toString());
          if (fav != 0) return fav;
          final last = (b.lastConnected ?? '').compareTo(a.lastConnected ?? '');
          if (last != 0) return last;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: InputDecoration(
                    hintText: l10n.t('search'),
                    prefixIcon: const Icon(Icons.search, size: 18),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: l10n.t('new_connection'),
                onPressed: () => editConnection(context, null),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              for (final type in types)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    selected: _filter == type,
                    label: Text(
                      type == null
                          ? l10n.t('filter_all')
                          : switch (type) {
                              'local' => l10n.t('filter_local'),
                              'ssh' => l10n.t('filter_ssh'),
                              'serial' => l10n.t('filter_serial'),
                              _ => l10n.t('filter_ble'),
                            },
                    ),
                    onSelected: (_) => setState(() => _filter = type),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        const Divider(height: 1),
        Expanded(
          child: filtered.isEmpty
              ? EmptyState(
                  icon: Icons.cable_outlined,
                  title: l10n.t('home_no_connections'),
                  action: FilledButton.icon(
                    onPressed: () => editConnection(context, null),
                    icon: const Icon(Icons.add),
                    label: Text(l10n.t('new_connection')),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(8),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final c = filtered[index];
                    final color = connectionColor(context, c.connType);
                    return Card(
                      margin: const EdgeInsets.only(bottom: 6),
                      child: ListTile(
                        leading: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: .14),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(
                            connectionIcon(c.connType),
                            color: color,
                            size: 18,
                          ),
                        ),
                        title: Row(
                          children: [
                            Flexible(
                              child: Text(
                                c.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            if (c.favorite)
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
                        subtitle: Text(
                          connectionSubtitle(c),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        trailing: PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert, size: 18),
                          onSelected: (v) async {
                            switch (v) {
                              case 'connect':
                                await _connectAndClose(context, c.id);
                              case 'files':
                                await _openFilesAndClose(context, c.id);
                              case 'edit':
                                await editConnection(context, c);
                              case 'favorite':
                                await controller.toggleFavorite(c.id);
                              case 'delete':
                                final ok = await confirm(
                                  context,
                                  title: l10n.t('delete'),
                                  message: c.name,
                                  danger: true,
                                  confirmLabel: l10n.t('delete'),
                                );
                                if (ok) await controller.deleteConnection(c.id);
                            }
                          },
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: 'connect',
                              child: Text(l10n.t('connect')),
                            ),
                            if (c.connType == 'local' || c.connType == 'ssh')
                              PopupMenuItem(
                                value: 'files',
                                child: Text(l10n.t('home_file_manager')),
                              ),
                            PopupMenuItem(
                              value: 'edit',
                              child: Text(l10n.t('edit')),
                            ),
                            PopupMenuItem(
                              value: 'favorite',
                              child: Text(l10n.t('favorite')),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(l10n.t('delete')),
                            ),
                          ],
                        ),
                        onTap: () => _connectAndClose(context, c.id),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
