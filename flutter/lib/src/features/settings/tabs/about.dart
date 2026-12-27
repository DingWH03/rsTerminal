part of '../settings_page.dart';

class _AboutSettings extends StatelessWidget {
  const _AboutSettings({required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final caps = controller.capabilities;
    return ListView(
      children: [
        AppSection(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.terminal_rounded,
                    size: 42,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'RsTerminal',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${l10n.t('about_version')} ${controller.appVersion}',
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(l10n.t('about_placeholder')),
              if (controller.appVersion.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                _UpdateCheckButton(controller: controller),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        AppSection(
          title: l10n.t('about_runtime'),
          icon: Icons.memory_outlined,
          child: Column(
            children: [
              AppInfoRow(label: l10n.t('about_platform'), value: caps.platform),
              AppInfoRow(
                label: l10n.t('about_config'),
                value: controller.configDir,
              ),
              AppInfoRow(
                label: l10n.t('about_home'),
                value: controller.homeDir,
              ),
              AppInfoRow(
                label: l10n.t('about_shell'),
                value: controller.defaultShell,
              ),
              AppInfoRow(
                label: l10n.t('about_local_terminal'),
                value: l10n.t(caps.localTerminal ? 'yes' : 'no'),
              ),
              AppInfoRow(
                label: l10n.t('about_ssh'),
                value: l10n.t(caps.ssh ? 'yes' : 'no'),
              ),
              AppInfoRow(
                label: l10n.t('about_serial'),
                value: l10n.t(caps.serial ? 'yes' : 'no'),
              ),
              AppInfoRow(
                label: l10n.t('about_ble'),
                value: l10n.t(caps.ble ? 'yes' : 'no'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _UpdateCheckButton extends StatefulWidget {
  const _UpdateCheckButton({required this.controller});

  final AppController controller;

  @override
  State<_UpdateCheckButton> createState() => _UpdateCheckButtonState();
}

class _UpdateCheckButtonState extends State<_UpdateCheckButton> {
  bool _checking = false;

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    UpdateInfo? info;
    var failed = false;
    try {
      info = await widget.controller.checkForUpdates(throwOnError: true);
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    setState(() => _checking = false);
    final l10n = widget.controller.l10n;
    if (failed) {
      showAppToast(
        context,
        l10n.t('about_update_failed'),
        kind: AppToastKind.error,
      );
      return;
    }
    if (info == null) {
      showAppToast(context, l10n.t('about_update_latest'));
      return;
    }
    final openRelease = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AppDialogFrame(
        title: l10n.t('update_available_title'),
        maxWidth: 440,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.t('update_later')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.t('update_view')),
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.t('update_available_message', {'version': info!.version}),
            ),
            const SizedBox(height: 8),
            SelectableText(
              info.releaseUrl,
              style: const TextStyle(fontSize: 11.5),
            ),
          ],
        ),
      ),
    );
    if (openRelease == true && mounted) {
      await widget.controller.bridge.openExternalUrl(info.releaseUrl);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    return Row(
      children: [
        OutlinedButton.icon(
          onPressed: _checking ? null : _check,
          icon: _checking
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.system_update_alt, size: 16),
          label: Text(
            l10n.t(_checking ? 'about_update_checking' : 'about_check_update'),
          ),
        ),
      ],
    );
  }
}
