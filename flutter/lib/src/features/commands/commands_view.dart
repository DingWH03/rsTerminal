import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/models.dart';
import '../../rust/api/types.dart';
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
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.t('sidebar_tab_commands'),
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: l10n.t('cmd_manage_new'),
                onPressed: () => editCommand(context, null),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: commands.isEmpty
              ? EmptyState(
                  icon: Icons.bolt_outlined,
                  title: l10n.t('cmd_empty'),
                  action: FilledButton.icon(
                    onPressed: () => editCommand(context, null),
                    icon: const Icon(Icons.add),
                    label: Text(l10n.t('cmd_manage_new')),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(8),
                  itemCount: commands.length,
                  itemBuilder: (context, index) {
                    final cmd = commands[index];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 6),
                      child: ListTile(
                        leading: const Icon(
                          Icons.bolt,
                          color: Color(0xFFD99A2B),
                        ),
                        title: Text(
                          cmd.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          cmd.autoExecute ? '↵ ${cmd.command}' : cmd.command,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        trailing: PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert, size: 18),
                          onSelected: (v) async {
                            if (v == 'edit') {
                              await editCommand(context, cmd);
                            } else if (v == 'delete') {
                              final ok = await confirm(
                                context,
                                title: l10n.t('delete'),
                                message: cmd.name,
                                danger: true,
                                confirmLabel: l10n.t('delete'),
                              );
                              if (ok) await controller.deleteCommand(cmd.id);
                            }
                          },
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: 'edit',
                              child: Text(l10n.t('edit')),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(l10n.t('delete')),
                            ),
                          ],
                        ),
                        onTap: () async {
                          await controller.runCommand(cmd);
                          if (context.mounted) {
                            Scaffold.maybeOf(context)?.closeDrawer();
                          }
                        },
                      ),
                    );
                  },
                ),
        ),
      ],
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
