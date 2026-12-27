part of '../settings_page.dart';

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
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.t('settings_monitor_remote_files')),
                subtitle: Text(
                  l10n.t('settings_monitor_remote_files_desc'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                value: controller.prefs.monitorRemoteFiles,
                onChanged: (v) => controller.setMonitorRemoteFiles(v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.t('settings_check_updates_on_startup')),
                subtitle: Text(
                  l10n.t('settings_check_updates_on_startup_desc'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                value: controller.prefs.checkUpdates,
                onChanged: (v) => controller.setCheckUpdates(v),
              ),
              const SizedBox(height: 6),
              LabeledField(
                label: l10n.t('settings_text_open_mode'),
                child: SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: 'internal',
                      icon: const Icon(Icons.edit_document, size: 16),
                      label: Text(l10n.t('open_internal_editor')),
                    ),
                    ButtonSegment(
                      value: 'external',
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: Text(l10n.t('open_external_app')),
                    ),
                  ],
                  selected: {controller.prefs.textOpenMode},
                  onSelectionChanged: (v) =>
                      controller.setTextOpenMode(v.first),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            leading: const Icon(Icons.edit_document),
            title: Text(l10n.t('settings_open_editor_settings')),
            subtitle: Text(
              l10n.t('settings_open_editor_settings_desc'),
              style: const TextStyle(fontSize: 11.5),
            ),
            trailing: const Icon(Icons.open_in_new, size: 17),
            onTap: () => unawaited(_openEditorSubprogramSettings(context)),
          ),
        ),
        const SizedBox(height: 10),
        DatabaseEncryptionSection(controller: controller),
        if (appIsAndroid) ...[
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
