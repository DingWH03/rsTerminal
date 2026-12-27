part of '../settings_page.dart';

class _AppearanceSettings extends StatelessWidget {
  const _AppearanceSettings({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    return ListView(
      children: [
        AppSection(
          title: l10n.t('settings_appearance_theme'),
          icon: Icons.palette_outlined,
          child: LabeledField(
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
        ),
        appSectionGap,
        AppSection(
          title: l10n.t('settings_appearance_layout'),
          icon: Icons.view_quilt_outlined,
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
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
                      value: 'grid',
                      child: Text(l10n.t('fm_view_grid')),
                    ),
                    DropdownMenuItem(
                      value: 'details',
                      child: Text(l10n.t('fm_view_details')),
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
                  expandedInsets: EdgeInsets.zero,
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
              LabeledField(
                label: l10n.t('fm_pref_drag'),
                child: SegmentedButton<String>(
                  expandedInsets: EdgeInsets.zero,
                  segments: [
                    ButtonSegment(
                      value: 'copy',
                      label: Text(l10n.t('fm_drag_copy')),
                    ),
                    ButtonSegment(
                      value: 'move',
                      label: Text(l10n.t('fm_drag_move')),
                    ),
                  ],
                  selected: {controller.prefs.fileDragMode},
                  onSelectionChanged: (v) =>
                      controller.setFileDragMode(v.first),
                ),
              ),
              const Divider(height: 8),
              AppSwitchRow(
                title: l10n.t('fm_show_hidden'),
                value: controller.prefs.fileShowHidden,
                onChanged: controller.setShowHidden,
              ),
              AppSwitchRow(
                title: l10n.t('settings_terminal_monitor_bar'),
                subtitle: l10n.t('settings_terminal_monitor_bar_hint'),
                value: controller.prefs.terminalStatusBar,
                onChanged: controller.setTerminalStatusBar,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
