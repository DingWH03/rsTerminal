import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart';
import 'file_entry_tile.dart';
import 'file_properties_dialog.dart';
import 'text_editor_dialog.dart';

class SidebarFilesView extends StatefulWidget {
  const SidebarFilesView({super.key});

  @override
  State<SidebarFilesView> createState() => _SidebarFilesViewState();
}

class _SidebarFilesViewState extends State<SidebarFilesView> {
  Timer? _timer;
  Timer? _externalTimer;
  bool _externalPolling = false;
  final Set<String> _promptedExternal = {};
  String? _sessionId;
  int _revision = -1;
  SessionFilesData? _data;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _poll());
    _externalTimer = Timer.periodic(
      const Duration(milliseconds: 700),
      (_) => _pollExternalOpens(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _externalTimer?.cancel();
    super.dispose();
  }

  void _poll() {
    if (!mounted) return;
    final controller = AppScope.of(context);
    final id = controller.activeSessionId;
    if (id == null) {
      _revision = -1;
      if (_data != null) setState(() => _data = null);
      return;
    }
    if (_sessionId != id) {
      _sessionId = id;
      _data = null;
      _revision = -1;
    }
    try {
      final revision = controller.bridge.terminalFilesRevision(id);
      if (_data != null && revision == _revision) return;
      final data = controller.bridge.terminalFiles(id);
      if (!mounted || data == null) return;
      _revision = revision;
      final current = _data;
      if (current != null && _sameSessionFilesData(current, data)) return;
      setState(() => _data = data);
    } catch (_) {}
  }

  void _showError(String message) {
    if (!mounted || message.isEmpty) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openFile(
    String sessionId,
    String name, {
    bool withChooser = false,
  }) async {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    try {
      final data = await controller.bridge.terminalFilesOpen(
        sessionId,
        name,
        withChooser: withChooser,
      );
      if (!mounted) return;
      if (data.kind == 'text') {
        await showTextEditorDialog(context, sessionId: sessionId, data: data);
        if (!mounted) return;
        _poll();
      } else if (data.kind == 'error') {
        _showError(data.message ?? l10n.t('file_open_failed'));
      } else if (data.message != null && data.message!.isNotEmpty) {
        _showError(data.message!);
      }
    } catch (e) {
      if (mounted) _showError('$e');
    }
  }

  Future<void> _pollExternalOpens() async {
    if (!mounted || _externalPolling) return;
    final controller = AppScope.of(context);
    final id = controller.activeSessionId;
    if (id == null) return;
    _externalPolling = true;
    try {
      final items = await controller.bridge.filesPollExternal(id);
      if (!mounted) return;
      for (final item in items) {
        if (!item.modified) continue;
        if (!item.remote) {
          _poll();
          continue;
        }
        final key = '${item.id}:${item.signature}';
        if (!_promptedExternal.add(key)) continue;
        if (!mounted) return;
        await _promptWriteExternal(id, item);
      }
    } catch (_) {
    } finally {
      _externalPolling = false;
    }
  }

  Future<void> _promptWriteExternal(
    String sessionId,
    ExternalOpenData item,
  ) async {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final base = item.name.split(RegExp(r'[/\\]')).last;
    final write = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.t('remote_file_modified_title')),
        content: Text(l10n.t('remote_file_modified_message', {'name': base})),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.t('write_later')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.t('write_remote')),
          ),
        ],
      ),
    );
    if (!mounted || write != true) return;
    try {
      var res = await controller.bridge.filesCommitExternal(sessionId, item.id);
      if (!mounted) return;
      if (res.conflict) {
        final overwrite = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(l10n.t('remote_conflict_title')),
            content: Text(l10n.t('remote_conflict_message')),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(l10n.t('cancel')),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError,
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(l10n.t('fm_conflict_overwrite')),
              ),
            ],
          ),
        );
        if (!mounted || overwrite != true) return;
        res = await controller.bridge.filesCommitExternal(
          sessionId,
          item.id,
          force: true,
        );
        if (!mounted) return;
      }
      if (!res.ok) {
        _showError(res.message ?? l10n.t('save_failed'));
        return;
      }
      _poll();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.t('saved_to_remote'))));
      }
    } catch (e) {
      if (mounted) _showError('$e');
    }
  }

  Future<void> _showFileMenu(
    BuildContext context,
    String sessionId,
    String name,
    bool isDir,
    Offset? globalPosition,
  ) async {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final touch = controller.prefs.inputMode == 'touch';
    final entries = <(String, String, IconData)>[
      (
        'open',
        l10n.t('open'),
        isDir ? Icons.folder_open_outlined : Icons.open_in_new_outlined,
      ),
      if (!isDir) ('open_with', l10n.t('open_with'), Icons.apps_outlined),
      ('properties', l10n.t('file_properties'), Icons.info_outline),
    ];
    String? action;
    if (touch || globalPosition == null) {
      action = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              for (final entry in entries)
                ListTile(
                  dense: true,
                  leading: Icon(entry.$3, size: 19),
                  title: Text(entry.$2),
                  onTap: () => Navigator.pop(ctx, entry.$1),
                ),
            ],
          ),
        ),
      );
    } else {
      final overlay =
          Overlay.of(context).context.findRenderObject() as RenderBox?;
      if (overlay == null) return;
      final local = overlay.globalToLocal(globalPosition);
      action = await showMenu<String>(
        context: context,
        position: RelativeRect.fromLTRB(
          local.dx,
          local.dy,
          overlay.size.width - local.dx,
          overlay.size.height - local.dy,
        ),
        items: [
          for (final entry in entries)
            PopupMenuItem(
              value: entry.$1,
              height: 34,
              child: Row(
                children: [
                  Icon(entry.$3, size: 16),
                  const SizedBox(width: 8),
                  Text(entry.$2, style: const TextStyle(fontSize: 12.5)),
                ],
              ),
            ),
        ],
      );
    }
    if (!mounted || action == null) return;
    if (action == 'open') {
      if (isDir) {
        await controller.bridge.terminalFilesEnter(sessionId, name);
        _poll();
      } else {
        await _openFile(sessionId, name);
      }
    } else if (action == 'open_with') {
      await _openFile(sessionId, name, withChooser: true);
    } else if (action == 'properties') {
      await _showProperties(sessionId, name);
    }
  }

  Future<void> _showProperties(String sessionId, String name) async {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final info = await controller.bridge.terminalFilesInfo(sessionId, name);
    if (!mounted) return;
    if (info == null) {
      _showError(l10n.t('file_open_failed'));
      return;
    }
    final saved = await showFilePropertiesDialog(
      context,
      info: info,
      onSetPermissions: (mode) =>
          controller.bridge.terminalFilesSetPermissions(sessionId, name, mode),
      onSetOwner: (owner, group) => controller.bridge.terminalFilesSetOwner(
        sessionId,
        name,
        owner,
        group,
      ),
    );
    if (mounted && saved) _poll();
  }

  Widget _storageFooter(
    BuildContext context,
    SessionFilesData data,
    dynamic l10n,
  ) {
    final total = _asDouble(data.storageTotal);
    if (total <= 0) return const SizedBox.shrink();
    final avail = _asDouble(data.storageAvail).clamp(0.0, total).toDouble();
    final ratio = ((total - avail) / total).clamp(0.0, 1.0).toDouble();
    final scheme = Theme.of(context).colorScheme;
    final label = l10n.t('fm_storage_usage', {
      'percent': (ratio * 100).toStringAsFixed(0),
      'avail': formatBytes(_asDouble(data.storageAvail)),
      'total': formatBytes(_asDouble(data.storageTotal)),
    });
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 3, 6, 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Tooltip(
        message: label,
        waitDuration: const Duration(milliseconds: 400),
        child: Row(
          children: [
            SizedBox(
              width: 42,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 4,
                  backgroundColor: scheme.surfaceContainerHighest,
                  color: ratio >= 0.9
                      ? scheme.error
                      : ratio >= 0.75
                      ? const Color(0xFFD99A2B)
                      : scheme.primary,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  height: 1.1,
                  color: scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _asDouble(Object? value) {
    if (value is BigInt) return value.toDouble();
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0;
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final session = controller.sessionById(controller.activeSessionId);
    if (session == null || session.kind != 'terminal') {
      return EmptyState(
        dense: true,
        icon: Icons.folder_outlined,
        title: l10n.t('sidebar_files_no_terminal'),
        hint: l10n.t('sidebar_files_no_terminal_hint'),
      );
    }
    if (session.connType == 'serial' || session.connType == 'ble') {
      return EmptyState(
        dense: true,
        icon: Icons.folder_off_outlined,
        title: l10n.t('sidebar_files_unsupported'),
        hint: l10n.t('sidebar_files_unsupported_hint'),
      );
    }
    final data = _data;
    if (data == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (data.waitingCwd) {
      return EmptyState(
        dense: true,
        icon: Icons.folder_outlined,
        title: l10n.t('sidebar_files_waiting_cwd'),
        hint: l10n.t('sidebar_files_waiting_cwd_hint'),
      );
    }
    final sessionId = controller.activeSessionId;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 4, 2, 2),
          child: Row(
            children: [
              SizedBox(
                width: 30,
                height: 30,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                  tooltip: l10n.t('parent_folder'),
                  onPressed: () async {
                    if (sessionId != null) {
                      await controller.bridge.terminalFilesUp(sessionId);
                      _poll();
                    }
                  },
                  icon: const Icon(Icons.arrow_upward, size: 16),
                ),
              ),
              Expanded(
                child: Text(
                  data.cwd ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'RsTerminalMono',
                    fontSize: 11.5,
                  ),
                ),
              ),
              SizedBox(
                width: 30,
                height: 30,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                  tooltip: l10n.t('home_file_manager'),
                  onPressed: () async {
                    final newSessionId = await controller.openFileManager(
                      session.savedConnectionId,
                    );
                    if (newSessionId != null && context.mounted) {
                      Scaffold.maybeOf(context)?.closeDrawer();
                    }
                  },
                  icon: const Icon(Icons.open_in_new, size: 16),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: data.loading && data.entries.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : data.entries.isEmpty
              ? EmptyState(
                  dense: true,
                  icon: Icons.folder_open,
                  title: data.error ?? l10n.t('empty_folder'),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(2, 2, 2, 8),
                  itemCount: data.entries.length,
                  itemBuilder: (context, index) {
                    final e = data.entries[index];
                    return FileEntryTile(
                      name: e.name,
                      isDir: e.isDir,
                      modifiedLabel: formatFileTime(e.modified, l10n.isZh),
                      modifiedTooltip: formatFileFullTime(e.modified),
                      sizeLabel: e.isDir ? '—' : formatBytes(e.size),
                      permissions: e.permissions,
                      ownerGroup: formatOwnerGroup(e.owner, e.group),
                      reserveChevronGutter: false,
                      onTap: sessionId == null
                          ? null
                          : e.isDir
                          ? () async {
                              await controller.bridge.terminalFilesEnter(
                                sessionId,
                                e.name,
                              );
                              _poll();
                            }
                          : () => unawaited(_openFile(sessionId, e.name)),
                      onLongPress: sessionId == null
                          ? null
                          : () => unawaited(
                              _showFileMenu(
                                context,
                                sessionId,
                                e.name,
                                e.isDir,
                                null,
                              ),
                            ),
                      onSecondaryTapDown: sessionId == null
                          ? null
                          : (details) => unawaited(
                              _showFileMenu(
                                context,
                                sessionId,
                                e.name,
                                e.isDir,
                                details.globalPosition,
                              ),
                            ),
                    );
                  },
                ),
        ),
        if (_asDouble(data.storageTotal) > 0) _storageFooter(context, data, l10n),
      ],
    );
  }
}

bool _sameSessionFilesData(SessionFilesData a, SessionFilesData b) {
  if (a.cwd != b.cwd ||
      a.error != b.error ||
      a.loading != b.loading ||
      a.waitingCwd != b.waitingCwd ||
      a.storageTotal != b.storageTotal ||
      a.storageAvail != b.storageAvail ||
      a.entries.length != b.entries.length) {
    return false;
  }
  for (var i = 0; i < a.entries.length; i++) {
    if (a.entries[i] != b.entries[i]) return false;
  }
  return true;
}
