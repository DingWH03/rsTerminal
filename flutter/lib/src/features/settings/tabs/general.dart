part of '../settings_page.dart';

class _GeneralSettings extends StatelessWidget {
  const _GeneralSettings({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    return ListView(
      children: [
        AppSection(
          title: l10n.t('settings_section_language_input'),
          icon: Icons.language_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LabeledField(
                label: l10n.t('language'),
                hint: l10n.t('settings_language_desc'),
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
              LabeledField(
                label: l10n.t('settings_input_mode'),
                child: SegmentedButton<String>(
                  expandedInsets: EdgeInsets.zero,
                  segments: [
                    ButtonSegment(
                      value: 'pointer',
                      icon: const Icon(Icons.mouse_outlined, size: 15),
                      label: Text(l10n.t('settings_input_pointer')),
                    ),
                    ButtonSegment(
                      value: 'touch',
                      icon: const Icon(Icons.touch_app_outlined, size: 15),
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
        appSectionGap,
        AppSection(
          title: l10n.t('settings_section_behavior'),
          icon: Icons.tune,
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppSwitchRow(
                title: l10n.t('settings_monitor_remote_files'),
                subtitle: l10n.t('settings_monitor_remote_files_desc'),
                value: controller.prefs.monitorRemoteFiles,
                onChanged: (v) => controller.setMonitorRemoteFiles(v),
              ),
              AppSwitchRow(
                title: l10n.t('settings_check_updates_on_startup'),
                subtitle: l10n.t('settings_check_updates_on_startup_desc'),
                value: controller.prefs.checkUpdates,
                onChanged: (v) => controller.setCheckUpdates(v),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                child: LabeledField(
                  label: l10n.t('settings_text_open_mode'),
                  child: SegmentedButton<String>(
                    expandedInsets: EdgeInsets.zero,
                    segments: [
                      ButtonSegment(
                        value: 'internal',
                        icon: const Icon(Icons.edit_document, size: 15),
                        label: Text(l10n.t('open_internal_editor')),
                      ),
                      ButtonSegment(
                        value: 'external',
                        icon: const Icon(Icons.open_in_new, size: 15),
                        label: Text(l10n.t('open_external_app')),
                      ),
                    ],
                    selected: {controller.prefs.textOpenMode},
                    onSelectionChanged: (v) =>
                        controller.setTextOpenMode(v.first),
                  ),
                ),
              ),
            ],
          ),
        ),
        appSectionGap,
        AppSection(
          title: l10n.t('settings_section_data_security'),
          icon: Icons.shield_outlined,
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DatabaseEncryptionSection(controller: controller),
              const Divider(height: 10),
              AppSettingRow(
                title: l10n.t('settings_open_editor_settings'),
                subtitle: l10n.t('settings_open_editor_settings_desc'),
                leading: AppIconBadge(
                  icon: Icons.edit_document,
                  color: Theme.of(context).colorScheme.primary,
                ),
                trailing: Icon(
                  Icons.open_in_new,
                  size: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                onTap: () => unawaited(_openEditorSubprogramSettings(context)),
              ),
              if (appIsAndroid)
                AppSettingRow(
                  title: l10n.t('settings_permissions'),
                  subtitle: l10n.t('settings_permissions_desc'),
                  leading: AppIconBadge(
                    icon: Icons.verified_user_outlined,
                    color: AppColors.of(context).success,
                  ),
                  trailing: Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PermissionsPage(),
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
