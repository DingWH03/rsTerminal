part of '../settings_page.dart';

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
