part of '../settings_page.dart';

class _UsersSettings extends StatelessWidget {
  const _UsersSettings({required this.controller});
  final AppController controller;

  String _authSummary(BuildContext context, UserData user) {
    final l10n = controller.l10n;
    final parts = <String>[];
    if (user.hasPassword || (user.password ?? '').isNotEmpty) {
      parts.add(l10n.t('auth_user_method_password'));
    }
    final key = controller.sshKeyById(user.sshKeyId);
    if (key != null) {
      parts.add('${l10n.t('auth_user_method_key')}: ${key.name}');
    }
    return parts.isEmpty ? l10n.t('auth_user_method_none') : parts.join(' + ');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      children: [
        AppSection(
          title: l10n.t('settings_tab_users'),
          icon: Icons.people_outline,
          trailing: FilledButton.icon(
            onPressed: () => editUser(context, null),
            icon: const Icon(Icons.add, size: 15),
            label: Text(l10n.t('settings_users_new')),
          ),
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          child: controller.users.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    l10n.t('settings_users_empty'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (final u in controller.users)
                      AppEntityTile(
                        leading: CircleAvatar(
                          radius: 13,
                          backgroundColor: scheme.secondaryContainer,
                          foregroundColor: scheme.onSecondaryContainer,
                          child: Text(
                            u.name.isEmpty
                                ? '?'
                                : u.name.substring(0, 1).toUpperCase(),
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                        title: u.name,
                        subtitle: '${u.username} · ${_authSummary(context, u)}',
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AppCompactIconButton(
                              tooltip: l10n.t('edit'),
                              icon: Icons.edit_outlined,
                              iconSize: 16,
                              size: 28,
                              onPressed: () => editUser(context, u),
                            ),
                            AppCompactIconButton(
                              tooltip: l10n.t('delete'),
                              icon: Icons.delete_outline,
                              iconSize: 16,
                              size: 28,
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
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        appSectionGap,
        AppSection(
          title: l10n.t('settings_ssh_keys_title'),
          subtitle: l10n.t('settings_ssh_keys_subtitle'),
          icon: Icons.key_outlined,
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          child: SshKeyListPanel(controller: controller),
        ),
      ],
    );
  }
}
