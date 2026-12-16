part of '../shell.dart';

List<PopupMenuEntry<String>> _menuEntry(
  String value,
  IconData icon,
  String label,
) {
  return [
    PopupMenuItem<String>(
      value: value,
      height: 34,
      child: Row(
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 8),
          Text(label, style: const TextStyle(fontSize: 12.5)),
        ],
      ),
    ),
  ];
}

List<PopupMenuEntry<String>> _allMenuEntries(L10n l10n) => [
  ..._menuEntry('home', Icons.home_outlined, l10n.t('sidebar_home')),
  ..._menuEntry('new_connection', Icons.add_link, l10n.t('new_connection')),
  ..._menuEntry(
    'local_terminal',
    Icons.terminal_outlined,
    l10n.t('home_local_terminal'),
  ),
  ..._menuEntry(
    'file_manager',
    Icons.folder_open_outlined,
    l10n.t('home_file_manager'),
  ),
  const PopupMenuDivider(height: 6),
  ..._menuEntry(
    'open_connections',
    Icons.cable_outlined,
    l10n.t('sidebar_connections'),
  ),
  ..._menuEntry(
    'new_command',
    Icons.bolt_outlined,
    l10n.t('menu_commands_new'),
  ),
  ..._menuEntry(
    'manage_commands',
    Icons.playlist_play,
    l10n.t('menu_commands_manage'),
  ),
  const PopupMenuDivider(height: 6),
  ..._menuEntry('active', Icons.layers_outlined, l10n.t('sidebar_tab_active')),
  ..._menuEntry('files', Icons.folder_outlined, l10n.t('sidebar_tab_files')),
  ..._menuEntry(
    'monitor',
    Icons.monitor_heart_outlined,
    l10n.t('sidebar_tab_monitor'),
  ),
  const PopupMenuDivider(height: 6),
  ..._menuEntry('settings', Icons.settings_outlined, l10n.t('menu_settings')),
  ..._menuEntry(
    'users',
    Icons.people_outline,
    l10n.t('menu_preferences_users'),
  ),
  ..._menuEntry('theme', Icons.contrast, l10n.t('settings_appearance_theme')),
  ..._menuEntry('about', Icons.info_outline, l10n.t('menu_about')),
];

List<PopupMenuEntry<String>> _moreMenuEntries(L10n l10n) => [
  ..._menuEntry(
    'open_connections',
    Icons.cable_outlined,
    l10n.t('sidebar_connections'),
  ),
  ..._menuEntry(
    'manage_commands',
    Icons.playlist_play,
    l10n.t('menu_commands_manage'),
  ),
  ..._menuEntry('active', Icons.layers_outlined, l10n.t('sidebar_tab_active')),
  ..._menuEntry('files', Icons.folder_outlined, l10n.t('sidebar_tab_files')),
  ..._menuEntry(
    'monitor',
    Icons.monitor_heart_outlined,
    l10n.t('sidebar_tab_monitor'),
  ),
  const PopupMenuDivider(height: 6),
  ..._menuEntry(
    'users',
    Icons.people_outline,
    l10n.t('menu_preferences_users'),
  ),
  ..._menuEntry('theme', Icons.contrast, l10n.t('settings_appearance_theme')),
  ..._menuEntry('about', Icons.info_outline, l10n.t('menu_about')),
];

Future<void> _handleAppMenuValue(
  String value,
  BuildContext context,
  AppController controller,
  VoidCallback onHome,
  ValueChanged<SidebarTab> onOpenSidebar,
) async {
  switch (value) {
    case 'home':
      onHome();
    case 'new_connection':
      await editConnection(context, null);
    case 'local_terminal':
      await controller.openLocalTerminal();
    case 'file_manager':
      await controller.openFileManager(null);
    case 'open_connections':
      onOpenSidebar(SidebarTab.connections);
    case 'new_command':
      await editCommand(context, null);
    case 'manage_commands':
      onOpenSidebar(SidebarTab.commands);
    case 'active':
      onOpenSidebar(SidebarTab.active);
    case 'files':
      onOpenSidebar(SidebarTab.files);
    case 'monitor':
      onOpenSidebar(SidebarTab.monitor);
    case 'settings':
      await openSettings(context);
    case 'users':
      await openSettings(context, tab: SettingsTab.users);
    case 'theme':
      await controller.setUiTheme(
        controller.prefs.uiTheme == 'dark' ? 'light' : 'dark',
      );
    case 'about':
      await showAbout(context);
  }
}

class _MenuBar extends StatelessWidget {
  const _MenuBar({required this.onOpenSidebar, required this.onHome});

  final ValueChanged<SidebarTab> onOpenSidebar;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    final l10n = AppScope.l10n(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _MenuButton(
          label: l10n.t('menu_connection'),
          items: [
            _MenuItem(
              l10n.t('menu_connection_new'),
              () => editConnection(context, null),
            ),
            _MenuItem(
              l10n.t('menu_connection_open'),
              () => onOpenSidebar(SidebarTab.connections),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_commands'),
          items: [
            _MenuItem(
              l10n.t('menu_commands_new'),
              () => editCommand(context, null),
            ),
            _MenuItem(
              l10n.t('menu_commands_manage'),
              () => onOpenSidebar(SidebarTab.commands),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_view'),
          items: [
            _MenuItem(
              l10n.t('sidebar_tab_active'),
              () => onOpenSidebar(SidebarTab.active),
            ),
            _MenuItem(
              l10n.t('sidebar_tab_files'),
              () => onOpenSidebar(SidebarTab.files),
            ),
            _MenuItem(
              l10n.t('sidebar_tab_monitor'),
              () => onOpenSidebar(SidebarTab.monitor),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_preferences'),
          items: [
            _MenuItem(l10n.t('menu_settings'), () => openSettings(context)),
            _MenuItem(
              l10n.t('menu_preferences_users'),
              () => openSettings(context, tab: SettingsTab.users),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_help'),
          items: [_MenuItem(l10n.t('menu_about'), () => showAbout(context))],
        ),
      ],
    );
  }
}

class _MenuItem {
  const _MenuItem(this.label, this.onSelected);
  final String label;
  final VoidCallback onSelected;
}

class _MenuButton extends StatelessWidget {
  const _MenuButton({required this.label, required this.items});

  final String label;
  final List<_MenuItem> items;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      tooltip: label,
      position: PopupMenuPosition.under,
      onSelected: (i) => items[i].onSelected(),
      itemBuilder: (context) => [
        for (var i = 0; i < items.length; i++)
          PopupMenuItem(
            value: i,
            height: 34,
            child: Text(items[i].label, style: const TextStyle(fontSize: 12.5)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 7),
        child: Text(label, style: const TextStyle(fontSize: 12.5)),
      ),
    );
  }
}
