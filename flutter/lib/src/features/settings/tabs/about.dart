part of '../settings_page.dart';

const String _projectUrl = 'https://github.com/DingWH03/rsterm';
const String _releasesUrl = '$_projectUrl/releases';
const String _guideUrl = '$_projectUrl/blob/master/docs/user-guide/README.md';
const String _privacyUrl = '$_projectUrl/blob/master/PRIVACY.md';
const String _issuesUrl = '$_projectUrl/issues';
const String _securityUrl = '$_projectUrl/blob/master/SECURITY.md';

class _AboutSettings extends StatefulWidget {
  const _AboutSettings({required this.controller, this.onOpenMemory});
  final AppController controller;
  final VoidCallback? onOpenMemory;

  @override
  State<_AboutSettings> createState() => _AboutSettingsState();
}

class _AboutSettingsState extends State<_AboutSettings> {
  late Future<String?> _logPath;

  AppController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _logPath = controller.bridge.diagnosticsLogPath();
  }

  @override
  void didUpdateWidget(covariant _AboutSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, controller)) {
      _logPath = controller.bridge.diagnosticsLogPath();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final caps = controller.capabilities;
    final scheme = Theme.of(context).colorScheme;
    final version = controller.appVersion.trim();
    return ListView(
      key: const ValueKey('about-settings-scroll'),
      children: [
        AppSection(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(AppRadii.plate),
                    ),
                    child: Icon(
                      Icons.terminal_rounded,
                      size: 26,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'RsTerminal',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            height: 1.15,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.t('about_placeholder'),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            StatusPill(
                              label: version.isEmpty
                                  ? l10n.t('about_version')
                                  : '${l10n.t('about_version')} $version',
                              color: scheme.primary,
                            ),
                            if (caps.platform.trim().isNotEmpty)
                              StatusPill(
                                label: caps.platform,
                                color: scheme.onSurfaceVariant,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh.withValues(alpha: .55),
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.t('about_update_section'),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.t(
                        controller.prefs.checkUpdates
                            ? 'about_update_enabled'
                            : 'about_update_disabled',
                      ),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      l10n.t('about_update_privacy'),
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.35,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (version.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _UpdateCheckButton(controller: controller),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        AppSection(
          title: l10n.t('about_links_title'),
          icon: Icons.link_outlined,
          padding: const EdgeInsets.fromLTRB(6, 10, 6, 4),
          child: Column(
            children: [
              _AboutLinkRow(
                icon: Icons.code,
                title: l10n.t('about_link_repository'),
                onTap: () => _openAboutUrl(context, _projectUrl),
              ),
              _AboutLinkRow(
                icon: Icons.system_update_alt,
                title: l10n.t('about_link_releases'),
                onTap: () => _openAboutUrl(context, _releasesUrl),
              ),
              _AboutLinkRow(
                icon: Icons.menu_book_outlined,
                title: l10n.t('about_link_guide'),
                onTap: () => _openAboutUrl(context, _guideUrl),
              ),
              _AboutLinkRow(
                icon: Icons.privacy_tip_outlined,
                title: l10n.t('about_link_privacy'),
                onTap: () => _openAboutUrl(context, _privacyUrl),
              ),
              _AboutLinkRow(
                icon: Icons.bug_report_outlined,
                title: l10n.t('about_link_support'),
                onTap: () => _openAboutUrl(context, _issuesUrl),
              ),
              _AboutLinkRow(
                icon: Icons.verified_user_outlined,
                title: l10n.t('about_link_security'),
                onTap: () => _openAboutUrl(context, _securityUrl),
              ),
              _AboutLinkRow(
                icon: Icons.balance_outlined,
                title: l10n.t('about_link_licenses'),
                onTap: () {
                  registerBundledLicenses();
                  showLicensePage(
                    context: context,
                    applicationName: 'RsTerminal',
                    applicationVersion: version,
                    applicationLegalese: 'MIT License',
                    applicationIcon: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(
                        Icons.terminal_rounded,
                        size: 40,
                        color: scheme.primary,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        AppSection(
          title: l10n.t('about_diagnostics_title'),
          icon: Icons.health_and_safety_outlined,
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.t('about_diagnostics_desc'),
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              AppMessageBanner(
                message: l10n.t('about_diagnostics_privacy'),
                error: false,
                icon: Icons.privacy_tip_outlined,
              ),
              const SizedBox(height: 8),
              _DiagnosticsActions(controller: controller),
              if (widget.onOpenMemory != null) ...[
                const SizedBox(height: 6),
                const Divider(height: 1),
                const SizedBox(height: 4),
                AppSettingRow(
                  key: const ValueKey('open-memory-diagnostics'),
                  title: l10n.t('memory_diagnostics_title'),
                  subtitle: l10n.t('memory_diagnostics_subtitle'),
                  leading: AppIconBadge(
                    icon: Icons.memory_outlined,
                    color: scheme.primary,
                    size: 28,
                    iconSize: 16,
                  ),
                  trailing: Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 5,
                  ),
                  onTap: widget.onOpenMemory,
                ),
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
              FutureBuilder<String?>(
                future: _logPath,
                builder: (context, snapshot) => AppInfoRow(
                  label: l10n.t('about_logs'),
                  value: snapshot.data ?? '',
                ),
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
                label: l10n.t('about_database_encrypted'),
                value: l10n.t(controller.databaseEncrypted ? 'yes' : 'no'),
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

  Future<void> _openAboutUrl(BuildContext context, String url) async {
    final result = await controller.bridge.openExternalUrl(url);
    if (!context.mounted || result.ok) return;
    showAppToast(
      context,
      result.message ?? controller.l10n.t('about_open_link_failed'),
      kind: AppToastKind.error,
    );
  }
}

class _AboutLinkRow extends StatelessWidget {
  const _AboutLinkRow({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AppSettingRow(
      title: title,
      leading: AppIconBadge(
        icon: icon,
        color: scheme.primary,
        size: 26,
        iconSize: 15,
      ),
      trailing: Icon(
        Icons.chevron_right,
        size: 18,
        color: scheme.onSurfaceVariant,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      onTap: onTap,
    );
  }
}

class _DiagnosticsActions extends StatefulWidget {
  const _DiagnosticsActions({required this.controller});
  final AppController controller;

  @override
  State<_DiagnosticsActions> createState() => _DiagnosticsActionsState();
}

class _DiagnosticsActionsState extends State<_DiagnosticsActions> {
  bool _busy = false;

  Future<void> _copy() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final text = await collectDiagnostics(widget.controller);
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      showAppToast(
        context,
        widget.controller.l10n.t('about_diagnostics_copied'),
        kind: AppToastKind.success,
      );
    } catch (_) {
      if (!mounted) return;
      showAppToast(
        context,
        widget.controller.l10n.t('about_diagnostics_failed'),
        kind: AppToastKind.error,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final path = await exportDiagnostics(widget.controller);
      if (!mounted) return;
      final l10n = widget.controller.l10n;
      if (NativePlatform.instance.isAndroid) {
        await NativePlatform.instance.shareDiagnosticsFile(path);
        if (!mounted) return;
        showAppToast(
          context,
          l10n.t('about_diagnostics_shared'),
          kind: AppToastKind.success,
        );
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AppDialogFrame(
          title: l10n.t('about_diagnostics_exported_title'),
          maxWidth: 460,
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.t('ok')),
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.t('about_diagnostics_exported'),
                style: const TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(dialogContext)
                      .colorScheme
                      .surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
                child: SelectableText(
                  path,
                  style: const TextStyle(
                    fontFamily: 'RsTerminalMono',
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      showAppToast(
        context,
        widget.controller.l10n.t('about_diagnostics_failed'),
        kind: AppToastKind.error,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        OutlinedButton.icon(
          onPressed: _busy ? null : _copy,
          icon: const Icon(Icons.copy_all_outlined, size: 15),
          label: Text(
            l10n.t(_busy ? 'about_diagnostics_busy' : 'about_diagnostics_copy'),
          ),
        ),
        OutlinedButton.icon(
          onPressed: _busy ? null : _export,
          icon: const Icon(Icons.save_alt_outlined, size: 15),
          label: Text(
            l10n.t(
              _busy ? 'about_diagnostics_busy' : 'about_diagnostics_export',
            ),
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
    UpdateCheckResult result;
    try {
      result = await widget.controller.checkForUpdates();
    } catch (_) {
      result = const UpdateCheckResult.failed('Update check failed');
    }
    if (!mounted) return;
    setState(() => _checking = false);
    final l10n = widget.controller.l10n;
    if (result.isFailed) {
      showAppToast(
        context,
        l10n.t('about_update_failed'),
        kind: AppToastKind.error,
      );
      return;
    }
    if (!result.isAvailable) {
      showAppToast(context, l10n.t('about_update_latest'));
      return;
    }
    final info = result.info!;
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
            Text(l10n.t('update_available_message', {'version': info.version})),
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
