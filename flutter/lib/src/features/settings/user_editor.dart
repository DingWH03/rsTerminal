import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart';
import 'ssh_key_manager.dart';

Future<void> editUser(BuildContext context, UserData? existing) async {
  final controller = AppScope.of(context);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) =>
        _UserEditor(controller: controller, existing: existing),
  );
}

class _UserEditor extends StatefulWidget {
  const _UserEditor({required this.controller, required this.existing});
  final AppController controller;
  final UserData? existing;

  @override
  State<_UserEditor> createState() => _UserEditorState();
}

class _UserEditorState extends State<_UserEditor> {
  late final TextEditingController _name;
  late final TextEditingController _username;
  late final TextEditingController _password;
  String? _sshKeyId;
  bool _obscurePassword = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final user = widget.existing;
    _name = TextEditingController(text: user?.name ?? '');
    _username = TextEditingController(text: user?.username ?? '');
    _password = TextEditingController(text: user?.password ?? '');
    _sshKeyId = user?.sshKeyId;
  }

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  String? _validSelectedKeyId() {
    final id = _sshKeyId;
    if (id == null) return null;
    return widget.controller.sshKeys.any((key) => key.id == id) ? id : null;
  }

  Future<void> _save() async {
    final l10n = widget.controller.l10n;
    final name = _name.text.trim();
    final username = _username.text.trim();
    final password = _password.text.isEmpty ? null : _password.text;
    final keyId = _validSelectedKeyId();
    final existing = widget.existing;
    final hasSavedPassword = existing?.hasPassword ?? false;
    if (name.isEmpty || username.isEmpty) {
      setState(() => _error = l10n.t('auth_user_required'));
      return;
    }
    if (password == null && keyId == null && !hasSavedPassword) {
      setState(() => _error = l10n.t('auth_user_credentials_required'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final data = UserData(
      id: existing?.id ?? '',
      name: name,
      username: username,
      password: existing == null ? password : null,
      hasPassword: hasSavedPassword,
      sshKeyId: keyId,
    );
    var ok = await widget.controller.saveUser(data);
    if (ok && existing != null && password != null) {
      ok = await widget.controller.setUserPassword(existing.id, password);
    }
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = widget.controller.lastError ?? l10n.t('save_failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final keys = widget.controller.sshKeys;
    final selectedKeyId = _validSelectedKeyId();
    final selectedKey = widget.controller.sshKeyById(selectedKeyId);
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(
        widget.existing == null
            ? l10n.t('auth_user_new_title')
            : l10n.t('auth_user_edit_title'),
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LabeledField(
                label: l10n.t('auth_user_name'),
                child: TextField(controller: _name, autofocus: true),
              ),
              LabeledField(
                label: l10n.t('auth_user_username'),
                child: TextField(controller: _username),
              ),
              LabeledField(
                label: l10n.t('auth_user_password'),
                hint: (widget.existing?.hasPassword ?? false)
                    ? l10n.t('credential_saved_keep_empty_hint')
                    : l10n.t('auth_user_password_optional_hint'),
                child: TextField(
                  controller: _password,
                  obscureText: _obscurePassword,
                  decoration: InputDecoration(
                    suffixIcon: IconButton(
                      tooltip: l10n.t('auth_user_toggle_password'),
                      onPressed: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 18,
                      ),
                    ),
                  ),
                ),
              ),
              LabeledField(
                label: l10n.t('auth_user_method_key'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DropdownButtonFormField<String?>(
                      key: ValueKey('ssh-key-${selectedKeyId ?? 'none'}'),
                      initialValue: selectedKeyId,
                      decoration: const InputDecoration(),
                      items: [
                        DropdownMenuItem<String?>(
                          value: null,
                          child: Text(l10n.t('auth_user_key_none')),
                        ),
                        for (final key in keys)
                          DropdownMenuItem<String?>(
                            value: key.id,
                            child: Text(
                              '${key.name} · ${key.algorithm.toUpperCase()}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) => setState(() => _sshKeyId = value),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            selectedKey == null
                                ? l10n.t('auth_user_key_none_hint')
                                : selectedKey.fingerprint,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontFamily: selectedKey == null
                                  ? null
                                  : 'RsTerminalMono',
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () async {
                            await showSshKeyManagerDialog(context);
                            if (mounted) setState(() {});
                          },
                          icon: const Icon(Icons.key_outlined, size: 15),
                          label: Text(l10n.t('auth_user_manage_keys')),
                        ),
                      ],
                    ),
                  ],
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
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.t('save')),
        ),
      ],
    );
  }
}
