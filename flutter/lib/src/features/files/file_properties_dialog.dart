import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/l10n.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart';

/// Shows a combined properties dialog. Read-only metadata is always displayed;
/// Unix permission and owner/group controls appear only when the backend
/// reports that the current session is allowed to modify them.
Future<bool> showFilePropertiesDialog(
  BuildContext context, {
  required EntryInfoData info,
  Future<OpResult> Function(int mode)? onSetPermissions,
  Future<OpResult> Function(String owner, String group)? onSetOwner,
  Future<BigInt> Function()? onLoadDirectorySize,
}) async {
  final l10n = AppScope.l10n(context);
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => _FilePropertiesDialog(
      info: info,
      l10n: l10n,
      onSetPermissions: onSetPermissions,
      onSetOwner: onSetOwner,
      onLoadDirectorySize: onLoadDirectorySize,
    ),
  );
  return saved ?? false;
}

class _FilePropertiesDialog extends StatefulWidget {
  const _FilePropertiesDialog({
    required this.info,
    required this.l10n,
    this.onSetPermissions,
    this.onSetOwner,
    this.onLoadDirectorySize,
  });

  final EntryInfoData info;
  final L10n l10n;
  final Future<OpResult> Function(int mode)? onSetPermissions;
  final Future<OpResult> Function(String owner, String group)? onSetOwner;
  final Future<BigInt> Function()? onLoadDirectorySize;

  @override
  State<_FilePropertiesDialog> createState() => _FilePropertiesDialogState();
}

class _FilePropertiesDialogState extends State<_FilePropertiesDialog> {
  late int _mode;
  late final TextEditingController _octal;
  late final TextEditingController _owner;
  late final TextEditingController _group;
  bool _saving = false;
  bool _loadingSize = false;
  BigInt? _directorySize;
  String? _error;

  @override
  void initState() {
    super.initState();
    _mode = (widget.info.mode ?? 0) & 0xFFF;
    _octal = TextEditingController(text: _formatOctal(_mode));
    _owner = TextEditingController(text: widget.info.owner);
    _group = TextEditingController(text: widget.info.group);
    if (widget.info.kind == 'Folder' && widget.onLoadDirectorySize != null) {
      _loadingSize = true;
      unawaited(_loadDirectorySize());
    }
  }

  Future<void> _loadDirectorySize() async {
    try {
      final size = await widget.onLoadDirectorySize!();
      if (!mounted) return;
      setState(() {
        _directorySize = size;
        _loadingSize = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingSize = false);
    }
  }

  @override
  void dispose() {
    _octal.dispose();
    _owner.dispose();
    _group.dispose();
    super.dispose();
  }

  static String _formatOctal(int mode) {
    final value = mode & 0xFFF;
    final text = value.toRadixString(8);
    return text.padLeft(value > 0x1FF ? 4 : 3, '0');
  }

  static String _symbolic(int mode) {
    const bits = [
      (0x100, 'r'),
      (0x80, 'w'),
      (0x40, 'x'),
      (0x20, 'r'),
      (0x10, 'w'),
      (0x8, 'x'),
      (0x4, 'r'),
      (0x2, 'w'),
      (0x1, 'x'),
    ];
    final buf = StringBuffer();
    for (final (bit, char) in bits) {
      final set = mode & bit != 0;
      final special = switch (bit) {
        0x40 => mode & 0x800 != 0,
        0x8 => mode & 0x400 != 0,
        0x1 => mode & 0x200 != 0,
        _ => false,
      };
      if (!set) {
        buf.write(char == 'x' && special ? 'S' : '-');
      } else if (char == 'x' && special) {
        buf.write('s');
      } else {
        buf.write(char);
      }
    }
    return buf.toString();
  }

  void _toggleBit(int bit) {
    setState(() {
      _mode = (_mode & bit) != 0 ? _mode & ~bit : _mode | bit;
      _octal.text = _formatOctal(_mode);
      _error = null;
    });
  }

  void _onOctalChanged(String value) {
    final trimmed = value.trim();
    if (!RegExp(r'^[0-7]{1,4}$').hasMatch(trimmed)) return;
    final parsed = int.tryParse(trimmed, radix: 8);
    if (parsed == null) return;
    setState(() {
      _mode = parsed & 0xFFF;
      _error = null;
    });
  }

  Future<void> _save() async {
    final info = widget.info;
    final permissionsChanged =
        info.mode != null && _mode != (info.mode! & 0xFFF);
    final ownerChanged =
        info.canChown &&
        (_owner.text.trim() != info.owner || _group.text.trim() != info.group);
    if (!permissionsChanged && !ownerChanged) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (permissionsChanged && widget.onSetPermissions != null) {
        final res = await widget.onSetPermissions!(_mode);
        if (!res.ok) {
          if (mounted) {
            setState(() {
              _saving = false;
              _error = res.message ?? widget.l10n.t('save_failed');
            });
          }
          return;
        }
      }
      if (ownerChanged && widget.onSetOwner != null) {
        final res = await widget.onSetOwner!(
          _owner.text.trim(),
          _group.text.trim(),
        );
        if (!res.ok) {
          if (mounted) {
            setState(() {
              _saving = false;
              _error = res.message ?? widget.l10n.t('save_failed');
            });
          }
          return;
        }
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    final info = widget.info;
    final scheme = Theme.of(context).colorScheme;
    final hasUnixMeta = info.mode != null || info.permissions.isNotEmpty;
    return AlertDialog(
      title: Text(l10n.t('file_properties')),
      content: SizedBox(
        width: 430,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _infoRow(l10n.t('name'), info.name),
              _infoRow(l10n.t('dialog_type'), info.kind),
              _sizeRow(info, l10n),
              _infoRow(l10n.t('fm_col_modified'), info.modified),
              _infoRow(l10n.t('path'), info.path),
              if (hasUnixMeta) ...[
                const Divider(height: 18),
                Text(
                  l10n.t('file_permissions_section'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                if (info.canChmod) ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${_symbolic(_mode)} (${_formatOctal(_mode)})',
                          style: const TextStyle(
                            fontFamily: 'RsTerminalMono',
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 96,
                        child: TextField(
                          controller: _octal,
                          enabled: !_saving,
                          style: const TextStyle(
                            fontFamily: 'RsTerminalMono',
                            fontSize: 12,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: l10n.t('perm_octal'),
                            labelStyle: const TextStyle(fontSize: 11),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 7,
                            ),
                          ),
                          onChanged: _onOctalChanged,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      _permColumn(l10n.t('perm_owner'), 6),
                      _permColumn(l10n.t('perm_group'), 3),
                      _permColumn(l10n.t('perm_other'), 0),
                    ],
                  ),
                ] else
                  _infoRow(l10n.t('fm_col_permissions'), info.permissions),
                const SizedBox(height: 8),
                if (info.canChown)
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _owner,
                          enabled: !_saving,
                          style: const TextStyle(fontSize: 12),
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: l10n.t('fm_col_owner'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 7,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _group,
                          enabled: !_saving,
                          style: const TextStyle(fontSize: 12),
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: l10n.t('fm_col_group'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 7,
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                else ...[
                  _infoRow(l10n.t('fm_col_owner'), info.owner),
                  _infoRow(l10n.t('fm_col_group'), info.group),
                ],
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(fontSize: 11.5, color: scheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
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

  Widget _permColumn(String label, int shift) {
    return Expanded(
      child: Column(
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              _bitCell('r', 0x4 << shift),
              _bitCell('w', 0x2 << shift),
              _bitCell('x', 0x1 << shift),
            ],
          ),
        ],
      ),
    );
  }

  Widget _bitCell(String label, int bit) {
    final scheme = Theme.of(context).colorScheme;
    final on = (_mode & bit) != 0;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: _saving ? null : () => _toggleBit(bit),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                on ? Icons.check_box : Icons.check_box_outline_blank,
                size: 15,
                color: on ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 2),
              Text(
                label,
                style: const TextStyle(
                  fontFamily: 'RsTerminalMono',
                  fontSize: 10.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sizeRow(EntryInfoData info, L10n l10n) {
    if (info.kind == 'Folder' && widget.onLoadDirectorySize != null) {
      if (_loadingSize) {
        return _infoRowValue(
          l10n.t('fm_col_size'),
          Row(
            children: [
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 6),
              Text(
                l10n.t('calculating'),
                style: const TextStyle(fontSize: 11.5),
              ),
            ],
          ),
        );
      }
      if (_directorySize != null) {
        return _infoRow(l10n.t('fm_col_size'), formatBytes(_directorySize!));
      }
    }
    return _infoRow(l10n.t('fm_col_size'), formatBytes(info.size));
  }

  Widget _infoRow(String label, String value) => _infoRowValue(
    label,
    SelectableText(value, style: const TextStyle(fontSize: 11.5)),
  );

  Widget _infoRowValue(String label, Widget value) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 88,
          child: Text(
            label,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(child: value),
      ],
    ),
  );
}
