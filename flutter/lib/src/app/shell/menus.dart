part of '../shell.dart';

Widget _menuButton({
  required String tooltip,
  required List<AnchoredMenuEntry> entries,
  required Widget child,
  double minWidth = 220,
}) {
  return AnchoredMenuButton(
    tooltip: tooltip,
    entries: entries,
    menuWidth: minWidth,
    child: child,
  );
}

List<AnchoredMenuEntry> _appMenuEntries(
  BuildContext context,
  AppController controller, {
  required VoidCallback onHome,
  required ValueChanged<SidebarTab> onOpenSidebar,
  required bool terminalFullscreen,
  required VoidCallback onToggleFullscreen,
}) {
  final l10n = controller.l10n;
  return [
    AnchoredMenuItem(
      label: l10n.t('sidebar_home'),
      icon: AppIcons.home,
      onSelected: onHome,
    ),
    const AnchoredMenuDivider(),
    AnchoredMenuItem(
      label: l10n.t('sidebar_tab_active'),
      icon: AppIcons.sessions,
      onSelected: () => onOpenSidebar(SidebarTab.active),
    ),
    AnchoredMenuItem(
      label: l10n.t('sidebar_connections'),
      icon: AppIcons.connections,
      onSelected: () => onOpenSidebar(SidebarTab.connections),
    ),
    AnchoredMenuItem(
      label: l10n.t('sidebar_tab_files'),
      icon: AppIcons.files,
      onSelected: () => onOpenSidebar(SidebarTab.files),
    ),
    AnchoredMenuItem(
      label: l10n.t('sidebar_tab_monitor'),
      icon: AppIcons.monitor,
      onSelected: () => onOpenSidebar(SidebarTab.monitor),
    ),
    if (controller.focusedSession?.kind == 'terminal') ...[
      const AnchoredMenuDivider(),
      AnchoredMenuItem(
        label: l10n.t('terminal_keyboard_toggle'),
        checked: controller.virtualKeyboardVisible,
        onSelected: controller.toggleVirtualKeyboard,
      ),
      AnchoredMenuItem(
        label: l10n.t('menu_view_terminal_status_bar'),
        checked: controller.prefs.terminalStatusBar,
        onSelected: () => controller.setTerminalStatusBar(
          !controller.prefs.terminalStatusBar,
        ),
      ),
      AnchoredMenuItem(
        label: l10n.t('menu_view_terminal_search'),
        icon: Icons.search,
        checked: controller.terminalSearchVisible,
        onSelected: controller.toggleTerminalSearch,
      ),
      AnchoredMenuItem(
        label: l10n.t(
          terminalFullscreen
              ? 'menu_view_exit_fullscreen'
              : 'menu_view_fullscreen',
        ),
        icon: terminalFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
        onSelected: onToggleFullscreen,
      ),
    ],
    const AnchoredMenuDivider(),
    AnchoredMenuItem(
      label: l10n.t('menu_settings'),
      icon: Icons.settings_outlined,
      onSelected: () => openSettings(context),
    ),
  ];
}

Widget _rightMenuButton({
  required BuildContext context,
  required AppController controller,
  required VoidCallback onHome,
  required ValueChanged<SidebarTab> onOpenSidebar,
  required bool terminalFullscreen,
  required VoidCallback onToggleFullscreen,
  required double iconSize,
  required double buttonSize,
}) {
  return _menuButton(
    tooltip: controller.l10n.t('menu_view'),
    entries: _appMenuEntries(
      context,
      controller,
      onHome: onHome,
      onOpenSidebar: onOpenSidebar,
      terminalFullscreen: terminalFullscreen,
      onToggleFullscreen: onToggleFullscreen,
    ),
    child: SizedBox(
      width: buttonSize,
      height: buttonSize,
      child: Icon(
        Icons.more_vert,
        size: iconSize,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _MenuBar extends StatelessWidget {
  const _MenuBar({
    required this.onOpenSidebar,
    required this.onHome,
    required this.sidebarVisible,
    required this.onToggleSidebar,
    required this.terminalStatusBar,
    required this.onToggleTerminalStatusBar,
    required this.terminalSearchVisible,
    required this.onToggleTerminalSearch,
    required this.terminalFullscreen,
    required this.canFullscreen,
    required this.onToggleFullscreen,
  });

  final ValueChanged<SidebarTab> onOpenSidebar;
  final VoidCallback onHome;
  final bool sidebarVisible;
  final VoidCallback onToggleSidebar;
  final bool terminalStatusBar;
  final VoidCallback onToggleTerminalStatusBar;
  final bool terminalSearchVisible;
  final VoidCallback onToggleTerminalSearch;
  final bool terminalFullscreen;
  final bool canFullscreen;
  final VoidCallback onToggleFullscreen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppScope.l10n(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _MenuButton(
          label: l10n.t('menu_connection'),
          entries: [
            AnchoredMenuItem(
              label: l10n.t('menu_connection_new'),
              icon: Icons.add,
              onSelected: () => editConnection(context, null),
            ),
            AnchoredMenuItem(
              label: l10n.t('menu_connection_open'),
              icon: AppIcons.connections,
              onSelected: () => onOpenSidebar(SidebarTab.connections),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_commands'),
          entries: [
            AnchoredMenuItem(
              label: l10n.t('menu_commands_new'),
              icon: AppIcons.commands,
              onSelected: () => editCommand(context, null),
            ),
            AnchoredMenuItem(
              label: l10n.t('menu_commands_manage'),
              icon: AppIcons.commandsActive,
              onSelected: () => onOpenSidebar(SidebarTab.commands),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_view'),
          entries: [
            AnchoredMenuItem(
              label: l10n.t('menu_view_show_sidebar'),
              icon: Icons.view_sidebar_outlined,
              checked: sidebarVisible,
              onSelected: onToggleSidebar,
            ),
            if (standaloneEditorPageSupported)
              AnchoredMenuItem(
                label: l10n.t('menu_open_editor_page'),
                icon: Icons.edit_document,
                onSelected: () => openStandaloneEditorPage(),
              ),
            AnchoredMenuItem(
              label: l10n.t('menu_view_terminal_status_bar'),
              icon: AppIcons.monitor,
              checked: terminalStatusBar,
              onSelected: onToggleTerminalStatusBar,
            ),
            if (canFullscreen)
              AnchoredMenuItem(
                label: l10n.t('menu_view_terminal_search'),
                icon: Icons.search,
                checked: terminalSearchVisible,
                onSelected: onToggleTerminalSearch,
              ),
            if (canFullscreen)
              AnchoredMenuItem(
                label: l10n.t(
                  terminalFullscreen
                      ? 'menu_view_exit_fullscreen'
                      : 'menu_view_fullscreen',
                ),
                icon: terminalFullscreen
                    ? Icons.fullscreen_exit
                    : Icons.fullscreen,
                onSelected: onToggleFullscreen,
              ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_preferences'),
          entries: [
            AnchoredMenuItem(
              label: l10n.t('menu_settings'),
              icon: Icons.settings_outlined,
              onSelected: () => openSettings(context),
            ),
            AnchoredMenuItem(
              label: l10n.t('menu_preferences_users'),
              icon: Icons.people_outline,
              onSelected: () => openSettings(context, tab: SettingsTab.users),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_help'),
          entries: [
            AnchoredMenuItem(
              label: l10n.t('menu_about'),
              icon: Icons.info_outline,
              onSelected: () => showAbout(context),
            ),
          ],
        ),
      ],
    );
  }
}

class _MenuButton extends StatelessWidget {
  const _MenuButton({required this.label, required this.entries});

  final String label;
  final List<AnchoredMenuEntry> entries;

  @override
  Widget build(BuildContext context) {
    return TitleBarMenuButton(label: label, entries: entries);
  }
}
