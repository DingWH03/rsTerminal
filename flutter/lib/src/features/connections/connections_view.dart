import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_tokens.dart';
import '../../app/app_icons.dart';
import '../../shared/anchored_menu.dart';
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

  Future<void> _importSshConfig(BuildContext context) async {
    final controller = AppScope.of(context);
    final ok = await controller.importSshConfig();
    if (!context.mounted) return;
    final message = ok
        ? controller.l10n.t('ssh_config_imported')
        : controller.lastError ?? controller.l10n.t('save_failed');
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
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
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: TextField(
                    style: const TextStyle(fontSize: 12.5),
                    decoration: InputDecoration(
                      hintText: l10n.t('search'),
                      hintStyle: const TextStyle(fontSize: 12),
                      prefixIcon: const Icon(Icons.search, size: 15),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 6,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(
                          color: scheme.primary,
                          width: 1.2,
                        ),
                      ),
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 30,
                height: 30,
                child: IconButton(
                  tooltip: l10n.t('ssh_config_import_tooltip'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(30, 30),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () => _importSshConfig(context),
                  icon: const Icon(Icons.file_download_outlined, size: 17),
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 30,
                height: 30,
                child: IconButton(
                  tooltip: l10n.t('new_connection'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(30, 30),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    backgroundColor: scheme.surfaceContainerHighest.withValues(
                      alpha: .45,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () => editConnection(context, null),
                  icon: const Icon(Icons.add, size: 17),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final type in types)
                  _FilterPill(
                    label: type == null
                        ? l10n.t('filter_all')
                        : switch (type) {
                            'local' => l10n.t('filter_local'),
                            'ssh' => l10n.t('filter_ssh'),
                            'serial' => l10n.t('filter_serial'),
                            _ => l10n.t('filter_ble'),
                          },
                    selected: _filter == type,
                    onTap: () => setState(() => _filter = type),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? EmptyState(
                  dense: true,
                  icon: AppIcons.connections,
                  title: l10n.t('home_no_connections'),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(6, 2, 6, 8),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 2),
                  itemBuilder: (context, index) {
                    final c = filtered[index];
                    final color = connectionColor(context, c.connType);
                    List<AnchoredMenuEntry> buildEntries() => [
                      AnchoredMenuItem(
                        label: l10n.t('connect'),
                        icon: Icons.play_arrow_rounded,
                        onSelected: () async => _connectAndClose(context, c.id),
                      ),
                      if (c.connType == 'local' || c.connType == 'ssh')
                        AnchoredMenuItem(
                          label: l10n.t('home_file_manager'),
                          icon: Icons.folder_open_outlined,
                          onSelected: () async =>
                              _openFilesAndClose(context, c.id),
                        ),
                      AnchoredMenuItem(
                        label: l10n.t('edit'),
                        icon: Icons.edit_outlined,
                        onSelected: () async => editConnection(context, c),
                      ),
                      AnchoredMenuItem(
                        label: l10n.t('favorite'),
                        icon: Icons.star_outline,
                        onSelected: () async => controller.toggleFavorite(c.id),
                      ),
                      AnchoredMenuItem(
                        label: l10n.t('delete'),
                        icon: Icons.delete_outline,
                        onSelected: () async {
                          final ok = await confirm(
                            context,
                            title: l10n.t('delete'),
                            message: c.name,
                            danger: true,
                            confirmLabel: l10n.t('delete'),
                          );
                          if (ok) {
                            await controller.deleteConnection(c.id);
                          }
                        },
                      ),
                    ];
                    return Material(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(8),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _connectAndClose(context, c.id),
                        onSecondaryTapDown: (details) => unawaited(
                          showAnchoredMenuActionsAt(
                            context,
                            globalPosition: details.globalPosition,
                            menuWidth: 180,
                            entries: buildEntries(),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 5,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 26,
                                height: 26,
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: .14),
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Icon(
                                  connectionIcon(c.connType),
                                  color: color,
                                  size: 15,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            c.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 12.5,
                                            ),
                                          ),
                                        ),
                                        if (c.favorite)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              left: 3,
                                            ),
                                            child: Icon(
                                              Icons.star_rounded,
                                              size: 11,
                                              color: AppColors.of(context)
                                                  .warning,
                                            ),
                                          ),
                                      ],
                                    ),
                                    Text(
                                      connectionSubtitle(c),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(
                                width: 28,
                                height: 28,
                                child: AnchoredMenuButton(
                                  tooltip: l10n.t('edit'),
                                  menuWidth: 180,
                                  entries: buildEntries(),
                                  child: const Center(
                                    child: Icon(Icons.more_vert, size: 16),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.secondaryContainer
          : scheme.surfaceContainerHigh.withValues(alpha: .7),
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected
                  ? scheme.onSecondaryContainer
                  : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
