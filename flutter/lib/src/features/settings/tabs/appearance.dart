part of '../settings_page.dart';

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
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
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
