import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/models.dart';
import '../../shared/widgets.dart';
import 'permissions_page.dart';
import 'profile_editor.dart';
import 'user_editor.dart';

enum SettingsTab { general, appearance, terminal, users, about }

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
        SettingsTab.terminal,
        Icons.terminal_outlined,
        l10n.t('settings_tab_terminal'),
      ),
      (SettingsTab.users, Icons.people_outline, l10n.t('settings_tab_users')),
      (SettingsTab.about, Icons.info_outline, l10n.t('menu_about')),
    ];
    final screen = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: SizedBox(
        width: math.min(820, screen.width - 24),
        height: math.min(620, screen.height - 24),
        child: Row(
          children: [
            NavigationRail(
              selectedIndex: items.indexWhere((e) => e.$1 == _tab),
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
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            items.firstWhere((e) => e.$1 == _tab).$3,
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
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: _body(context, controller, _tab),
                    ),
                  ),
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
      case SettingsTab.terminal:
        return _TerminalSettings(controller: controller);
      case SettingsTab.users:
        return _UsersSettings(controller: controller);
      case SettingsTab.about:
        return _AboutSettings(controller: controller);
    }
  }
}

class _GeneralSettings extends StatelessWidget {
  const _GeneralSettings({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    return ListView(
      children: [
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LabeledField(
                label: l10n.t('language'),
                child: DropdownButtonFormField<String>(
                  initialValue: controller.prefs.language,
                  items: [
                    DropdownMenuItem(
                      value: 'system',
                      child: Text(l10n.t('language_system')),
                    ),
                    DropdownMenuItem(
                      value: 'zh_cn',
                      child: Text(l10n.t('language_zh')),
                    ),
                    DropdownMenuItem(
                      value: 'en',
                      child: Text(l10n.t('language_en')),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) controller.setLanguage(v);
                  },
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.t('settings_language_desc'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 18),
              LabeledField(
                label: l10n.t('settings_input_mode'),
                child: SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: 'pointer',
                      icon: const Icon(Icons.mouse_outlined, size: 16),
                      label: Text(l10n.t('settings_input_pointer')),
                    ),
                    ButtonSegment(
                      value: 'touch',
                      icon: const Icon(Icons.touch_app_outlined, size: 16),
                      label: Text(l10n.t('settings_input_touch')),
                    ),
                  ],
                  selected: {controller.prefs.inputMode},
                  onSelectionChanged: (v) => controller.setInputMode(v.first),
                ),
              ),
            ],
          ),
        ),
        if (Platform.isAndroid) ...[
          const SizedBox(height: 10),
          SectionCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              leading: const Icon(Icons.verified_user_outlined),
              title: Text(l10n.t('settings_permissions')),
              subtitle: Text(
                l10n.t('settings_permissions_desc'),
                style: const TextStyle(fontSize: 11.5),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PermissionsPage(),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _AppearanceSettings extends StatelessWidget {
  const _AppearanceSettings({required this.controller});
  final AppController controller;

  Uint32List _palette(String theme) {
    if (theme == 'light') {
      return Uint32List.fromList(const [
        0xFF2472C8,
        0xFFDC7814,
        0xFF28A05A,
        0xFFD23C5A,
        0xFF785AC8,
        0xFFB48C14,
      ]);
    }
    return Uint32List.fromList(const [
      0xFF3B8EEA,
      0xFFFF9540,
      0xFF58D68D,
      0xFFFF6B81,
      0xFFA78BFA,
      0xFFFFD666,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final colors = controller.prefs.paneAccentColors.isEmpty
        ? _palette(controller.prefs.uiTheme)
        : controller.prefs.paneAccentColors;
    return ListView(
      children: [
        SectionCard(
          title: l10n.t('settings_appearance_theme'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LabeledField(
                label: l10n.t('ui_theme'),
                child: DropdownButtonFormField<String>(
                  initialValue: controller.prefs.uiTheme,
                  items: [
                    DropdownMenuItem(
                      value: 'system',
                      child: Text(l10n.t('ui_theme_system')),
                    ),
                    DropdownMenuItem(
                      value: 'light',
                      child: Text(l10n.t('ui_theme_light')),
                    ),
                    DropdownMenuItem(
                      value: 'dark',
                      child: Text(l10n.t('ui_theme_dark')),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) controller.setUiTheme(v);
                  },
                ),
              ),
              const SizedBox(height: 12),
              LabeledField(
                label: l10n.t('settings_pane_colors'),
                hint: l10n.t('settings_pane_colors_desc'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final c in colors)
                          Container(
                            width: 38,
                            height: 26,
                            decoration: BoxDecoration(
                              color: Color(c),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: Theme.of(context).dividerColor,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        OutlinedButton(
                          onPressed: () => controller.savePrefs(
                            controller.prefs.copyWith(
                              paneAccentColors: _palette(
                                controller.prefs.uiTheme,
                              ),
                            ),
                          ),
                          child: Text(l10n.t('settings_pane_colors_theme')),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () => controller.savePrefs(
                            controller.prefs.copyWith(
                              paneAccentColors: Uint32List(0),
                            ),
                          ),
                          child: Text(l10n.t('settings_pane_colors_reset')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionCard(
          title: l10n.t('settings_appearance_layout'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LabeledField(
                label: l10n.t('fm_pref_view'),
                child: DropdownButtonFormField<String>(
                  initialValue: controller.prefs.fileViewMode,
                  items: [
                    DropdownMenuItem(
                      value: 'list',
                      child: Text(l10n.t('fm_view_list')),
                    ),
                    DropdownMenuItem(
                      value: 'details',
                      child: Text(l10n.t('fm_view_details')),
                    ),
                    DropdownMenuItem(
                      value: 'icons_small',
                      child: Text(l10n.t('fm_view_icons_small')),
                    ),
                    DropdownMenuItem(
                      value: 'icons_large',
                      child: Text(l10n.t('fm_view_icons_large')),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) controller.setFileViewMode(v);
                  },
                ),
              ),
              LabeledField(
                label: l10n.t('fm_pref_layout'),
                child: SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: 'single',
                      label: Text(l10n.t('fm_layout_single')),
                    ),
                    ButtonSegment(
                      value: 'dual',
                      label: Text(l10n.t('fm_layout_dual')),
                    ),
                  ],
                  selected: {controller.prefs.filePaneLayout},
                  onSelectionChanged: (v) =>
                      controller.setFilePaneLayout(v.first),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.t('fm_show_hidden')),
                value: controller.prefs.fileShowHidden,
                onChanged: controller.setShowHidden,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TerminalSettings extends StatelessWidget {
  const _TerminalSettings({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final profiles = [...controller.profiles]
      ..sort((a, b) {
        if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return ListView(
      children: [
        SectionCard(
          title: l10n.t('settings_section_profiles'),
          subtitle: l10n.t('settings_section_profiles_desc'),
          trailing: FilledButton.icon(
            onPressed: () => editProfile(context, null),
            icon: const Icon(Icons.add, size: 16),
            label: Text(l10n.t('settings_create_profile')),
          ),
          child: Column(
            children: [
              for (final p in profiles)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 4,
                            height: 34,
                            decoration: BoxDecoration(
                              color: p.isDefault
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      p.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (p.isDefault) ...[
                                      const SizedBox(width: 6),
                                      StatusPill(
                                        label: l10n.t('profiles_default_badge'),
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                    ],
                                  ],
                                ),
                                if (p.description.isNotEmpty)
                                  Text(
                                    p.description,
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                              ],
                            ),
                          ),
                          Text(
                            '${p.fontSize.toStringAsFixed(0)} px',
                            style: const TextStyle(fontSize: 11),
                          ),
                          PopupMenuButton<String>(
                            icon: const Icon(Icons.more_vert, size: 18),
                            onSelected: (v) async {
                              switch (v) {
                                case 'edit':
                                  await editProfile(context, p);
                                case 'default':
                                  await controller.setDefaultProfile(p.id);
                                case 'delete':
                                  final ok = await confirm(
                                    context,
                                    title: l10n.t('delete'),
                                    message: p.name,
                                    danger: true,
                                    confirmLabel: l10n.t('delete'),
                                  );
                                  if (ok) await controller.deleteProfile(p.id);
                              }
                            },
                            itemBuilder: (context) => [
                              PopupMenuItem(
                                value: 'edit',
                                child: Text(l10n.t('edit')),
                              ),
                              if (!p.isDefault)
                                PopupMenuItem(
                                  value: 'default',
                                  child: Text(l10n.t('settings_set_default')),
                                ),
                              if (!p.isDefault)
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Text(l10n.t('delete')),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _UsersSettings extends StatelessWidget {
  const _UsersSettings({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    return ListView(
      children: [
        SectionCard(
          title: l10n.t('settings_tab_users'),
          trailing: FilledButton.icon(
            onPressed: () => editUser(context, null),
            icon: const Icon(Icons.add, size: 16),
            label: Text(l10n.t('settings_users_new')),
          ),
          child: controller.users.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Text(l10n.t('settings_users_empty')),
                )
              : Column(
                  children: [
                    for (final u in controller.users)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: CircleAvatar(
                            radius: 16,
                            child: Text(
                              u.name.isEmpty
                                  ? '?'
                                  : u.name.substring(0, 1).toUpperCase(),
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          title: Text(u.name),
                          subtitle: Text(
                            '${u.username} · ${u.authMethod == 'private_key' ? l10n.t('auth_user_method_key') : l10n.t('auth_user_method_password')}',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: l10n.t('edit'),
                                onPressed: () => editUser(context, u),
                                icon: const Icon(Icons.edit_outlined, size: 18),
                              ),
                              IconButton(
                                tooltip: l10n.t('delete'),
                                onPressed: () async {
                                  final ok = await confirm(
                                    context,
                                    title: l10n.t('delete'),
                                    message: u.name,
                                    danger: true,
                                    confirmLabel: l10n.t('delete'),
                                  );
                                  if (ok) await controller.deleteUser(u.id);
                                },
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _AboutSettings extends StatelessWidget {
  const _AboutSettings({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final caps = controller.capabilities;
    return ListView(
      children: [
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.terminal_rounded,
                    size: 42,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'rsTerminal',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${l10n.t('about_version')} ${controller.appVersion}',
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(l10n.t('about_placeholder')),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionCard(
          title: 'Runtime',
          child: Column(
            children: [
              _kv('Platform', caps.platform),
              _kv('Config', controller.configDir),
              _kv('Home', controller.homeDir),
              _kv('Shell', controller.defaultShell),
              _kv('Local terminal', caps.localTerminal ? 'yes' : 'no'),
              _kv('SSH', caps.ssh ? 'yes' : 'no'),
              _kv('Serial', caps.serial ? 'yes' : 'no'),
              _kv('BLE', caps.ble ? 'yes' : 'no'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _kv(String key, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 120,
          child: Text(
            key,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(
          child: SelectableText(value, style: const TextStyle(fontSize: 11.5)),
        ),
      ],
    ),
  );
}
