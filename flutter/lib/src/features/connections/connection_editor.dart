import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/models.dart';
import '../../app/platform_services.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart';

const _defaultSshPrompt =
    r'''printf "\033]7;file://%s%s\033\\" "$HOSTNAME" "$PWD"''';

Future<void> editConnection(
  BuildContext context,
  ConnectionData? existing,
) async {
  final controller = AppScope.of(context);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) =>
        _ConnectionEditorDialog(controller: controller, existing: existing),
  );
}

class _EnvRow {
  _EnvRow(String key, String value)
    : key = TextEditingController(text: key),
      value = TextEditingController(text: value);

  final TextEditingController key;
  final TextEditingController value;

  void dispose() {
    key.dispose();
    value.dispose();
  }
}

class _ForwardRow {
  _ForwardRow(PortForwardData forward)
    : kind = forward.kind.isEmpty ? 'local' : forward.kind,
      bindHost = TextEditingController(text: forward.bindHost),
      bindPort = TextEditingController(
        text: forward.bindPort == 0 ? '' : '${forward.bindPort}',
      ),
      targetHost = TextEditingController(text: forward.targetHost),
      targetPort = TextEditingController(
        text: forward.targetPort == 0 ? '' : '${forward.targetPort}',
      );

  String kind;
  final TextEditingController bindHost;
  final TextEditingController bindPort;
  final TextEditingController targetHost;
  final TextEditingController targetPort;

  void dispose() {
    bindHost.dispose();
    bindPort.dispose();
    targetHost.dispose();
    targetPort.dispose();
  }
}

class _ConnectionEditorDialog extends StatefulWidget {
  const _ConnectionEditorDialog({
    required this.controller,
    required this.existing,
  });

  final AppController controller;
  final ConnectionData? existing;

  @override
  State<_ConnectionEditorDialog> createState() =>
      _ConnectionEditorDialogState();
}

class _ConnectionEditorDialogState extends State<_ConnectionEditorDialog> {
  late ConnectionData _draft;
  late final TextEditingController _name;
  late final TextEditingController _shell;
  late final TextEditingController _workingDir;
  late final TextEditingController _sshHost;
  late final TextEditingController _sshPort;
  late final TextEditingController _sshUser;
  late final List<String> _proxyJumps;
  late final TextEditingController _sshPassword;
  late final TextEditingController _serialBaud;
  late final TextEditingController _serialPort;
  late final TextEditingController _bleDevice;
  final List<_EnvRow> _env = [];
  final List<_ForwardRow> _forwards = [];
  List<SerialPortData> _serialPorts = const [];
  List<String> _bleDevices = const [];
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final c = widget.existing;
    _draft = c ?? newConnection('local');
    if (c == null) {
      _draft = _draft.copyWith(
        shell: widget.controller.defaultShell,
        workingDir: widget.controller.homeDir,
        envVars: [
          const EnvVarData(key: 'TERM', value: 'xterm-256color'),
          const EnvVarData(key: 'COLORTERM', value: 'truecolor'),
          const EnvVarData(key: 'LC_ALL', value: 'en_US.UTF-8'),
        ],
      );
    } else if (c.envVars.isEmpty) {
      _draft = c.copyWith(envVars: _defaultEnv(c.connType));
    }
    _name = TextEditingController(text: _draft.name);
    _shell = TextEditingController(text: _draft.shell ?? '');
    _workingDir = TextEditingController(text: _draft.workingDir ?? '');
    _sshHost = TextEditingController(text: _draft.sshHost ?? '');
    _sshPort = TextEditingController(text: '${_draft.sshPort ?? 22}');
    _sshUser = TextEditingController(text: _draft.sshUser ?? '');
    _proxyJumps = [];
    for (final token
        in (_draft.proxyJump ?? '')
            .split(',')
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)) {
      final resolved = _jumpConnection(token);
      final normalized = resolved?.id ?? token;
      if (!_proxyJumps.contains(normalized)) {
        _proxyJumps.add(normalized);
      }
    }
    _sshPassword = TextEditingController(text: _draft.sshPassword ?? '');
    _serialBaud = TextEditingController(text: '${_draft.serialBaud ?? 115200}');
    _serialPort = TextEditingController(text: _draft.serialPort ?? '');
    _bleDevice = TextEditingController(text: _draft.bleDevice ?? '');
    for (final env in _draft.envVars) {
      _env.add(_EnvRow(env.key, env.value));
    }
    for (final forward in _draft.portForwards) {
      _forwards.add(_ForwardRow(forward));
    }
    _loadSerial();
  }

  List<EnvVarData> _defaultEnv(String type) {
    if (type == 'ssh') {
      return [
        const EnvVarData(key: 'TERM', value: 'xterm-256color'),
        const EnvVarData(key: 'LANG', value: 'en_US.UTF-8'),
        const EnvVarData(key: 'PROMPT_COMMAND', value: _defaultSshPrompt),
      ];
    }
    if (type == 'local') {
      return [
        const EnvVarData(key: 'TERM', value: 'xterm-256color'),
        const EnvVarData(key: 'COLORTERM', value: 'truecolor'),
        const EnvVarData(key: 'LC_ALL', value: 'en_US.UTF-8'),
      ];
    }
    return const [];
  }

  Future<void> _loadSerial() async {
    try {
      final ports = await widget.controller.bridge.serialPorts();
      if (!mounted) return;
      setState(() {
        _serialPorts = ports;
        if ((_draft.serialPort == null || _draft.serialPort!.isEmpty) &&
            ports.isNotEmpty) {
          _draft = _draft.copyWith(serialPort: ports.first.name);
          _serialPort.text = ports.first.name;
        }
      });
    } catch (_) {
      // Enumeration failure is non-fatal; the user can enter a path manually.
    }
  }

  Future<void> _scanBle() async {
    setState(() => _busy = true);
    try {
      if (NativePlatform.instance.isAndroid) {
        var statuses = await NativePlatform.instance.getPermissionStatuses();
        if (statuses['bluetooth'] != true) {
          statuses = await NativePlatform.instance.requestPermission(
            'bluetooth',
          );
        }
        if (statuses['bluetooth'] != true) {
          if (mounted) {
            setState(() => _busy = false);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  widget.controller.l10n.t('ble_permission_required'),
                ),
              ),
            );
          }
          return;
        }
      }
      final devices = await widget.controller.bridge.scanBle();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _bleDevices = devices;
      });
      if (devices.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.controller.l10n.t('scanning'))),
        );
        return;
      }
      final picked = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final d in devices)
                ListTile(
                  leading: const Icon(Icons.bluetooth),
                  title: Text(d),
                  onTap: () => Navigator.pop(context, d),
                ),
            ],
          ),
        ),
      );
      if (picked != null && mounted) {
        setState(() {
          _bleDevice.text = picked;
          _draft = _draft.copyWith(bleDevice: picked);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _shell.dispose();
    _workingDir.dispose();
    _sshHost.dispose();
    _sshPort.dispose();
    _sshUser.dispose();
    _sshPassword.dispose();
    _serialBaud.dispose();
    _serialPort.dispose();
    _bleDevice.dispose();
    for (final row in _env) {
      row.dispose();
    }
    for (final row in _forwards) {
      row.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final caps = widget.controller.capabilities;
    final types = <String>[
      if (caps.localTerminal) 'local',
      'ssh',
      if (caps.serial) 'serial',
      if (caps.ble) 'ble',
    ];
    final title = widget.existing == null
        ? l10n.t('dialog_new_connection')
        : l10n.t('dialog_edit_connection');

    return AlertDialog(
      insetPadding: const EdgeInsets.all(12),
      title: Row(
        children: [
          Expanded(child: Text(title)),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      content: SizedBox(
        width: math.min(560, MediaQuery.sizeOf(context).width - 88),
        height: math.min(540, MediaQuery.sizeOf(context).height - 200),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LabeledField(
                label: l10n.t('dialog_name'),
                hint: widget.existing == null
                    ? l10n.t('dialog_name_temporary_hint')
                    : null,
                child: TextField(
                  controller: _name,
                  autofocus: true,
                  decoration: const InputDecoration(),
                ),
              ),
              LabeledField(
                label: l10n.t('dialog_type'),
                child: SegmentedButton<String>(
                  segments: [
                    for (final t in types)
                      ButtonSegment(
                        value: t,
                        icon: Icon(connectionIcon(t), size: 16),
                        label: Text(_typeLabel(l10n, t)),
                      ),
                  ],
                  selected: {_draft.connType},
                  onSelectionChanged: (values) {
                    final type = values.first;
                    setState(() {
                      _draft = _draft.copyWith(
                        connType: type,
                        envVars: _draft.envVars.isEmpty
                            ? _defaultEnv(type)
                            : _collectEnv(),
                      );
                    });
                    if (type == 'serial' && _serialPorts.isEmpty) {
                      _loadSerial();
                    }
                  },
                ),
              ),
              const SizedBox(height: 6),
              if (_draft.connType == 'local') ..._localFields(l10n),
              if (_draft.connType == 'ssh') ..._sshFields(l10n),
              if (_draft.connType == 'serial') ..._serialFields(l10n),
              if (_draft.connType == 'ble') ..._bleFields(l10n),
              LabeledField(
                label: l10n.t('dialog_profile'),
                child: DropdownButtonFormField<String?>(
                  initialValue: _draft.profileId,
                  decoration: const InputDecoration(),
                  items: [
                    DropdownMenuItem(
                      value: null,
                      child: Text(l10n.t('dialog_profile_default')),
                    ),
                    for (final p in widget.controller.profiles)
                      DropdownMenuItem(value: p.id, child: Text(p.name)),
                  ],
                  onChanged: (v) =>
                      setState(() => _draft = _draft.copyWith(profileId: v)),
                ),
              ),
              if (_draft.connType == 'local' || _draft.connType == 'ssh')
                _envEditor(l10n),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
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
        if (widget.existing == null)
          Tooltip(
            message: l10n.t('dialog_connect_only_tooltip'),
            child: OutlinedButton(
              onPressed: _busy ? null : _connectTemporary,
              child: Text(l10n.t('connect')),
            ),
          ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(l10n.t('save')),
        ),
      ],
    );
  }

  String _typeLabel(dynamic l10n, String type) => switch (type) {
    'local' => l10n.t('filter_local'),
    'ssh' => l10n.t('filter_ssh'),
    'serial' => l10n.t('filter_serial'),
    _ => l10n.t('filter_ble'),
  };

  List<Widget> _localFields(dynamic l10n) => [
    LabeledField(
      label: l10n.t('dialog_shell'),
      child: TextField(controller: _shell),
    ),
    LabeledField(
      label: l10n.t('dialog_working_dir'),
      child: TextField(controller: _workingDir),
    ),
  ];

  List<Widget> _sshFields(dynamic l10n) => [
    LabeledField(
      label: l10n.t('dialog_host'),
      child: TextField(controller: _sshHost),
    ),
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: LabeledField(
            label: l10n.t('dialog_port'),
            child: TextField(
              controller: _sshPort,
              keyboardType: TextInputType.number,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: LabeledField(
            label: l10n.t('dialog_auth_user'),
            child: DropdownButtonFormField<String?>(
              initialValue: _draft.authUserId,
              decoration: const InputDecoration(),
              items: [
                DropdownMenuItem(
                  value: null,
                  child: Text(l10n.t('dialog_auth_user_none')),
                ),
                for (final u in widget.controller.users)
                  DropdownMenuItem(
                    value: u.id,
                    child: Text('${u.name} (${u.username})'),
                  ),
              ],
              onChanged: (v) {
                setState(() {
                  _draft = _draft.copyWith(authUserId: v);
                  final user = widget.controller.userById(v);
                  if (user != null) {
                    _sshUser.text = user.username;
                  }
                });
              },
            ),
          ),
        ),
      ],
    ),
    LabeledField(
      label: l10n.t('dialog_user'),
      child: TextField(controller: _sshUser),
    ),
    LabeledField(
      label: l10n.t('dialog_proxy_jump'),
      hint: l10n.t('dialog_proxy_jump_hint'),
      child: _proxyJumpEditor(l10n),
    ),
    LabeledField(
      label: l10n.t('dialog_password'),
      hint: (_draft.hasSshPassword && widget.existing != null)
          ? l10n.t('credential_saved_keep_empty_hint')
          : l10n.t('dialog_ssh_password_hint'),
      child: TextField(controller: _sshPassword, obscureText: true),
    ),
    _forwardEditor(l10n),
  ];

  List<Widget> _serialFields(dynamic l10n) => [
    LabeledField(
      label: l10n.t('dialog_device'),
      child: Row(
        children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue:
                  (_serialPorts.any((p) => p.name == _draft.serialPort))
                  ? _draft.serialPort
                  : null,
              decoration: const InputDecoration(),
              items: [
                for (final p in _serialPorts)
                  DropdownMenuItem(value: p.name, child: Text(p.label)),
              ],
              onChanged: (v) =>
                  setState(() => _draft = _draft.copyWith(serialPort: v)),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: l10n.t('refresh'),
            onPressed: _loadSerial,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
    ),
    LabeledField(
      label: l10n.t('dialog_baud_rate'),
      child: TextField(
        controller: _serialBaud,
        keyboardType: TextInputType.number,
      ),
    ),
  ];

  List<Widget> _bleFields(dynamic l10n) => [
    LabeledField(
      label: l10n.t('dialog_device_name'),
      hint: _bleDevices.isEmpty
          ? l10n.t('dialog_ble_scan_hint')
          : '${_bleDevices.length} devices',
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _bleDevice,
              onChanged: (v) =>
                  setState(() => _draft = _draft.copyWith(bleDevice: v)),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _scanBle,
            icon: _busy
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.bluetooth_searching, size: 16),
            label: Text(l10n.t('dialog_scan_devices')),
          ),
        ],
      ),
    ),
  ];

  ConnectionData? _jumpConnection(String token) {
    for (final connection in widget.controller.connections) {
      if (connection.connType == 'ssh' &&
          (connection.id == token || connection.name == token)) {
        return connection;
      }
    }
    return null;
  }

  bool _jumpReferenceLeadsTo(
    String token,
    String targetConnectionId,
    Set<String> visited,
  ) {
    final connection = _jumpConnection(token);
    if (connection == null) return false;
    if (connection.id == targetConnectionId) return true;
    if (!visited.add(connection.id)) return false;
    for (final next
        in (connection.proxyJump ?? '')
            .split(',')
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)) {
      if (_jumpReferenceLeadsTo(next, targetConnectionId, visited)) {
        return true;
      }
    }
    return false;
  }

  bool _wouldCreateProxyCycle(String candidateId) {
    final currentId = widget.existing?.id ?? _draft.id;
    if (currentId.isEmpty) return false;
    return _jumpReferenceLeadsTo(candidateId, currentId, <String>{});
  }

  Widget _proxyJumpEditor(dynamic l10n) {
    final currentId = widget.existing?.id ?? _draft.id;
    final selected = _proxyJumps.toSet();
    final candidates = widget.controller.connections.where((connection) {
      if (connection.connType != 'ssh') return false;
      if (connection.id.isEmpty || connection.id == currentId) return false;
      if (selected.contains(connection.id)) return false;
      return !_wouldCreateProxyCycle(connection.id);
    }).toList();
    final hasLegacy = _proxyJumps.any(
      (token) => _jumpConnection(token) == null,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < _proxyJumps.length; index++)
          Row(
            children: [
              SizedBox(width: 22, child: Text('${index + 1}.')),
              Icon(
                _jumpConnection(_proxyJumps[index]) == null
                    ? Icons.warning_amber_rounded
                    : Icons.alt_route,
                size: 16,
                color: _jumpConnection(_proxyJumps[index]) == null
                    ? Theme.of(context).colorScheme.error
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _jumpConnection(_proxyJumps[index]) == null
                      ? _proxyJumps[index]
                      : '${_jumpConnection(_proxyJumps[index])!.name} '
                            '(${_jumpConnection(_proxyJumps[index])!.sshHost ?? ''}:'
                            '${_jumpConnection(_proxyJumps[index])!.sshPort ?? 22})',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: l10n.t('delete'),
                onPressed: () => setState(() => _proxyJumps.removeAt(index)),
                icon: const Icon(Icons.remove_circle_outline, size: 18),
              ),
            ],
          ),
        DropdownButtonFormField<String?>(
          key: ValueKey('proxy-jump-add-${_proxyJumps.length}'),
          initialValue: null,
          decoration: const InputDecoration(),
          items: [
            DropdownMenuItem(
              value: null,
              child: Text(l10n.t('dialog_proxy_jump_add')),
            ),
            for (final connection in candidates)
              DropdownMenuItem(
                value: connection.id,
                child: Text(
                  '${connection.name} '
                  '(${connection.sshHost ?? ''}:${connection.sshPort ?? 22})',
                ),
              ),
          ],
          onChanged: candidates.isEmpty
              ? null
              : (value) {
                  if (value != null && !_proxyJumps.contains(value)) {
                    setState(() => _proxyJumps.add(value));
                  }
                },
        ),
        if (hasLegacy)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              l10n.t('dialog_proxy_jump_legacy'),
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 12,
              ),
            ),
          ),
      ],
    );
  }

  Widget _forwardEditor(dynamic l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.t('dialog_port_forwards'),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () => setState(() {
                _forwards.add(
                  _ForwardRow(
                    const PortForwardData(
                      kind: 'local',
                      bindHost: '127.0.0.1',
                      bindPort: 0,
                      targetHost: '',
                      targetPort: 0,
                    ),
                  ),
                );
              }),
              icon: const Icon(Icons.add, size: 16),
              label: Text(l10n.t('dialog_forward_add')),
            ),
          ],
        ),
        for (var i = 0; i < _forwards.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 104,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey(_forwards[i]),
                        initialValue: _forwards[i].kind,
                        isDense: true,
                        decoration: const InputDecoration(),
                        items: [
                          DropdownMenuItem(
                            value: 'local',
                            child: Text(l10n.t('dialog_forward_local')),
                          ),
                          DropdownMenuItem(
                            value: 'remote',
                            child: Text(l10n.t('dialog_forward_remote')),
                          ),
                          DropdownMenuItem(
                            value: 'dynamic',
                            child: Text(l10n.t('dialog_forward_dynamic')),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => _forwards[i].kind = v);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: _forwards[i].bindHost,
                        decoration: InputDecoration(
                          hintText: l10n.t('dialog_forward_bind_host'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 72,
                      child: TextField(
                        controller: _forwards[i].bindPort,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          hintText: l10n.t('dialog_forward_port'),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() {
                        _forwards.removeAt(i).dispose();
                      }),
                      icon: const Icon(Icons.remove_circle_outline, size: 18),
                    ),
                  ],
                ),
                if (_forwards[i].kind != 'dynamic')
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _forwards[i].targetHost,
                            decoration: InputDecoration(
                              hintText: l10n.t('dialog_forward_target_host'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 104,
                          child: TextField(
                            controller: _forwards[i].targetPort,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              hintText: l10n.t('dialog_forward_target_port'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _envEditor(dynamic l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.t('dialog_env_vars'),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () => setState(() => _env.add(_EnvRow('', ''))),
              icon: const Icon(Icons.add, size: 16),
              label: Text(l10n.t('dialog_env_add')),
            ),
          ],
        ),
        for (var i = 0; i < _env.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _env[i].key,
                    decoration: const InputDecoration(hintText: 'KEY'),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _env[i].value,
                    decoration: const InputDecoration(hintText: 'value'),
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() {
                    _env.removeAt(i).dispose();
                  }),
                  icon: const Icon(Icons.remove_circle_outline, size: 18),
                ),
              ],
            ),
          ),
      ],
    );
  }

  List<EnvVarData> _collectEnv() => [
    for (final row in _env)
      if (row.key.text.trim().isNotEmpty)
        EnvVarData(key: row.key.text.trim(), value: row.value.text),
  ];

  ConnectionData? _collectDraft({
    required bool forSave,
    bool includePassword = true,
  }) {
    final l10n = widget.controller.l10n;
    if (forSave && _name.text.trim().isEmpty) {
      setState(() => _error = l10n.t('dialog_name'));
      return null;
    }
    final portText = _sshPort.text.trim();
    final port = portText.isEmpty ? 22 : int.tryParse(portText);
    if (port == null || port < 1 || port > 65535) {
      setState(() => _error = l10n.t('dialog_port_invalid'));
      return null;
    }
    final forwards = <PortForwardData>[];
    for (final row in _forwards) {
      final bindPort = int.tryParse(row.bindPort.text.trim());
      if (bindPort == null || bindPort < 1 || bindPort > 65535) {
        setState(() => _error = l10n.t('dialog_forward_invalid'));
        return null;
      }
      final targetPort = int.tryParse(row.targetPort.text.trim()) ?? 0;
      if (row.kind != 'dynamic' &&
          (row.targetHost.text.trim().isEmpty ||
              targetPort < 1 ||
              targetPort > 65535)) {
        setState(() => _error = l10n.t('dialog_forward_invalid'));
        return null;
      }
      forwards.add(
        PortForwardData(
          kind: row.kind,
          bindHost: row.bindHost.text.trim().isEmpty
              ? '127.0.0.1'
              : row.bindHost.text.trim(),
          bindPort: bindPort,
          targetHost: row.kind == 'dynamic' ? '' : row.targetHost.text.trim(),
          targetPort: row.kind == 'dynamic' ? 0 : targetPort,
        ),
      );
    }
    final baud = int.tryParse(_serialBaud.text.trim()) ?? 115200;
    return _draft.copyWith(
      name: _name.text.trim(),
      shell: _shell.text.trim().isEmpty ? null : _shell.text.trim(),
      workingDir: _workingDir.text.trim().isEmpty
          ? null
          : _workingDir.text.trim(),
      sshHost: _sshHost.text.trim().isEmpty ? null : _sshHost.text.trim(),
      sshPort: port,
      sshUser: _sshUser.text.trim().isEmpty ? null : _sshUser.text.trim(),
      proxyJump: _proxyJumps.isEmpty ? '' : _proxyJumps.join(','),
      portForwards: forwards,
      sshPassword: includePassword && _sshPassword.text.isNotEmpty
          ? _sshPassword.text
          : null,
      serialBaud: baud,
      bleDevice: _bleDevice.text.trim().isEmpty ? null : _bleDevice.text.trim(),
      envVars: _collectEnv(),
    );
  }

  bool _validateDraft(ConnectionData data, {required bool forSave}) {
    final l10n = widget.controller.l10n;
    if (data.connType == 'ssh') {
      if ((data.sshHost ?? '').isEmpty) {
        setState(() => _error = l10n.t('dialog_host'));
        return false;
      }
      if (forSave && data.authUserId == null && (data.sshUser ?? '').isEmpty) {
        setState(() => _error = l10n.t('dialog_user'));
        return false;
      }
      final currentId = widget.existing?.id ?? data.id;
      final seen = <String>{};
      for (final token in _proxyJumps) {
        final jump = _jumpConnection(token);
        if (jump == null) continue;
        if (currentId.isNotEmpty && jump.id == currentId) {
          setState(() => _error = l10n.t('dialog_proxy_jump_self'));
          return false;
        }
        if (!seen.add(jump.id)) {
          setState(() => _error = l10n.t('dialog_proxy_jump_duplicate'));
          return false;
        }
        if (currentId.isNotEmpty &&
            _jumpReferenceLeadsTo(jump.id, currentId, <String>{})) {
          setState(() => _error = l10n.t('dialog_proxy_jump_cycle'));
          return false;
        }
      }
    }
    if (forSave &&
        data.connType == 'serial' &&
        (data.serialPort ?? '').isEmpty) {
      setState(() => _error = l10n.t('dialog_device'));
      return false;
    }
    if (!forSave &&
        data.connType == 'serial' &&
        (data.serialPort ?? '').isEmpty) {
      setState(() => _error = l10n.t('dialog_device'));
      return false;
    }
    if (forSave && data.connType == 'ble' && (data.bleDevice ?? '').isEmpty) {
      setState(() => _error = l10n.t('dialog_device_name'));
      return false;
    }
    if (!forSave && data.connType == 'ble' && (data.bleDevice ?? '').isEmpty) {
      setState(() => _error = l10n.t('dialog_device_name'));
      return false;
    }
    return true;
  }

  Future<void> _save() async {
    final existing = widget.existing;
    final newPassword = _sshPassword.text.isEmpty ? null : _sshPassword.text;
    final data = _collectDraft(
      forSave: true,
      includePassword: existing == null,
    );
    if (data == null || !_validateDraft(data, forSave: true)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    var ok = await widget.controller.saveConnection(data);
    if (ok && existing != null && newPassword != null) {
      ok = await widget.controller.setConnectionPassword(
        existing.id,
        newPassword,
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() => _error = widget.controller.lastError);
    }
  }

  Future<void> _connectTemporary() async {
    final l10n = widget.controller.l10n;
    var data = _collectDraft(forSave: false);
    if (data == null || !_validateDraft(data, forSave: false)) return;
    if (data.connType == 'ssh' &&
        data.authUserId == null &&
        ((data.sshUser ?? '').isEmpty || (data.sshPassword ?? '').isEmpty)) {
      final creds = await showDialog<_TemporaryCredentials>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _TemporaryCredentialsDialog(
          controller: widget.controller,
          initialUsername: data!.sshUser ?? '',
          initialPassword: data.sshPassword ?? '',
        ),
      );
      if (creds == null || !mounted) return;
      data = data.copyWith(
        sshUser: creds.username,
        sshPassword: creds.password.isEmpty ? null : creds.password,
      );
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final id = await widget.controller.connectTemporary(data);
    if (!mounted) return;
    setState(() => _busy = false);
    if (id != null) {
      Navigator.of(context).pop();
    } else {
      setState(() => _error = widget.controller.lastError ?? l10n.t('connect'));
    }
  }
}

class _TemporaryCredentials {
  const _TemporaryCredentials({required this.username, required this.password});

  final String username;
  final String password;
}

class _TemporaryCredentialsDialog extends StatefulWidget {
  const _TemporaryCredentialsDialog({
    required this.controller,
    required this.initialUsername,
    required this.initialPassword,
  });

  final AppController controller;
  final String initialUsername;
  final String initialPassword;

  @override
  State<_TemporaryCredentialsDialog> createState() =>
      _TemporaryCredentialsDialogState();
}

class _TemporaryCredentialsDialogState
    extends State<_TemporaryCredentialsDialog> {
  late final TextEditingController _username;
  late final TextEditingController _password;
  String? _error;

  @override
  void initState() {
    super.initState();
    _username = TextEditingController(text: widget.initialUsername);
    _password = TextEditingController(text: widget.initialPassword);
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    final l10n = widget.controller.l10n;
    final username = _username.text.trim();
    if (username.isEmpty) {
      setState(() => _error = l10n.t('temporary_username_required'));
      return;
    }
    Navigator.of(
      context,
    ).pop(_TemporaryCredentials(username: username, password: _password.text));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(l10n.t('temporary_credentials_title')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.t('temporary_credentials_hint'),
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 10),
            LabeledField(
              label: l10n.t('dialog_user'),
              child: TextField(
                controller: _username,
                autofocus: true,
                onSubmitted: (_) => _submit(),
              ),
            ),
            LabeledField(
              label: l10n.t('dialog_password'),
              hint: l10n.t('temporary_password_hint'),
              child: TextField(
                controller: _password,
                obscureText: true,
                onSubmitted: (_) => _submit(),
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
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.t('connect'))),
      ],
    );
  }
}
