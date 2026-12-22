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
              behavior: const AppDragScrollBehavior(),
              child: _sidebarBody(context, controller, tab, onTabChanged),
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
        return HomePage(embedded: true);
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

class _SidebarTabs extends StatelessWidget {
  const _SidebarTabs({required this.tab, required this.onChanged});

  final SidebarTab tab;
  final ValueChanged<SidebarTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppScope.l10n(context);
    final items = [
      (
        SidebarTab.home,
        AppIcons.home,
        AppIcons.homeActive,
        l10n.t('sidebar_home'),
      ),
      (
        SidebarTab.active,
        AppIcons.sessions,
        AppIcons.sessionsActive,
        l10n.t('sidebar_tab_active'),
      ),
      (
        SidebarTab.connections,
        AppIcons.connections,
        AppIcons.connectionsActive,
        l10n.t('sidebar_tab_connections'),
      ),
      (
        SidebarTab.commands,
        AppIcons.commands,
        AppIcons.commandsActive,
        l10n.t('sidebar_tab_commands'),
      ),
      (
        SidebarTab.files,
        AppIcons.files,
        AppIcons.filesActive,
        l10n.t('sidebar_tab_files'),
      ),
      (
        SidebarTab.monitor,
        AppIcons.monitor,
        AppIcons.monitorActive,
        l10n.t('sidebar_tab_monitor'),
      ),
    ];
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      child: Row(
        children: [
          for (final (value, icon, activeIcon, label) in items)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: Tooltip(
                message: label,
                child: Semantics(
                  button: true,
                  selected: tab == value,
                  label: label,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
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
                        child: Icon(
                          tab == value ? activeIcon : icon,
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
