part of '../settings_page.dart';

class _EditorSettingsTab extends StatelessWidget {
  const _EditorSettingsTab({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final fontSize = controller.prefs.editorFontSize;
    return ListView(
      children: [
        SectionCard(
          title: l10n.t('settings_editor_appearance'),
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
              LabeledField(
                label: l10n.t('editor_pref_font_size'),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: l10n.t('editor_pref_font_smaller'),
                      onPressed: fontSize <= 8
                          ? null
                          : () => controller.adjustEditorFontSize(-1),
                      icon: const Icon(Icons.remove, size: 16),
                    ),
                    Expanded(
                      child: Text(
                        fontSize.toStringAsFixed(0),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFamily: 'RsTerminalMono',
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.t('editor_pref_font_larger'),
                      onPressed: fontSize >= 32
                          ? null
                          : () => controller.adjustEditorFontSize(1),
                      icon: const Icon(Icons.add, size: 16),
                    ),
                    TextButton(
                      onPressed: fontSize == 12
                          ? null
                          : controller.resetEditorFontSize,
                      child: Text(l10n.t('editor_pref_font_reset')),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionCard(
          title: l10n.t('settings_editor_behavior'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.t('settings_monitor_remote_files')),
                subtitle: Text(
                  l10n.t('settings_monitor_remote_files_desc'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                value: controller.prefs.monitorRemoteFiles,
                onChanged: controller.setMonitorRemoteFiles,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.t('editor_pref_show_search')),
                subtitle: Text(
                  l10n.t('editor_pref_show_search_desc'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                value: controller.prefs.editorShowSearch,
                onChanged: controller.setEditorShowSearch,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.t('editor_pref_word_wrap')),
                subtitle: Text(
                  l10n.t('editor_pref_word_wrap_desc'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                value: controller.prefs.editorWordWrap,
                onChanged: controller.setEditorWordWrap,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
