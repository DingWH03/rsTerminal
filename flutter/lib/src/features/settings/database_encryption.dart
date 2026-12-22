import 'package:material_ui/material_ui.dart';

import '../../app/app_tokens.dart';

import '../../app/app_controller.dart';
import '../../shared/widgets.dart';

class DatabaseEncryptionSection extends StatelessWidget {
  const DatabaseEncryptionSection({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = controller.l10n;
    final enabled = controller.databaseEncrypted;
    final scheme = Theme.of(context).colorScheme;
    return SectionCard(
      title: l10n.t('settings_db_encryption_title'),
      subtitle: l10n.t('settings_db_encryption_desc'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                enabled ? Icons.lock_outline : Icons.lock_open_outlined,
                size: 18,
                color: enabled ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              StatusPill(
                label: l10n.t(
                  enabled
                      ? 'settings_db_encryption_on'
                      : 'settings_db_encryption_off',
                ),
                color: enabled
                    ? AppColors.of(context).success
                    : scheme.onSurfaceVariant,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (!enabled)
                FilledButton.icon(
                  onPressed: () =>
                      _showDialog(context, _DbEncryptionDialogMode.enable),
                  icon: const Icon(Icons.lock_outline, size: 16),
                  label: Text(l10n.t('settings_db_set_password')),
                )
              else ...[
                OutlinedButton.icon(
                  onPressed: () =>
                      _showDialog(context, _DbEncryptionDialogMode.change),
                  icon: const Icon(Icons.password_outlined, size: 16),
                  label: Text(l10n.t('settings_db_change_password')),
                ),
                OutlinedButton.icon(
                  onPressed: () =>
                      _showDialog(context, _DbEncryptionDialogMode.disable),
                  icon: const Icon(Icons.lock_open_outlined, size: 16),
                  label: Text(l10n.t('settings_db_disable')),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showDialog(
    BuildContext context,
    _DbEncryptionDialogMode mode,
  ) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          _DatabaseEncryptionDialog(controller: controller, mode: mode),
    );
  }
}

enum _DbEncryptionDialogMode { enable, change, disable }

class _DatabaseEncryptionDialog extends StatefulWidget {
  const _DatabaseEncryptionDialog({
    required this.controller,
    required this.mode,
  });

  final AppController controller;
  final _DbEncryptionDialogMode mode;

  @override
  State<_DatabaseEncryptionDialog> createState() =>
      _DatabaseEncryptionDialogState();
}

class _DatabaseEncryptionDialogState extends State<_DatabaseEncryptionDialog> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  String get _titleKey => switch (widget.mode) {
    _DbEncryptionDialogMode.enable => 'settings_db_password_title',
    _DbEncryptionDialogMode.change => 'settings_db_change_title',
    _DbEncryptionDialogMode.disable => 'settings_db_disable_title',
  };

  Future<void> _submit() async {
    final l10n = widget.controller.l10n;
    final needsCurrent = widget.mode != _DbEncryptionDialogMode.enable;
    final needsNew = widget.mode != _DbEncryptionDialogMode.disable;
    if (needsCurrent && _current.text.isEmpty) {
      setState(() => _error = l10n.t('settings_db_password_required'));
      return;
    }
    if (needsNew) {
      if (_new.text.isEmpty) {
        setState(() => _error = l10n.t('settings_db_password_required'));
        return;
      }
      if (_new.text != _confirm.text) {
        setState(() => _error = l10n.t('settings_db_password_mismatch'));
        return;
      }
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final bool ok;
    final String successKey;
    switch (widget.mode) {
      case _DbEncryptionDialogMode.enable:
        ok = await widget.controller.enableDatabaseEncryption(_new.text);
        successKey = 'settings_db_enabled_toast';
      case _DbEncryptionDialogMode.change:
        ok = await widget.controller.changeDatabasePassword(
          _current.text,
          _new.text,
        );
        successKey = 'settings_db_password_changed_toast';
      case _DbEncryptionDialogMode.disable:
        ok = await widget.controller.disableDatabaseEncryption(_current.text);
        successKey = 'settings_db_disabled_toast';
    }
    if (!mounted) return;
    if (ok) {
      messenger?.showSnackBar(SnackBar(content: Text(l10n.t(successKey))));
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
    final mode = widget.mode;
    return AlertDialog(
      title: Text(l10n.t(_titleKey)),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (mode == _DbEncryptionDialogMode.disable)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    l10n.t('settings_db_disable_message'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              if (mode != _DbEncryptionDialogMode.enable)
                LabeledField(
                  label: l10n.t('settings_db_current_password'),
                  child: TextField(
                    controller: _current,
                    autofocus: true,
                    obscureText: true,
                    enabled: !_busy,
                  ),
                ),
              if (mode != _DbEncryptionDialogMode.disable) ...[
                LabeledField(
                  label: l10n.t('settings_db_new_password'),
                  child: TextField(
                    controller: _new,
                    autofocus: mode == _DbEncryptionDialogMode.enable,
                    obscureText: true,
                    enabled: !_busy,
                  ),
                ),
                LabeledField(
                  label: l10n.t('settings_db_confirm_password'),
                  child: TextField(
                    controller: _confirm,
                    obscureText: true,
                    enabled: !_busy,
                    onSubmitted: (_) {
                      if (!_busy) _submit();
                    },
                  ),
                ),
              ],
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: scheme.error, fontSize: 12),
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
          style: mode == _DbEncryptionDialogMode.disable
              ? FilledButton.styleFrom(
                  backgroundColor: scheme.error,
                  foregroundColor: scheme.onError,
                )
              : null,
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  l10n.t(
                    mode == _DbEncryptionDialogMode.disable
                        ? 'settings_db_disable_action'
                        : 'save',
                  ),
                ),
        ),
      ],
    );
  }
}
