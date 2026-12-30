part of '../settings_page.dart';

class _TerminalSettings extends StatelessWidget {
  const _TerminalSettings({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final profiles = [...controller.profiles]
      ..sort((a, b) {
        if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return ListView(
      children: [
        AppSection(
          title: l10n.t('settings_section_terminal_behavior'),
          icon: Icons.tune,
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppSwitchRow(
                title: l10n.t('settings_terminal_auto_highlight'),
                subtitle: l10n.t('settings_terminal_auto_highlight_desc'),
                value: controller.prefs.terminalAutoHighlight,
                onChanged: (v) => controller.setTerminalAutoHighlight(v),
              ),
              AppSwitchRow(
                title: l10n.t('settings_terminal_confirm_copy'),
                subtitle: l10n.t('settings_terminal_confirm_copy_desc'),
                value: controller.prefs.terminalConfirmCopy,
                onChanged: (v) => controller.setTerminalConfirmCopy(v),
              ),
              AppSwitchRow(
                title: l10n.t('settings_terminal_confirm_paste'),
                subtitle: l10n.t('settings_terminal_confirm_paste_desc'),
                value: controller.prefs.terminalConfirmPaste,
                onChanged: (v) => controller.setTerminalConfirmPaste(v),
              ),
            ],
          ),
        ),
        appSectionGap,
        AppSection(
          title: l10n.t('settings_section_profiles'),
          subtitle: l10n.t('settings_section_profiles_desc'),
          icon: Icons.terminal_outlined,
          trailing: FilledButton.icon(
            onPressed: () => editProfile(context, null),
            icon: const Icon(Icons.add, size: 15),
            label: Text(l10n.t('settings_create_profile')),
          ),
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          child: Column(
            children: [
              for (final p in profiles)
                AppEntityTile(
                  leading: AppIconBadge(
                    icon: Icons.terminal_outlined,
                    color: p.isDefault
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                  ),
                  title: p.name,
                  subtitle: [
                    '${p.fontSize.toStringAsFixed(0)} px',
                    if (p.description.isNotEmpty) p.description,
                  ].join(' · '),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (p.isDefault &&
                          p.name.trim().toLowerCase() != 'default' &&
                          p.name.trim() != l10n.t('profiles_default_badge'))
                        StatusPill(
                          label: l10n.t('profiles_default_badge'),
                          color: scheme.primary,
                        ),
                      AnchoredMenuButton(
                        tooltip: l10n.t('edit'),
                        menuWidth: 190,
                        entries: [
                          AnchoredMenuItem(
                            label: l10n.t('edit'),
                            icon: Icons.edit_outlined,
                            onSelected: () async => editProfile(context, p),
                          ),
                          if (!p.isDefault)
                            AnchoredMenuItem(
                              label: l10n.t('settings_set_default'),
                              icon: Icons.star_outline,
                              onSelected: () async =>
                                  controller.setDefaultProfile(p.id),
                            ),
                          if (!p.isDefault)
                            AnchoredMenuItem(
                              label: l10n.t('delete'),
                              icon: Icons.delete_outline,
                              onSelected: () async {
                                final ok = await confirm(
                                  context,
                                  title: l10n.t('delete'),
                                  message: p.name,
                                  danger: true,
                                  confirmLabel: l10n.t('delete'),
                                );
                                if (ok) {
                                  await controller.deleteProfile(p.id);
                                }
                              },
                            ),
                        ],
                        child: const SizedBox(
                          width: 28,
                          height: 28,
                          child: Center(child: Icon(Icons.more_vert, size: 16)),
                        ),
                      ),
                    ],
                  ),
                ),
              if (profiles.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    l10n.t('settings_section_profiles'),
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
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
