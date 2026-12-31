part of '../shell.dart';

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.tab,
    required this.onTabChanged,
    this.onSessionSelected,
  });

  final SidebarTab tab;
  final ValueChanged<SidebarTab> onTabChanged;
  final VoidCallback? onSessionSelected;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Column(
        children: [
          _SidebarTabs(tab: tab, onChanged: onTabChanged),
          const Divider(height: 1),
          Expanded(
            child: ScrollConfiguration(
              behavior: const AppDragScrollBehavior(includeMouse: false),
              child: SidebarBodySwitcher(
                tab: tab,
                child: KeyedSubtree(
                  key: ValueKey(tab),
                  child: _sidebarBody(context, controller, tab, onTabChanged),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sidebarBody(
    BuildContext context,
    AppController controller,
    SidebarTab tab,
    ValueChanged<SidebarTab> onTabChanged,
  ) {
    switch (tab) {
      case SidebarTab.home:
        return HomePage(
          embedded: true,
          onOpenConnections: () => onTabChanged(SidebarTab.connections),
          onOpenCommands: () => onTabChanged(SidebarTab.commands),
          onOpenFiles: () => onTabChanged(SidebarTab.files),
          onOpenMonitor: () => onTabChanged(SidebarTab.monitor),
        );
      case SidebarTab.active:
        return ActiveSessionsView(onSessionSelected: onSessionSelected);
      case SidebarTab.connections:
        return const ConnectionsView();
      case SidebarTab.commands:
        return const CommandsView();
      case SidebarTab.files:
        return const SidebarFilesView();
      case SidebarTab.monitor:
        return const MonitorView();
    }
  }
}

class SidebarBodySwitcher extends StatefulWidget {
  const SidebarBodySwitcher({
    super.key,
    required this.tab,
    required this.child,
  });

  final SidebarTab tab;
  final Widget child;

  @override
  State<SidebarBodySwitcher> createState() => _SidebarBodySwitcherState();
}

class _SidebarBodySwitcherState extends State<SidebarBodySwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: kMotionSlow, value: 1)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed && _previousChild != null) {
            setState(() {
              _previousChild = null;
              _previousLayerId = null;
            });
          }
        });
  Widget? _previousChild;
  int? _previousLayerId;
  int _layerSeq = 0;
  int _currentLayerId = 0;
  int _direction = 1;

  @override
  void didUpdateWidget(covariant SidebarBodySwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tab == oldWidget.tab) return;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion) {
      _controller.value = 1;
      _previousChild = null;
      _previousLayerId = null;
      _currentLayerId = ++_layerSeq;
      return;
    }
    _direction = widget.tab.index >= oldWidget.tab.index ? 1 : -1;
    // Keep the outgoing layer keyed so its element/state stays alive while it
    // fades out. Recreating the old child would reset async pages (monitor /
    // files) to their loading placeholder and flash during the transition.
    _previousChild = oldWidget.child;
    _previousLayerId = _currentLayerId;
    _currentLayerId = ++_layerSeq;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildLayer(
    BuildContext context,
    int layerId,
    Widget child, {
    required bool entering,
  }) {
    return KeyedSubtree(
      key: ValueKey<int>(layerId),
      child: AnimatedBuilder(
        animation: _controller,
        child: IgnorePointer(ignoring: !entering, child: child),
        builder: (context, child) {
          final t = kMotionCurve.transform(_controller.value);
          final opacity = entering ? t : 1 - t;
          final dx = entering
              ? .08 * _direction * (1 - t)
              : -.08 * _direction * t;
          return Opacity(
            opacity: opacity.clamp(0.0, 1.0),
            child: FractionalTranslation(
              translation: Offset(dx, 0),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion) return ClipRect(child: widget.child);
    final previous = _previousChild;
    final previousLayerId = _previousLayerId;
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (previous != null && previousLayerId != null)
            _buildLayer(context, previousLayerId, previous, entering: false),
          _buildLayer(context, _currentLayerId, widget.child, entering: true),
        ],
      ),
    );
  }
}

class _SidebarTabs extends StatelessWidget {
  const _SidebarTabs({required this.tab, required this.onChanged});

  final SidebarTab tab;
  final ValueChanged<SidebarTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppScope.l10n(context);
    final items = <(SidebarTab, AppNavGlyph, String)>[
      (SidebarTab.home, AppNavGlyph.home, l10n.t('sidebar_home')),
      (SidebarTab.active, AppNavGlyph.sessions, l10n.t('sidebar_tab_active')),
      (
        SidebarTab.connections,
        AppNavGlyph.connections,
        l10n.t('sidebar_tab_connections'),
      ),
      (
        SidebarTab.commands,
        AppNavGlyph.commands,
        l10n.t('sidebar_tab_commands'),
      ),
      (SidebarTab.files, AppNavGlyph.files, l10n.t('sidebar_tab_files')),
      (SidebarTab.monitor, AppNavGlyph.monitor, l10n.t('sidebar_tab_monitor')),
    ];
    final scheme = Theme.of(context).colorScheme;
    // Six compact buttons always fit the minimum sidebar width (6 * 30 +
    // padding <= 260). Avoid wrapping them in a horizontal scrollable: its
    // drag gesture could occasionally win the arena and swallow tab taps.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (final (value, glyph, label) in items)
            Tooltip(
              message: label,
              child: Semantics(
                button: true,
                selected: tab == value,
                label: label,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: ValueKey('sidebar-tab-${value.name}'),
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    hoverColor: scheme.onSurface.withValues(alpha: .06),
                    onTap: () => onChanged(value),
                    child: AnimatedContainer(
                      duration: kMotionNormal,
                      curve: kMotionCurve,
                      width: AppSizes.sidebarTabWidth,
                      height: AppSizes.sidebarTabHeight,
                      decoration: BoxDecoration(
                        // Keep the same RGB with alpha 0 when idle; lerping to
                        // Colors.transparent (transparent black) darkens the
                        // pill mid-transition and looks like a dim flash.
                        color: tab == value
                            ? scheme.secondaryContainer
                            : scheme.secondaryContainer.withValues(alpha: 0),
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                      child: Center(
                        child: AppNavGlyphIcon(
                          glyph: glyph,
                          active: tab == value,
                          size: AppSizes.sidebarTabIcon,
                          color: tab == value
                              ? scheme.onSecondaryContainer
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
