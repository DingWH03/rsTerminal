import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_tokens.dart';
import '../../app/app_icons.dart';
import '../../app/models.dart';
import '../../rust/api/types.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/widgets.dart';

Future<void> editCommand(BuildContext context, CommandData? existing) async {
  final controller = AppScope.of(context);
  await showDialog<void>(
    context: context,
    builder: (context) =>
        _CommandEditor(controller: controller, existing: existing),
  );
}

class CommandsView extends StatelessWidget {
  const CommandsView({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final commands = [...controller.commands]
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final installCommand = controller.activeKeyInstallCommand;
    final itemCount = commands.length + (installCommand == null ? 0 : 1);
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 4, 4, 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.t('sidebar_tab_commands'),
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
                  tooltip: l10n.t('cmd_manage_new'),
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
                  onPressed: () => editCommand(context, null),
                  icon: const Icon(Icons.add, size: 16),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: itemCount == 0
              ? EmptyState(
                  dense: true,
                  icon: AppIcons.commands,
                  title: l10n.t('cmd_empty'),
                  action: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => editCommand(context, null),
                    icon: const Icon(Icons.add, size: 15),
                    label: Text(
                      l10n.t('cmd_manage_new'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(6, 2, 6, 8),
                  itemCount: itemCount,
                  itemBuilder: (context, index) {
                    if (index >= commands.length) {
                      return _InstallKeyCommandTile(
                        command: installCommand!,
                        onTap: () async {
                          await controller.runActiveKeyInstallCommand();
                          if (context.mounted) {
                            Scaffold.maybeOf(context)?.closeDrawer();
                          }
                        },
                      );
                    }
                    final cmd = commands[index];
                    List<AnchoredMenuEntry> buildEntries() => [
                      AnchoredMenuItem(
                        label: l10n.t('edit'),
                        icon: Icons.edit_outlined,
                        onSelected: () async => editCommand(context, cmd),
                      ),
                      AnchoredMenuItem(
                        label: l10n.t('delete'),
                        icon: Icons.delete_outline,
                        onSelected: () async {
                          final ok = await confirm(
                            context,
                            title: l10n.t('delete'),
                            message: cmd.name,
                            danger: true,
                            confirmLabel: l10n.t('delete'),
                          );
                          if (ok) {
                            await controller.deleteCommand(cmd.id);
                          }
                        },
                      ),
                    ];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Material(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(8),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () async {
                            await controller.runCommand(cmd);
                            if (context.mounted) {
                              Scaffold.maybeOf(context)?.closeDrawer();
                            }
                          },
                          onSecondaryTapDown: (details) => unawaited(
                            showAnchoredMenuActionsAt(
                              context,
                              globalPosition: details.globalPosition,
                              menuWidth: 170,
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
                                Icon(
                                  AppIcons.commandsActive,
                                  color: AppColors.of(context).warning,
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        cmd.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                      Text(
                                        cmd.autoExecute
                                            ? '↵ ${cmd.command}'
                                            : cmd.command,
                                        maxLines: 2,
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
                                    menuWidth: 170,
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
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _InstallKeyCommandTile extends StatelessWidget {
  const _InstallKeyCommandTile({required this.command, required this.onTap});

  final String command;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppScope.l10n(context);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Tooltip(
        message: command,
        child: Material(
          color: scheme.primaryContainer.withValues(alpha: .55),
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              child: Row(
                children: [
                  Icon(Icons.key_outlined, color: scheme.primary, size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          l10n.t('cmd_install_key'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 12.5,
                          ),
                        ),
                        Text(
                          l10n.t('cmd_install_key_hint'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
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

class _CommandEditor extends StatefulWidget {
  const _CommandEditor({required this.controller, required this.existing});

  final AppController controller;
  final CommandData? existing;

  @override
  State<_CommandEditor> createState() => _CommandEditorState();
}

class _CommandEditorState extends State<_CommandEditor> {
  late final TextEditingController _name;
  late final TextEditingController _command;
  bool _auto = false;

  @override
  void initState() {
    super.initState();
    final c = widget.existing;
    _name = TextEditingController(text: c?.name ?? '');
    _command = TextEditingController(text: c?.command ?? '');
    _auto = c?.autoExecute ?? false;
  }

  @override
  void dispose() {
    _name.dispose();
    _command.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final title = widget.existing == null
        ? l10n.t('cmd_dialog_new_title')
        : l10n.t('cmd_dialog_edit_title');
    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LabeledField(
              label: l10n.t('cmd_dialog_name'),
              child: TextField(controller: _name, autofocus: true),
            ),
            LabeledField(
              label: l10n.t('cmd_dialog_command'),
              child: TextField(
                controller: _command,
                minLines: 3,
                maxLines: 6,
                style: const TextStyle(
                  fontFamily: 'RsTerminalMono',
                  fontSize: 13,
                ),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _auto,
              onChanged: (v) => setState(() => _auto = v),
              title: Text(l10n.t('cmd_dialog_auto_execute')),
              subtitle: Text(
                l10n.t('cmd_dialog_auto_execute_hint'),
                style: const TextStyle(fontSize: 11),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          onPressed: () async {
            if (_name.text.trim().isEmpty || _command.text.trim().isEmpty) {
              return;
            }
            final data = (widget.existing ?? newCommand()).copyWith(
              name: _name.text.trim(),
              command: _command.text,
              autoExecute: _auto,
            );
            final ok = await widget.controller.saveCommand(data);
            if (ok && context.mounted) Navigator.of(context).pop();
          },
          child: Text(l10n.t('save')),
        ),
      ],
    );
  }
}
