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
