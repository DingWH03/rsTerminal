part of '../shell.dart';

class WorkspaceView extends StatelessWidget {
  const WorkspaceView({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final id = controller.activeSessionId;
    final session = controller.sessionById(id);
    if (id == null || session == null) {
      return const _EmptyPane();
    }
    if (session.kind == 'files') {
      return FilesPage(key: ValueKey('files:$id'), sessionId: id);
    }
    return TerminalPage(key: ValueKey('terminal:$id'), sessionId: id);
  }
}

class _EmptyPane extends StatelessWidget {
  const _EmptyPane();

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    return EmptyState(
      icon: Icons.layers_outlined,
      title: l10n.t('empty_pane'),
      hint: l10n.t('open_terminal_hint'),
      action: FilledButton.icon(
        onPressed: () => editConnection(context, null),
        icon: const Icon(Icons.add),
        label: Text(l10n.t('new_connection')),
      ),
    );
  }
}
