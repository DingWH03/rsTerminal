part of '../shell.dart';

class ActiveSessionsView extends StatelessWidget {
  const ActiveSessionsView({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    if (controller.sessions.isEmpty) {
      return EmptyState(
        icon: Icons.layers_outlined,
        title: l10n.t('sidebar_no_sessions'),
        hint: l10n.t('open_terminal_hint'),
        action: FilledButton.icon(
          onPressed: () => editConnection(context, null),
          icon: const Icon(Icons.add),
          label: Text(l10n.t('new_connection')),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(6),
      itemCount: controller.sessions.length,
      separatorBuilder: (_, _) => const SizedBox(height: 4),
      itemBuilder: (context, index) {
        final s = controller.sessions[index];
        final active = s.id == controller.activeSessionId;
        final color = s.state == 'connected'
            ? const Color(0xFF3FB27F)
            : s.state == 'error' || s.state == 'lost'
            ? Theme.of(context).colorScheme.error
            : const Color(0xFFD99A2B);
        return Draggable<String>(
          data: s.id,
          affinity: Axis.horizontal,
          rootOverlay: true,
          feedback: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(s.label),
            ),
          ),
          child: ListTile(
            selected: active,
            leading: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  s.kind == 'files'
                      ? Icons.folder_outlined
                      : connectionIcon(s.connType),
                ),
                Positioned(
                  right: -1,
                  bottom: -1,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Theme.of(context).colorScheme.surface,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            title: Text(s.label, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              s.state == 'connected'
                  ? (s.cwd ?? s.connType)
                  : l10n.t(
                      s.state == 'connecting'
                          ? 'connecting'
                          : s.state == 'lost' || s.state == 'error'
                          ? 'disconnected'
                          : 'disconnected',
                    ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (s.unread > 0) Badge(label: Text('${s.unread}')),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_horiz, size: 18),
                  onSelected: (v) async {
                    switch (v) {
                      case 'duplicate':
                        await controller.duplicateSession(s.id);
                      case 'reconnect':
                        await controller.reconnect(s.id);
                      case 'close':
                        await controller.closeSession(s.id);
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'duplicate',
                      child: Text(l10n.t('duplicate')),
                    ),
                    PopupMenuItem(
                      value: 'reconnect',
                      child: Text(l10n.t('reconnect')),
                    ),
                    PopupMenuItem(
                      value: 'close',
                      child: Text(l10n.t('delete')),
                    ),
                  ],
                ),
              ],
            ),
            onTap: () {
              controller.focusSession(s.id);
              Scaffold.maybeOf(context)?.closeDrawer();
            },
          ),
        );
      },
    );
  }
}
