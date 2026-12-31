part of '../shell.dart';

/// Starts an immediate vertical reorder drag on desktop or a delayed one in
/// touch mode so a swipe still scrolls the active-session list.
class _ActiveSessionDragStartListener extends ReorderableDragStartListener {
  const _ActiveSessionDragStartListener({
    super.key,
    required super.child,
    required super.index,
    required this.delayed,
  });

  final bool delayed;

  @override
  MultiDragGestureRecognizer createRecognizer() {
    return delayed
        ? DelayedMultiDragGestureRecognizer(debugOwner: this)
        : VerticalMultiDragGestureRecognizer(debugOwner: this);
  }
}

List<AnchoredMenuEntry> _activeSessionMenuEntries(
  AppController controller,
  SessionInfo session,
  List<SessionInfo> sessions, {
  bool includeCloseActions = true,
}) {
  final index = sessions.indexWhere((s) => s.id == session.id);
  final at = index < 0 ? 0 : index;
  final above = sessions.sublist(0, at);
  final below = sessions.sublist((at + 1).clamp(0, sessions.length));
  final others = sessions
      .where((s) => s.id != session.id)
      .toList(growable: false);
  List<String> ids(Iterable<SessionInfo> items) =>
      items.map((s) => s.id).toList(growable: false);
  return [
    AnchoredMenuItem(
      label: controller.l10n.t('duplicate'),
      icon: Icons.copy_outlined,
      onSelected: () => controller.duplicateSession(session.id),
    ),
    if (includeCloseActions) ...[
      const AnchoredMenuDivider(),
      AnchoredMenuItem(
        label: controller.l10n.t('close_others'),
        icon: Icons.close,
        enabled: others.isNotEmpty,
        onSelected: () => unawaited(controller.closeSessions(ids(others))),
      ),
      AnchoredMenuItem(
        label: controller.l10n.t('close_above'),
        icon: Icons.vertical_align_top,
        enabled: above.isNotEmpty,
        onSelected: () => unawaited(controller.closeSessions(ids(above))),
      ),
      AnchoredMenuItem(
        label: controller.l10n.t('close_below'),
        icon: Icons.vertical_align_bottom,
        enabled: below.isNotEmpty,
        onSelected: () => unawaited(controller.closeSessions(ids(below))),
      ),
      AnchoredMenuItem(
        label: controller.l10n.t('close_all'),
        icon: Icons.clear_all,
        enabled: sessions.isNotEmpty,
        onSelected: () => unawaited(controller.closeSessions(ids(sessions))),
      ),
    ],
  ];
}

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
        icon: AppIcons.sessions,
        title: l10n.t('sidebar_no_sessions'),
        hint: l10n.t('open_terminal_hint'),
      );
    }
    final touchMode = appIsAndroid || controller.prefs.inputMode == 'touch';
    return ReorderableListView.builder(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      buildDefaultDragHandles: false,
      itemCount: controller.sessions.length,
      onReorderItem: (oldIndex, newIndex) {
        final list = controller.sessions;
        if (oldIndex < 0 || oldIndex >= list.length) return;
        unawaited(controller.reorderSession(list[oldIndex].id, newIndex));
      },
      proxyDecorator: (child, index, animation) => AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          final t = Curves.easeOut.transform(animation.value);
          return Material(
            color: Colors.transparent,
            elevation: 6 * t,
            shadowColor: Colors.black.withValues(alpha: .28),
            borderRadius: BorderRadius.circular(AppRadii.control),
            child: Transform.scale(scale: 1 + .015 * t, child: child),
          );
        },
      ),
      itemBuilder: (context, index) {
        final s = controller.sessions[index];
        final active = s.id == controller.activeSessionId;
        final scheme = Theme.of(context).colorScheme;
        final stateDisconnected =
            s.state == 'error' || s.state == 'lost' || s.state == 'closed';
        final colors = AppColors.of(context);
        final color = s.state == 'connected'
            ? colors.success
            : stateDisconnected
            ? scheme.error
            : colors.warning;
        final subtitle = s.state == 'connected'
            ? s.sessionSubtitle()
            : l10n.t(s.state == 'connecting' ? 'connecting' : 'disconnected');
        void showRowMenu(Offset position) {
          unawaited(
            showAnchoredMenuActionsAt(
              context,
              globalPosition: position,
              menuWidth: 170,
              entries: _activeSessionMenuEntries(
                controller,
                s,
                controller.sessions,
              ),
            ),
          );
        }

        return _ActiveSessionDragStartListener(
          key: ValueKey('active-session-${s.id}'),
          index: index,
          delayed: touchMode,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Material(
              color: active
                  ? scheme.secondaryContainer.withValues(alpha: .55)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadii.control),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadii.control),
                hoverColor: scheme.onSurface.withValues(alpha: .05),
                onTap: () {
                  onSessionSelected?.call();
                  controller.focusSession(s.id);
                  Scaffold.maybeOf(context)?.closeDrawer();
                },
                onSecondaryTapDown: (details) =>
                    showRowMenu(details.globalPosition),
                child: SizedBox(
                  height: 38,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 1, right: 2),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 24,
                          height: 24,
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 24,
                              height: 24,
                            ),
                            tooltip: l10n.t('close'),
                            onPressed: () =>
                                unawaited(controller.closeSession(s.id)),
                            icon: Icon(
                              Icons.close,
                              size: 14,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Icon(
                              s.kind == 'files'
                                  ? Icons.folder_outlined
                                  : connectionIcon(s.connType),
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                            Positioned(
                              right: -1,
                              bottom: -1,
                              child: Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: color,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: active
                                        ? scheme.secondaryContainer
                                        : scheme.surface,
                                    width: 1.3,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.displayNumberedIdentity(l10n),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  height: 1.15,
                                ),
                              ),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: stateDisconnected
                                      ? scheme.error
                                      : scheme.onSurfaceVariant,
                                  fontWeight: stateDisconnected
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                  height: 1.15,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (s.unread > 0)
                          Container(
                            margin: const EdgeInsets.only(left: 4),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primary,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${s.unread}',
                              style: TextStyle(
                                fontSize: 9,
                                color: scheme.onPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        AnchoredMenuButton(
                          tooltip: l10n.t('menu_view'),
                          menuWidth: 170,
                          entries: _activeSessionMenuEntries(
                            controller,
                            s,
                            controller.sessions,
                          ),
                          child: SizedBox(
                            width: 26,
                            height: 26,
                            child: Icon(
                              Icons.more_horiz,
                              size: 16,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
