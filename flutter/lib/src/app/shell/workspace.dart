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
    return LayoutBuilder(
      builder: (context, constraints) {
        final panes = controller.panes;
        final maximized = controller.maximizedPane;
        final count = panes.length;

        Widget workspace;
        if (maximized != null && maximized < count) {
          final id = panes[maximized].sessionId;
          workspace = id == null
              ? _EmptyPane(paneIndex: maximized)
              : _SessionPane(
                  sessionId: id,
                  paneIndex: maximized,
                  maximized: true,
                );
        } else if (count > 1) {
          workspace = _buildSplit(context, controller, constraints);
        } else {
          final id = controller.activeSessionId;
          workspace = id == null
              ? const _EmptyPane(paneIndex: 0)
              : _SessionPane(sessionId: id, paneIndex: 0);
        }

        final adaptiveDirection = constraints.maxWidth >= constraints.maxHeight
            ? SplitDirection.horizontal
            : SplitDirection.vertical;
        return DragTarget<String>(
          onAcceptWithDetails: (details) {
            controller.addSessionPane(
              details.data,
              direction: adaptiveDirection,
            );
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
        );
      },
    );
  }

  double _clampedRatio(BoxConstraints constraints, SplitDirection direction) {
    final total = direction == SplitDirection.horizontal
        ? constraints.maxWidth
        : constraints.maxHeight;
    final available = math.max(1.0, total - 6.0);
    // Keep both panes usable so the responsive pages can switch layout cleanly
    // instead of being squeezed to zero width.
    final minRatio = math.min(0.45, 180.0 / available);
    return _ratio.clamp(minRatio, 1.0 - minRatio);
  }

  Widget _buildSplit(
    BuildContext context,
    AppController controller,
    BoxConstraints constraints,
  ) {
    final panes = controller.panes;
    if (panes.length == 2) {
      final direction = controller.splitDirection ?? SplitDirection.horizontal;
      final ratio = _clampedRatio(constraints, direction);
      final children = [
        Expanded(flex: (ratio * 1000).round(), child: _paneSlot(controller, 0)),
        _divider(context, direction, constraints),
        Expanded(
          flex: ((1 - ratio) * 1000).round(),
          child: _paneSlot(controller, 1),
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
                Expanded(child: _paneSlot(controller, top[i])),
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
                Expanded(child: _paneSlot(controller, bottom[i])),
              ],
              if (bottom.length < 2) const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _paneSlot(AppController controller, int index) {
    final id = controller.panes[index].sessionId;
    if (id == null) {
      return _EmptyPane(paneIndex: index);
    }
    return _SessionPane(sessionId: id, paneIndex: index);
  }

  Widget _divider(
    BuildContext context,
    SplitDirection direction,
    BoxConstraints constraints,
  ) {
    final horizontal = direction == SplitDirection.horizontal;
    return MouseRegion(
      cursor: horizontal
          ? SystemMouseCursors.resizeColumn
          : SystemMouseCursors.resizeRow,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (details) {
          final size = horizontal
              ? constraints.maxWidth
              : constraints.maxHeight;
          if (size <= 0) return;
          setState(() {
            final delta = horizontal
                ? details.delta.dx / size
                : details.delta.dy / size;
            final total = horizontal
                ? constraints.maxWidth
                : constraints.maxHeight;
            final available = math.max(1.0, total - 6.0);
            final minRatio = math.min(0.45, 180.0 / available);
            _ratio = (_ratio + delta).clamp(minRatio, 1.0 - minRatio);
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
  const _EmptyPane({required this.paneIndex});

  final int paneIndex;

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
    );
  }
}

class _SessionPane extends StatelessWidget {
  const _SessionPane({
    required this.sessionId,
    required this.paneIndex,
    this.maximized = false,
  });

  final String sessionId;
  final int paneIndex;
  final bool maximized;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final session = controller.sessionById(sessionId);
    if (session == null) return const SizedBox.shrink();
    final isActive = controller.activePane == paneIndex;
    final accent = controller.paneColor(paneIndex);
    void close() => controller.closeSession(sessionId);
    void toggleMaximize() => controller.toggleMaximizePane(paneIndex);
    return GestureDetector(
      onTap: () => controller.selectPane(paneIndex),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(
            color: accent.withValues(alpha: isActive ? .85 : .38),
            width: isActive ? 1.5 : 1,
          ),
        ),
        child: SizedBox.expand(
          child: session.kind == 'files'
              ? FilesPage(
                  sessionId: sessionId,
                  maximized: maximized,
                  onClose: close,
                  onToggleMaximize: toggleMaximize,
                )
              : TerminalPage(
                  sessionId: sessionId,
                  maximized: maximized,
                  onClose: close,
                  onToggleMaximize: toggleMaximize,
                ),
        ),
      ),
    );
  }
}
