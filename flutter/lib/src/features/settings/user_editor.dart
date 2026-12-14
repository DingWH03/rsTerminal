import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/models.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart';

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
  late UserData _draft;
  late final TextEditingController _name;
  late final TextEditingController _username;
  late final TextEditingController _password;
  late final TextEditingController _key;
  late final TextEditingController _passphrase;

  @override
  void initState() {
    super.initState();
    _draft = widget.existing ?? newUser();
    _name = TextEditingController(text: _draft.name);
    _username = TextEditingController(text: _draft.username);
    _password = TextEditingController(text: _draft.password ?? '');
    _key = TextEditingController(text: _draft.privateKey ?? '');
    _passphrase = TextEditingController(text: _draft.keyPassphrase ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _password.dispose();
    _key.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final keyMode = _draft.authMethod == 'private_key';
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
                label: l10n.t('auth_user_method'),
                child: SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: 'password',
                      label: Text(l10n.t('auth_user_method_password')),
                    ),
                    ButtonSegment(
                      value: 'private_key',
                      label: Text(l10n.t('auth_user_method_key')),
                    ),
                  ],
                  selected: {_draft.authMethod},
                  onSelectionChanged: (v) => setState(
                    () => _draft = _draft.copyWith(authMethod: v.first),
                  ),
                ),
              ),
              if (!keyMode)
                LabeledField(
                  label: l10n.t('auth_user_password'),
                  child: TextField(controller: _password, obscureText: true),
                )
              else ...[
                LabeledField(
                  label: l10n.t('auth_user_private_key'),
                  child: TextField(
                    controller: _key,
                    minLines: 6,
                    maxLines: 10,
                    style: const TextStyle(
                      fontFamily: 'RsTerminalMono',
                      fontSize: 12,
                    ),
                    decoration: InputDecoration(
                      hintText: l10n.t('auth_user_key_hint'),
                    ),
                  ),
                ),
                LabeledField(
                  label: l10n.t('auth_user_key_passphrase'),
                  child: TextField(controller: _passphrase, obscureText: true),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(
          onPressed: () async {
            final canSave =
                _name.text.trim().isNotEmpty &&
                _username.text.trim().isNotEmpty &&
                (keyMode
                    ? _key.text.trim().isNotEmpty
                    : _password.text.isNotEmpty);
            if (!canSave) return;
            final data = _draft.copyWith(
              name: _name.text.trim(),
              username: _username.text.trim(),
              password: keyMode ? null : _password.text,
              privateKey: keyMode ? _key.text : null,
              keyPassphrase: keyMode ? _passphrase.text : null,
            );
            final ok = await widget.controller.saveUser(data);
            if (ok && context.mounted) Navigator.of(context).pop();
          },
          child: Text(l10n.t('save')),
        ),
      ],
    );
  }
}
