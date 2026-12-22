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
