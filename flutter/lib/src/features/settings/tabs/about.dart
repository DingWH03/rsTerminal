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
        SectionCard(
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
        SectionCard(
          title: l10n.t('about_runtime'),
          child: Column(
            children: [
              _kv(l10n.t('about_platform'), caps.platform),
              _kv(l10n.t('about_config'), controller.configDir),
              _kv(l10n.t('about_home'), controller.homeDir),
              _kv(l10n.t('about_shell'), controller.defaultShell),
              _kv(
                l10n.t('about_local_terminal'),
                l10n.t(caps.localTerminal ? 'yes' : 'no'),
              ),
              _kv(l10n.t('about_ssh'), l10n.t(caps.ssh ? 'yes' : 'no')),
              _kv(l10n.t('about_serial'), l10n.t(caps.serial ? 'yes' : 'no')),
              _kv(l10n.t('about_ble'), l10n.t(caps.ble ? 'yes' : 'no')),
            ],
          ),
        ),
      ],
    );
  }

  Widget _kv(String key, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 120,
          child: Text(
            key,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(
          child: SelectableText(value, style: const TextStyle(fontSize: 11.5)),
        ),
      ],
    ),
  );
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
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(l10n.t('about_update_failed'))));
      return;
    }
    if (info == null) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(l10n.t('about_update_latest'))));
      return;
    }
    final openRelease = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.t('update_available_title')),
        content: SizedBox(
          width: 420,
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
