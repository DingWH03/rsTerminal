part of '../settings_page.dart';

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
                              width: 32,
                              height: 32,
                              child: Center(
                                child: Icon(Icons.more_vert, size: 18),
                              ),
                            ),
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
