import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../rust/api/types.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/widgets.dart';

/// Key management panel embedded in the Users settings tab and in the key
/// manager dialog opened from the user editor.
class SshKeyListPanel extends StatelessWidget {
  const SshKeyListPanel({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            FilledButton.icon(
              onPressed: () => showGenerateSshKeyDialog(context),
              icon: const Icon(Icons.add, size: 16),
              label: Text(l10n.t('settings_ssh_keys_new')),
            ),
            OutlinedButton.icon(
              onPressed: () => showImportSshKeyFileDialog(context),
              icon: const Icon(Icons.file_open_outlined, size: 16),
              label: Text(l10n.t('settings_ssh_keys_import_file')),
            ),
            OutlinedButton.icon(
              onPressed: () => showImportSystemSshKeyDialog(context),
              icon: const Icon(Icons.key_outlined, size: 16),
              label: Text(l10n.t('settings_ssh_keys_import_system')),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (controller.sshKeys.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              l10n.t('settings_ssh_keys_empty'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          for (final key in controller.sshKeys)
            _SshKeyCard(controller: controller, sshKey: key),
      ],
    );
  }
}

class _SshKeyCard extends StatelessWidget {
  const _SshKeyCard({required this.controller, required this.sshKey});

  final AppController controller;
  final SshKeyData sshKey;

  List<AnchoredMenuEntry> _menuEntries(BuildContext context) {
    final l10n = controller.l10n;
    final inUse = controller.isSshKeyInUse(sshKey.id);
    return [
      AnchoredMenuItem(
        label: l10n.t('ssh_key_copy_public'),
        icon: Icons.copy_outlined,
        onSelected: () => unawaited(_copyPublicKey(context)),
      ),
      AnchoredMenuItem(
        label: l10n.t('rename'),
        icon: Icons.edit_outlined,
        onSelected: () => unawaited(showRenameSshKeyDialog(context, sshKey)),
      ),
      const AnchoredMenuDivider(),
      AnchoredMenuItem(
        label: l10n.t('ssh_key_export_file'),
        icon: Icons.save_alt_outlined,
        onSelected: () =>
            unawaited(showExportSshKeyDialog(context, sshKey, toSystem: false)),
      ),
      AnchoredMenuItem(
        label: l10n.t('ssh_key_export_system'),
        icon: Icons.folder_outlined,
        onSelected: () =>
            unawaited(showExportSshKeyDialog(context, sshKey, toSystem: true)),
      ),
      if (sshKey.encrypted &&
          (sshKey.passphraseSaved || sshKey.passphraseReady)) ...[
        const AnchoredMenuDivider(),
        AnchoredMenuItem(
          label: l10n.t('ssh_key_clear_passphrase'),
          icon: Icons.lock_open_outlined,
          onSelected: () => unawaited(_clearPassphrase(context)),
        ),
      ],
      const AnchoredMenuDivider(),
      AnchoredMenuItem(
        label: inUse ? l10n.t('ssh_key_delete_in_use') : l10n.t('delete'),
        icon: Icons.delete_outline,
        enabled: !inUse,
        onSelected: () => unawaited(_delete(context)),
      ),
    ];
  }

  Future<void> _copyPublicKey(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: sshKey.publicKey));
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(controller.l10n.t('ssh_key_public_copied'))),
    );
  }

  Future<void> _clearPassphrase(BuildContext context) async {
    final l10n = controller.l10n;
    final ok = await confirm(
      context,
      title: l10n.t('ssh_key_clear_passphrase'),
      message: l10n.t('ssh_key_clear_passphrase_confirm'),
      confirmLabel: l10n.t('ssh_key_clear_passphrase'),
    );
    if (ok) await controller.clearSshKeyPassphrase(sshKey.id);
  }

  Future<void> _delete(BuildContext context) async {
    final l10n = controller.l10n;
    final ok = await confirm(
      context,
      title: l10n.t('delete'),
      message: sshKey.name,
      danger: true,
      confirmLabel: l10n.t('delete'),
    );
    if (ok) await controller.deleteSshKey(sshKey.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final entries = _menuEntries(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onSecondaryTapDown: (details) => unawaited(
            showAnchoredMenuActionsAt(
              context,
              globalPosition: details.globalPosition,
              menuWidth: 190,
              entries: _menuEntries(context),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 7, 2, 7),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Icon(
                    Icons.vpn_key_outlined,
                    size: 16,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              sshKey.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (sshKey.encrypted) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: sshKey.passphraseSaved
                                    ? scheme.tertiaryContainer
                                    : scheme.errorContainer,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                l10n.t(
                                  sshKey.passphraseSaved
                                      ? 'ssh_key_passphrase_saved_badge'
                                      : 'ssh_key_passphrase_unsaved_badge',
                                ),
                                style: TextStyle(
                                  fontSize: 9.5,
                                  color: sshKey.passphraseSaved
                                      ? scheme.onTertiaryContainer
                                      : scheme.onErrorContainer,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '${sshKey.algorithm.toUpperCase()} · ${sshKey.fingerprint}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontFamily: 'RsTerminalMono',
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        sshKey.publicKey,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          fontFamily: 'RsTerminalMono',
                          color: scheme.onSurfaceVariant.withValues(alpha: .85),
                        ),
                      ),
                    ],
                  ),
                ),
                AnchoredMenuButton(
                  tooltip: l10n.t('edit'),
                  menuWidth: 190,
                  entries: entries,
                  child: const SizedBox(
                    width: 28,
                    height: 28,
                    child: Center(child: Icon(Icons.more_vert, size: 16)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showSshKeyManagerDialog(BuildContext context) async {
  final controller = AppScope.of(context);
  await showDialog<void>(
    context: context,
    builder: (context) {
      final l10n = controller.l10n;
      return AlertDialog(
        title: Row(
          children: [
            Expanded(child: Text(l10n.t('settings_ssh_keys_manage'))),
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        content: SizedBox(
          width: 620,
          height: 460,
          child: AnimatedBuilder(
            animation: controller,
            builder: (context, _) => SingleChildScrollView(
              child: SshKeyListPanel(controller: controller),
            ),
          ),
        ),
      );
    },
  );
}

Future<void> showGenerateSshKeyDialog(BuildContext context) async {
  final controller = AppScope.of(context);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _GenerateSshKeyDialog(controller: controller),
  );
}

class _GenerateSshKeyDialog extends StatefulWidget {
  const _GenerateSshKeyDialog({required this.controller});

  final AppController controller;

  @override
  State<_GenerateSshKeyDialog> createState() => _GenerateSshKeyDialogState();
}

class _GenerateSshKeyDialogState extends State<_GenerateSshKeyDialog> {
  final _name = TextEditingController();
  final _passphrase = TextEditingController();
  final _confirm = TextEditingController();
  String _algorithm = 'ed25519';
  bool _usePassphrase = false;
  bool _savePassphrase = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _passphrase.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = widget.controller.l10n;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = l10n.t('ssh_key_name_required'));
      return;
    }
    String? passphrase;
    if (_usePassphrase) {
      if (_passphrase.text.isEmpty) {
        setState(() => _error = l10n.t('ssh_key_passphrase_required'));
        return;
      }
      if (_passphrase.text != _confirm.text) {
        setState(() => _error = l10n.t('ssh_key_passphrase_mismatch'));
        return;
      }
      passphrase = _passphrase.text;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.controller.generateSshKey(
      name: name,
      algorithm: _algorithm,
      passphrase: passphrase,
      savePassphrase: _usePassphrase && _savePassphrase,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _error = widget.controller.lastError ?? l10n.t('save_failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(l10n.t('ssh_key_generate_title')),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LabeledField(
                label: l10n.t('ssh_key_name'),
                hint: l10n.t('ssh_key_name_hint'),
                child: TextField(controller: _name, autofocus: true),
              ),
              LabeledField(
                label: l10n.t('ssh_key_algorithm'),
                child: DropdownButtonFormField<String>(
                  initialValue: _algorithm,
                  decoration: const InputDecoration(),
                  items: [
                    DropdownMenuItem(
                      value: 'ed25519',
                      child: Text(l10n.t('ssh_key_algorithm_ed25519')),
                    ),
                    DropdownMenuItem(
                      value: 'rsa',
                      child: Text(l10n.t('ssh_key_algorithm_rsa')),
                    ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) =>
                            setState(() => _algorithm = value ?? 'ed25519'),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _usePassphrase,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _usePassphrase = value),
                title: Text(l10n.t('ssh_key_passphrase_toggle')),
                subtitle: Text(
                  l10n.t('ssh_key_passphrase_stored_hint'),
                  style: const TextStyle(fontSize: 10.5),
                ),
              ),
              if (_usePassphrase) ...[
                LabeledField(
                  label: l10n.t('ssh_key_passphrase'),
                  child: TextField(controller: _passphrase, obscureText: true),
                ),
                LabeledField(
                  label: l10n.t('ssh_key_passphrase_confirm'),
                  child: TextField(controller: _confirm, obscureText: true),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _savePassphrase,
                  onChanged: _busy
                      ? null
                      : (value) =>
                            setState(() => _savePassphrase = value ?? false),
                  title: Text(
                    l10n.t('ssh_key_save_passphrase'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _error!,
                    style: TextStyle(color: scheme.error, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.t('create')),
        ),
      ],
    );
  }
}

Future<void> showImportSshKeyFileDialog(BuildContext context) async {
  final controller = AppScope.of(context);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _ImportSshKeyDialog(controller: controller),
  );
}

class _ImportSshKeyDialog extends StatefulWidget {
  const _ImportSshKeyDialog({required this.controller});

  final AppController controller;

  @override
  State<_ImportSshKeyDialog> createState() => _ImportSshKeyDialogState();
}

class _ImportSshKeyDialogState extends State<_ImportSshKeyDialog> {
  final _name = TextEditingController();
  final _path = TextEditingController();
  final _passphrase = TextEditingController();
  bool _savePassphrase = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _path.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = widget.controller.l10n;
    final path = _path.text.trim();
    if (path.isEmpty) {
      setState(() => _error = l10n.t('ssh_key_import_path_required'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.controller.importSshKey(
      name: _name.text.trim(),
      path: path,
      passphrase: _passphrase.text.isEmpty ? null : _passphrase.text,
      savePassphrase: _passphrase.text.isNotEmpty && _savePassphrase,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _error = widget.controller.lastError ?? l10n.t('save_failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(l10n.t('ssh_key_import_title')),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LabeledField(
                label: l10n.t('ssh_key_name'),
                hint: l10n.t('ssh_key_import_name_optional'),
                child: TextField(controller: _name, autofocus: true),
              ),
              LabeledField(
                label: l10n.t('ssh_key_import_path'),
                hint: l10n.t('ssh_key_import_pair_hint'),
                child: TextField(
                  controller: _path,
                  style: const TextStyle(
                    fontFamily: 'RsTerminalMono',
                    fontSize: 12,
                  ),
                  decoration: InputDecoration(
                    hintText: l10n.t('ssh_key_import_path_hint'),
                  ),
                ),
              ),
              LabeledField(
                label: l10n.t('ssh_key_passphrase'),
                hint: l10n.t('ssh_key_import_passphrase_hint'),
                child: TextField(controller: _passphrase, obscureText: true),
              ),

              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: _savePassphrase,
                onChanged: _busy
                    ? null
                    : (value) =>
                          setState(() => _savePassphrase = value ?? false),
                title: Text(
                  l10n.t('ssh_key_save_passphrase'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _error!,
                    style: TextStyle(color: scheme.error, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.t('import')),
        ),
      ],
    );
  }
}

Future<void> showImportSystemSshKeyDialog(BuildContext context) async {
  final controller = AppScope.of(context);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _ImportSystemSshKeyDialog(controller: controller),
  );
}

class _ImportSystemSshKeyDialog extends StatefulWidget {
  const _ImportSystemSshKeyDialog({required this.controller});

  final AppController controller;

  @override
  State<_ImportSystemSshKeyDialog> createState() =>
      _ImportSystemSshKeyDialogState();
}

class _ImportSystemSshKeyDialogState extends State<_ImportSystemSshKeyDialog> {
  late final Future<List<SystemSshKeyData>> _future;
  final _name = TextEditingController();
  final _passphrase = TextEditingController();
  SystemSshKeyData? _selected;
  bool _savePassphrase = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _future = widget.controller.listSystemSshKeys();
  }

  @override
  void dispose() {
    _name.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = widget.controller.l10n;
    final selected = _selected;
    if (selected == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.controller.importSshKey(
      name: _name.text.trim(),
      path: selected.path,
      passphrase: _passphrase.text.isEmpty ? null : _passphrase.text,
      savePassphrase: _passphrase.text.isNotEmpty && _savePassphrase,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _error = widget.controller.lastError ?? l10n.t('save_failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(l10n.t('ssh_key_import_system_title')),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 230,
                child: FutureBuilder<List<SystemSshKeyData>>(
                  future: _future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      );
                    }
                    final items = snapshot.data ?? const <SystemSshKeyData>[];
                    if (items.isEmpty) {
                      return Center(
                        child: Text(
                          l10n.t('ssh_key_import_system_empty'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      );
                    }
                    return ListView.builder(
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        final selected = _selected?.path == item.path;
                        return Card(
                          margin: const EdgeInsets.only(bottom: 4),
                          color: selected
                              ? scheme.secondaryContainer
                              : scheme.surfaceContainerHigh,
                          child: ListTile(
                            dense: true,
                            selected: selected,
                            leading: Icon(
                              selected
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked,
                              size: 18,
                            ),
                            title: Text(
                              item.name,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              [
                                item.path,
                                if (item.fingerprint != null)
                                  item.fingerprint!
                                else
                                  l10n.t('ssh_key_import_system_no_public'),
                              ].join('\n'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontFamily: 'RsTerminalMono',
                              ),
                            ),
                            onTap: _busy
                                ? null
                                : () => setState(() {
                                    _selected = item;
                                    _name.text = item.name;
                                    _error = null;
                                  }),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 6),
              LabeledField(
                label: l10n.t('ssh_key_name'),
                hint: l10n.t('ssh_key_import_name_optional'),
                child: TextField(controller: _name),
              ),
              LabeledField(
                label: l10n.t('ssh_key_passphrase'),
                hint: l10n.t('ssh_key_import_passphrase_hint'),
                child: TextField(controller: _passphrase, obscureText: true),
              ),

              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: _savePassphrase,
                onChanged: _busy
                    ? null
                    : (value) =>
                          setState(() => _savePassphrase = value ?? false),
                title: Text(
                  l10n.t('ssh_key_save_passphrase'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _error!,
                    style: TextStyle(color: scheme.error, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          onPressed: _busy || _selected == null ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.t('import')),
        ),
      ],
    );
  }
}

Future<void> showRenameSshKeyDialog(
  BuildContext context,
  SshKeyData key,
) async {
  final controller = AppScope.of(context);
  await showDialog<void>(
    context: context,
    builder: (context) =>
        _RenameSshKeyDialog(controller: controller, sshKey: key),
  );
}

class _RenameSshKeyDialog extends StatefulWidget {
  const _RenameSshKeyDialog({required this.controller, required this.sshKey});

  final AppController controller;
  final SshKeyData sshKey;

  @override
  State<_RenameSshKeyDialog> createState() => _RenameSshKeyDialogState();
}

class _RenameSshKeyDialogState extends State<_RenameSshKeyDialog> {
  late final TextEditingController _name;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.sshKey.name);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = widget.controller.l10n;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = l10n.t('ssh_key_name_required'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.controller.renameSshKey(widget.sshKey.id, name);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _error = widget.controller.lastError ?? l10n.t('save_failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(l10n.t('ssh_key_rename_title')),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LabeledField(
              label: l10n.t('ssh_key_rename_hint'),
              child: TextField(
                controller: _name,
                autofocus: true,
                onSubmitted: (_) {
                  if (!_busy) _submit();
                },
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: scheme.error, fontSize: 12),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(l10n.t('save')),
        ),
      ],
    );
  }
}

Future<void> showExportSshKeyDialog(
  BuildContext context,
  SshKeyData key, {
  required bool toSystem,
}) async {
  final controller = AppScope.of(context);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _ExportSshKeyDialog(
      controller: controller,
      sshKey: key,
      toSystem: toSystem,
    ),
  );
}

class _ExportSshKeyDialog extends StatefulWidget {
  const _ExportSshKeyDialog({
    required this.controller,
    required this.sshKey,
    required this.toSystem,
  });

  final AppController controller;
  final SshKeyData sshKey;
  final bool toSystem;

  @override
  State<_ExportSshKeyDialog> createState() => _ExportSshKeyDialogState();
}

class _ExportSshKeyDialogState extends State<_ExportSshKeyDialog> {
  late final TextEditingController _target;
  bool _busy = false;
  String? _error;

  String get _defaultName {
    final cleaned = widget.sshKey.name
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return cleaned.isEmpty ? 'id_${widget.sshKey.algorithm}' : cleaned;
  }

  @override
  void initState() {
    super.initState();
    final name = _defaultName;
    _target = TextEditingController(text: widget.toSystem ? name : '~/$name');
  }

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  Future<void> _attempt(bool overwrite) async {
    final controller = widget.controller;
    final target = _target.text.trim();
    if (target.isEmpty) {
      setState(
        () => _error = widget.controller.l10n.t('ssh_key_export_path_required'),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = widget.toSystem
        ? await controller.exportSshKeyToSystem(
            widget.sshKey.id,
            target,
            overwrite: overwrite,
          )
        : await controller.exportSshKey(
            widget.sshKey.id,
            target,
            overwrite: overwrite,
          );
    if (!mounted) return;
    if (result.ok) {
      Navigator.of(context).pop();
      return;
    }
    final message = result.message ?? controller.l10n.t('save_failed');
    if (!overwrite && message.contains('already exists')) {
      setState(() => _busy = false);
      final l10n = controller.l10n;
      final ok = await confirm(
        context,
        title: l10n.t('ssh_key_export_overwrite_title'),
        message: l10n.t('ssh_key_export_overwrite_message'),
        confirmLabel: l10n.t('save'),
        danger: true,
      );
      if (ok && mounted) await _attempt(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(
        l10n.t(
          widget.toSystem
              ? 'ssh_key_export_system_title'
              : 'ssh_key_export_file_title',
        ),
      ),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LabeledField(
                label: l10n.t(
                  widget.toSystem
                      ? 'ssh_key_export_filename'
                      : 'ssh_key_export_path',
                ),
                hint: l10n.t('ssh_key_export_hint'),
                child: TextField(
                  controller: _target,
                  autofocus: true,
                  style: const TextStyle(
                    fontFamily: 'RsTerminalMono',
                    fontSize: 12,
                  ),
                  decoration: InputDecoration(
                    hintText: l10n.t(
                      widget.toSystem
                          ? 'ssh_key_export_filename_hint'
                          : 'ssh_key_export_path_hint',
                    ),
                  ),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _error!,
                    style: TextStyle(color: scheme.error, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          onPressed: _busy ? null : () => _attempt(false),
          child: _busy
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.t('export')),
        ),
      ],
    );
  }
}

/// Prompt for an encrypted SSH key passphrase before connecting.
///
/// Returns `true` when the key is unlocked or the user explicitly chose to
/// continue with password login; returns `false` when cancelled.
Future<bool> promptSshKeyPassphrase(
  BuildContext context,
  SshKeyData key, {
  required bool allowPasswordFallback,
}) async {
  final controller = AppScope.of(context);
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _SshKeyPassphraseDialog(
      controller: controller,
      sshKey: key,
      allowPasswordFallback: allowPasswordFallback,
    ),
  );
  return result ?? false;
}

class _SshKeyPassphraseDialog extends StatefulWidget {
  const _SshKeyPassphraseDialog({
    required this.controller,
    required this.sshKey,
    required this.allowPasswordFallback,
  });

  final AppController controller;
  final SshKeyData sshKey;
  final bool allowPasswordFallback;

  @override
  State<_SshKeyPassphraseDialog> createState() =>
      _SshKeyPassphraseDialogState();
}

class _SshKeyPassphraseDialogState extends State<_SshKeyPassphraseDialog> {
  final _passphrase = TextEditingController();
  bool _save = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    final l10n = widget.controller.l10n;
    if (_passphrase.text.isEmpty) {
      setState(() => _error = l10n.t('ssh_key_passphrase_prompt_required'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.controller.unlockSshKey(
      widget.sshKey.id,
      _passphrase.text,
      save: _save,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      final raw = widget.controller.lastError ?? '';
      setState(() {
        _busy = false;
        _error =
            raw.toLowerCase().contains('passphrase') ||
                raw.toLowerCase().contains('decrypt')
            ? l10n.t('ssh_key_passphrase_incorrect')
            : (raw.isEmpty ? l10n.t('ssh_key_passphrase_incorrect') : raw);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(l10n.t('ssh_key_passphrase_prompt_title')),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.t('ssh_key_passphrase_prompt_hint', {
                'name': widget.sshKey.name,
              }),
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 10),
            LabeledField(
              label: l10n.t('ssh_key_passphrase'),
              child: TextField(
                controller: _passphrase,
                autofocus: true,
                obscureText: true,
                enabled: !_busy,
                onSubmitted: (_) {
                  if (!_busy) _unlock();
                },
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _save,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _save = value ?? false),
              title: Text(
                l10n.t('ssh_key_save_passphrase'),
                style: const TextStyle(fontSize: 12),
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: scheme.error, fontSize: 12),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(l10n.t('cancel')),
        ),
        if (widget.allowPasswordFallback)
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(true),
            child: Text(l10n.t('ssh_key_passphrase_use_password')),
          ),
        FilledButton(
          onPressed: _busy ? null : _unlock,
          child: _busy
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.t('ok')),
        ),
      ],
    );
  }
}
