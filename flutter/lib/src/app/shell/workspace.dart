part of '../shell.dart';

class WorkspaceView extends StatefulWidget {
  const WorkspaceView({super.key});

  @override
  State<WorkspaceView> createState() => _WorkspaceViewState();
}

class _WorkspaceViewState extends State<WorkspaceView> {
  double _ratio = .5;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final panes = controller.panes;
    final maximized = controller.maximizedPane;
    final count = panes.length;

    Widget workspace;
    if (maximized != null && maximized < count) {
      final id = panes[maximized].sessionId;
      workspace = id == null
          ? _EmptyPane(paneIndex: maximized, showHeader: true)
          : _SessionPane(
              sessionId: id,
              paneIndex: maximized,
              showHeader: true,
              maximized: true,
            );
    } else if (count > 1) {
      workspace = _buildSplit(context, controller);
    } else {
      final id = controller.activeSessionId;
      workspace = id == null
          ? _EmptyPane(paneIndex: 0, showHeader: false)
          : _SessionPane(sessionId: id, paneIndex: 0, showHeader: false);
    }

    return Column(
      children: [
        _SessionTabs(controller: controller),
        Expanded(
          child: DragTarget<String>(
            onAcceptWithDetails: (details) {
              controller.addSessionPane(details.data);
            },
            builder: (context, candidates, rejected) {
              return DecoratedBox(
                decoration: BoxDecoration(
                  border: candidates.isNotEmpty
                      ? Border.all(
                          color: Theme.of(context).colorScheme.primary,
                          width: 2,
                        )
                      : null,
                ),
                child: workspace,
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSplit(BuildContext context, AppController controller) {
    final panes = controller.panes;
    if (panes.length == 2) {
      final direction = controller.splitDirection ?? SplitDirection.horizontal;
      final children = [
        Expanded(
          flex: (_ratio * 1000).round(),
          child: _paneSlot(controller, 0, showHeader: true),
        ),
        _divider(context, direction),
        Expanded(
          flex: ((1 - _ratio) * 1000).round(),
          child: _paneSlot(controller, 1, showHeader: true),
        ),
      ];
      return direction == SplitDirection.horizontal
          ? Row(children: children)
          : Column(children: children);
    }

    // 3–4 panes: 2×2 grid, equal sizes.
    final top = [0, 1].where((i) => i < panes.length).toList();
    final bottom = [2, 3].where((i) => i < panes.length).toList();
    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              for (var i = 0; i < top.length; i++) ...[
                if (i > 0) const VerticalDivider(width: 1),
                Expanded(
                  child: _paneSlot(controller, top[i], showHeader: true),
                ),
              ],
              if (top.length < 2) const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: Row(
            children: [
              for (var i = 0; i < bottom.length; i++) ...[
                if (i > 0) const VerticalDivider(width: 1),
                Expanded(
                  child: _paneSlot(controller, bottom[i], showHeader: true),
                ),
              ],
              if (bottom.length < 2) const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _paneSlot(
    AppController controller,
    int index, {
    required bool showHeader,
  }) {
    final id = controller.panes[index].sessionId;
    if (id == null) {
      return _EmptyPane(paneIndex: index, showHeader: showHeader);
    }
    return _SessionPane(
      sessionId: id,
      paneIndex: index,
      showHeader: showHeader,
    );
  }

  Widget _divider(BuildContext context, SplitDirection direction) {
    final horizontal = direction == SplitDirection.horizontal;
    return MouseRegion(
      cursor: horizontal
          ? SystemMouseCursors.resizeColumn
          : SystemMouseCursors.resizeRow,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (details) {
          final size = MediaQuery.sizeOf(context);
          setState(() {
            final delta = horizontal
                ? details.delta.dx / size.width
                : details.delta.dy / size.height;
            _ratio = (_ratio + delta).clamp(.2, .8);
          });
        },
        child: Container(
          width: horizontal ? 6 : double.infinity,
          height: horizontal ? double.infinity : 6,
          color: Theme.of(context).dividerColor,
        ),
      ),
    );
  }
}

class _EmptyPane extends StatelessWidget {
  const _EmptyPane({required this.paneIndex, required this.showHeader});

  final int paneIndex;
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    return GestureDetector(
      onTap: () => controller.selectPane(paneIndex),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(
            color: controller.paneColor(paneIndex).withValues(alpha: .4),
          ),
        ),
        child: Column(
          children: [
            if (showHeader)
              _PaneHeader(
                paneIndex: paneIndex,
                title: l10n.t('empty_pane'),
                color: controller.paneColor(paneIndex),
                empty: true,
              ),
            Expanded(
              child: EmptyState(
                icon: Icons.layers_outlined,
                title: l10n.t('empty_pane'),
                hint: l10n.t('open_terminal_hint'),
                action: FilledButton.icon(
                  onPressed: () => editConnection(context, null),
                  icon: const Icon(Icons.add),
                  label: Text(l10n.t('new_connection')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PaneHeader extends StatelessWidget {
  const _PaneHeader({
    required this.paneIndex,
    required this.title,
    required this.color,
    this.icon = Icons.terminal,
    this.empty = false,
    this.maximized = false,
    this.onClose,
  });

  final int paneIndex;
  final String title;
  final Color color;
  final IconData icon;
  final bool empty;
  final bool maximized;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: color),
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
          if (!empty)
            IconButton(
              tooltip: maximized
                  ? l10n.t('exit_fullscreen')
                  : l10n.t('fullscreen'),
              onPressed: () => controller.toggleMaximizePane(paneIndex),
              icon: Icon(
                maximized ? Icons.fullscreen_exit : Icons.fullscreen,
                size: 16,
              ),
            ),
          IconButton(
            tooltip: l10n.t('minimize_pane'),
            onPressed: () {
              controller.selectPane(paneIndex);
              controller.closeActivePane();
            },
            icon: const Icon(Icons.remove, size: 16),
          ),
          if (onClose != null)
            IconButton(
              tooltip: l10n.t('close_session'),
              onPressed: onClose,
              icon: Icon(
                Icons.close,
                size: 16,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
        ],
      ),
    );
  }
}

class _SessionTabs extends StatelessWidget {
  const _SessionTabs({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 38,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              child: Row(
                children: [
                  for (final session in controller.sessions) ...[
                    Draggable<String>(
                      data: session.id,
                      feedback: Material(
                        elevation: 6,
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Text(session.label),
                        ),
                      ),
                      childWhenDragging: Opacity(
                        opacity: .35,
                        child: _SessionTab(
                          session: session,
                          selected: session.id == controller.activeSessionId,
                          onTap: () {},
                          onClose: () {},
                        ),
                      ),
                      child: _SessionTab(
                        session: session,
                        selected: session.id == controller.activeSessionId,
                        onTap: () => controller.focusSession(session.id),
                        onClose: () => controller.closeSession(session.id),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.t('split'),
            onPressed: () =>
                controller.splitActivePane(SplitDirection.horizontal),
            icon: const Icon(Icons.vertical_split, size: 18),
          ),
          IconButton(
            tooltip: l10n.t('split'),
            onPressed: () =>
                controller.splitActivePane(SplitDirection.vertical),
            icon: const Icon(Icons.horizontal_split, size: 18),
          ),
          IconButton(
            tooltip: l10n.t('new_connection'),
            onPressed: () => editConnection(context, null),
            icon: const Icon(Icons.add, size: 20),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class _SessionTab extends StatelessWidget {
  const _SessionTab({
    required this.session,
    required this.selected,
    required this.onTap,
    required this.onClose,
  });

  final dynamic session;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = connectionColor(context, session.connType);
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? scheme.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected ? color.withValues(alpha: .55) : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              session.kind == 'files'
                  ? Icons.folder_outlined
                  : connectionIcon(session.connType),
              size: 15,
              color: color,
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Text(
                session.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            const SizedBox(width: 4),
            InkWell(
              onTap: onClose,
              child: Icon(
                Icons.close,
                size: 14,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionPane extends StatelessWidget {
  const _SessionPane({
    required this.sessionId,
    required this.paneIndex,
    required this.showHeader,
    this.maximized = false,
  });

  final String sessionId;
  final int paneIndex;
  final bool showHeader;
  final bool maximized;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final session = controller.sessionById(sessionId);
    if (session == null) return const SizedBox.shrink();
    final isActive = controller.activePane == paneIndex;
    final accent = controller.paneColor(paneIndex);
    return GestureDetector(
      onTap: () => controller.selectPane(paneIndex),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(
            color: accent.withValues(alpha: isActive ? .85 : .38),
            width: isActive ? 1.5 : 1,
          ),
        ),
        child: Column(
          children: [
            if (showHeader)
              _PaneHeader(
                paneIndex: paneIndex,
                title: session.label,
                color: accent,
                icon: session.kind == 'files'
                    ? Icons.folder_outlined
                    : connectionIcon(session.connType),
                maximized: maximized,
                onClose: () => controller.closeSession(sessionId),
              ),
            Expanded(
              child: session.kind == 'files'
                  ? FilesPage(sessionId: sessionId)
                  : TerminalPage(
                      sessionId: sessionId,
                      compactHeader: showHeader,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
