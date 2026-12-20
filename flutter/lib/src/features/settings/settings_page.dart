import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/app_shortcuts.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/widgets.dart';
import 'permissions_page.dart';
import 'profile_editor.dart';
import 'user_editor.dart';

part 'tabs/general.dart';
part 'tabs/appearance.dart';
part 'tabs/shortcuts.dart';
part 'tabs/terminal.dart';
part 'tabs/users.dart';
part 'tabs/about.dart';

enum SettingsTab { general, appearance, shortcuts, terminal, users, about }

Future<void> openSettings(
  BuildContext context, {
  SettingsTab tab = SettingsTab.general,
}) async {
  await showDialog<void>(
    context: context,
    builder: (context) => _SettingsDialog(initialTab: tab),
  );
}

Future<void> showAbout(BuildContext context) async {
  await openSettings(context, tab: SettingsTab.about);
}

class _SettingsDialog extends StatefulWidget {
  const _SettingsDialog({required this.initialTab});
  final SettingsTab initialTab;

  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  late SettingsTab _tab = widget.initialTab;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final items = [
      (SettingsTab.general, Icons.tune, l10n.t('settings_tab_general')),
      (
        SettingsTab.appearance,
        Icons.palette_outlined,
        l10n.t('settings_tab_appearance'),
      ),
      (
        SettingsTab.shortcuts,
        Icons.keyboard_outlined,
        l10n.t('settings_tab_shortcuts'),
      ),
      (
        SettingsTab.terminal,
        Icons.terminal_outlined,
        l10n.t('settings_tab_terminal'),
      ),
      (SettingsTab.users, Icons.people_outline, l10n.t('settings_tab_users')),
      (SettingsTab.about, Icons.info_outline, l10n.t('menu_about')),
    ];
    final screen = MediaQuery.sizeOf(context);
    final selectedIndex = items.indexWhere((e) => e.$1 == _tab);
    final header = Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              items[selectedIndex].$3,
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
    final content = Padding(
      padding: const EdgeInsets.all(12),
      child: _body(context, controller, _tab),
    );

    if (screen.width < 640) {
      return Dialog(
        insetPadding: const EdgeInsets.all(8),
        child: SizedBox(
          width: screen.width - 16,
          height: math.min(720, screen.height - 16),
          child: Column(
            children: [
              header,
              const Divider(height: 1),
              Expanded(child: content),
              const Divider(height: 1),
              NavigationBar(
                height: 62,
                selectedIndex: selectedIndex,
                labelBehavior:
                    NavigationDestinationLabelBehavior.onlyShowSelected,
                onDestinationSelected: (i) =>
                    setState(() => _tab = items[i].$1),
                destinations: [
                  for (final item in items)
                    NavigationDestination(
                      icon: Icon(item.$2),
                      selectedIcon: Icon(
                        item.$2,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      label: item.$3,
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: SizedBox(
        width: math.min(820, screen.width - 24),
        height: math.min(620, screen.height - 24),
        child: Row(
          children: [
            NavigationRail(
              selectedIndex: selectedIndex,
              labelType: NavigationRailLabelType.all,
              onDestinationSelected: (i) => setState(() => _tab = items[i].$1),
              destinations: [
                for (final item in items)
                  NavigationRailDestination(
                    icon: Icon(item.$2),
                    selectedIcon: Icon(
                      item.$2,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    label: Text(item.$3),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                children: [
                  header,
                  const Divider(height: 1),
                  Expanded(child: content),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AppController controller,
    SettingsTab tab,
  ) {
    switch (tab) {
      case SettingsTab.general:
        return _GeneralSettings(controller: controller);
      case SettingsTab.appearance:
        return _AppearanceSettings(controller: controller);
      case SettingsTab.shortcuts:
        return _ShortcutsSettings(controller: controller);
      case SettingsTab.terminal:
        return _TerminalSettings(controller: controller);
      case SettingsTab.users:
        return _UsersSettings(controller: controller);
      case SettingsTab.about:
        return _AboutSettings(controller: controller);
    }
  }
}
