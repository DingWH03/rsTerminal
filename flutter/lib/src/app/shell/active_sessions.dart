part of '../shell.dart';

class ActiveSessionsView extends StatelessWidget {
  const ActiveSessionsView({super.key, this.onSessionSelected});

  final VoidCallback? onSessionSelected;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    if (controller.sessions.isEmpty) {
      return EmptyState(
        dense: true,
        icon: Icons.layers_outlined,
        title: l10n.t('sidebar_no_sessions'),
        hint: l10n.t('open_terminal_hint'),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      itemCount: controller.sessions.length,
      separatorBuilder: (_, _) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        final s = controller.sessions[index];
        final active = s.id == controller.activeSessionId;
        final color = s.state == 'connected'
            ? const Color(0xFF3FB27F)
            : s.state == 'error' || s.state == 'lost'
            ? Theme.of(context).colorScheme.error
            : const Color(0xFFD99A2B);
        return ListTile(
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
              AnchoredMenuButton(
                tooltip: l10n.t('menu_view'),
                menuWidth: 180,
                entries: [
                  AnchoredMenuItem(
                    label: l10n.t('duplicate'),
                    icon: Icons.copy_outlined,
                    onSelected: () => controller.duplicateSession(s.id),
                  ),
                  AnchoredMenuItem(
                    label: l10n.t('reconnect'),
                    icon: Icons.refresh,
                    onSelected: () => controller.reconnect(s.id),
                  ),
                  if (controller.canCloseSession)
                    AnchoredMenuItem(
                      label: l10n.t('delete'),
                      icon: Icons.close,
                      onSelected: () => controller.closeSession(s.id),
                    ),
                ],
                child: SizedBox(
                  width: 34,
                  height: 34,
                  child: Icon(
                    Icons.more_horiz,
                    size: 18,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          onTap: () {
            onSessionSelected?.call();
            controller.focusSession(s.id);
            Scaffold.maybeOf(context)?.closeDrawer();
          },
        );
      },
    );
  }
}
