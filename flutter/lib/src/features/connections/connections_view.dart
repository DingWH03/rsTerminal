import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_icons.dart';
import '../../app/models.dart';
import '../../app/app_tokens.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/ui.dart';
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
    showAppToast(
      context,
      message,
      kind: ok ? AppToastKind.success : AppToastKind.error,
    );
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
          return c
                  .displayName(l10n, controller.users)
                  .toLowerCase()
                  .contains(q) ||
              (c.sshHost ?? '').toLowerCase().contains(q) ||
              (c.serialPort ?? '').toLowerCase().contains(q) ||
              (c.bleDevice ?? '').toLowerCase().contains(q);
        }).toList()..sort((a, b) {
          final fav = b.favorite.toString().compareTo(a.favorite.toString());
          if (fav != 0) return fav;
          final last = (b.lastConnected ?? '').compareTo(a.lastConnected ?? '');
          if (last != 0) return last;
          return a
              .displayName(l10n, controller.users)
              .toLowerCase()
              .compareTo(b.displayName(l10n, controller.users).toLowerCase());
        });

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 2),
          child: Row(
            children: [
              Expanded(
                child: AppSearchField(
                  hintText: l10n.t('search'),
                  height: 30,
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              const SizedBox(width: 4),
              AppCompactIconButton(
                tooltip: l10n.t('ssh_config_import_tooltip'),
                icon: Icons.file_download_outlined,
                size: 26,
                iconSize: 15,
                onPressed: () => _importSshConfig(context),
              ),
              const SizedBox(width: 2),
              AppCompactIconButton(
                tooltip: l10n.t('new_connection'),
                icon: Icons.add,
                size: 26,
                iconSize: 15,
                filled: true,
                onPressed: () => editConnection(context, null),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 3),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final type in types)
                  AppFilterChip(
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
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final c = filtered[index];
                    final title = c.displayName(l10n, controller.users);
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
                            message: title,
                            danger: true,
                            confirmLabel: l10n.t('delete'),
                          );
                          if (ok) {
                            await controller.deleteConnection(c.id);
                          }
                        },
                      ),
                    ];
                    return AppEntityTile(
                      flat: true,
                      titleSize: 12,
                      subtitleSize: 10.5,
                      margin: const EdgeInsets.only(bottom: 2),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      onTap: () => _connectAndClose(context, c.id),
                      onSecondaryTapDown: (details) => unawaited(
                        showAnchoredMenuActionsAt(
                          context,
                          globalPosition: details.globalPosition,
                          menuWidth: 180,
                          entries: buildEntries(),
                        ),
                      ),
                      leading: AppIconBadge(
                        icon: connectionIcon(c.connType),
                        color: color,
                        size: 24,
                        iconSize: 14,
                        radius: 6,
                      ),
                      title: title,
                      subtitle: connectionSubtitle(c),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (c.favorite)
                            Padding(
                              padding: const EdgeInsets.only(right: 2),
                              child: Icon(
                                Icons.star_rounded,
                                size: 12,
                                color: AppColors.of(context).warning,
                              ),
                            ),
                          SizedBox(
                            width: 26,
                            height: 26,
                            child: AnchoredMenuButton(
                              tooltip: l10n.t('edit'),
                              menuWidth: 180,
                              entries: buildEntries(),
                              child: const Center(
                                child: Icon(Icons.more_horiz, size: 16),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
