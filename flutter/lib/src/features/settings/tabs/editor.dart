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
        AppSection(
          title: l10n.t('settings_editor_appearance'),
          icon: Icons.edit_document,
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
              AppSettingRow(
                title: l10n.t('editor_pref_font_size'),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppCompactIconButton(
                      tooltip: l10n.t('editor_pref_font_smaller'),
                      icon: Icons.remove,
                      iconSize: 16,
                      size: 28,
                      onPressed: fontSize <= 8
                          ? null
                          : () => controller.adjustEditorFontSize(-1),
                    ),
                    SizedBox(
                      width: 28,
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
                    AppCompactIconButton(
                      tooltip: l10n.t('editor_pref_font_larger'),
                      icon: Icons.add,
                      iconSize: 16,
                      size: 28,
                      onPressed: fontSize >= 32
                          ? null
                          : () => controller.adjustEditorFontSize(1),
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
        appSectionGap,
        AppSection(
          title: l10n.t('settings_editor_behavior'),
          icon: Icons.tune,
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LabeledField(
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
              AppSwitchRow(
                title: l10n.t('settings_monitor_remote_files'),
                subtitle: l10n.t('settings_monitor_remote_files_desc'),
                value: controller.prefs.monitorRemoteFiles,
                onChanged: controller.setMonitorRemoteFiles,
              ),
              AppSwitchRow(
                title: l10n.t('editor_pref_show_search'),
                subtitle: l10n.t('editor_pref_show_search_desc'),
                value: controller.prefs.editorShowSearch,
                onChanged: controller.setEditorShowSearch,
              ),
              AppSwitchRow(
                title: l10n.t('editor_pref_word_wrap'),
                subtitle: l10n.t('editor_pref_word_wrap_desc'),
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
