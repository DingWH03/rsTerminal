import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../rust/api/types.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/widgets.dart';
import 'file_activity_footer.dart';
import 'file_entry_tile.dart';
import 'file_properties_dialog.dart';
import 'open_with_dialog.dart';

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
  final ScrollController _listV = ScrollController();
  final ScrollController _listH = ScrollController();
  final Set<String> _tempDirs = {};
  bool _dropHover = false;
  PointerDeviceKind? _lastDragPointerKind;
  AppController? _hostController;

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
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hostController = AppScope.of(context);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _externalTimer?.cancel();
    _listV.dispose();
    _listH.dispose();
    for (final dir in _tempDirs) {
      _hostController?.bridge.filesCleanupTempDir(dir);
    }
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
    String openMode = 'default',
  }) async {
    final controller = AppScope.of(context);
    await controller.openTerminalFile(sessionId, name, openMode: openMode);
    if (mounted) _poll();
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
      final index = await showAnchoredMenuAt(
        context,
        globalPosition: globalPosition,
        menuWidth: 180,
        entries: [
          for (final entry in entries)
            AnchoredMenuItem(
              label: entry.$2,
              icon: entry.$3,
              onSelected: () {},
            ),
        ],
      );
      action = index == null ? null : entries[index].$1;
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
      if (!context.mounted) return;
      final mode = await chooseTextOpenMode(context, controller, name);
      if (!mounted || mode == null) return;
      await controller.setTextOpenMode(mode);
      await _openFile(sessionId, name, openMode: mode);
    } else if (action == 'properties') {
      await _showProperties(sessionId, name);
    }
  }

  String _joinSidebarPath(String base, String name) {
    if (base.isEmpty) return name;
    final sep = base.contains('\\') && !base.contains('/') ? '\\' : '/';
    if (base.endsWith('/') || base.endsWith('\\')) return '$base$name';
    return '$base$sep$name';
  }

  List<Map<String, dynamic>> _localPayloads(
    List<DropItem> items,
    String sessionId,
  ) {
    final out = <Map<String, dynamic>>[];
    for (final item in items) {
      final data = item.localData;
      if (data is Map && data['sessionId'] == sessionId) {
        out.add(Map<String, dynamic>.from(data));
      }
    }
    return out;
  }

  List<DropOperation> _dragOutOperations() {
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed || keyboard.isMetaPressed) {
      return const [DropOperation.copy];
    }
    if (keyboard.isShiftPressed) {
      return const [DropOperation.move];
    }
    return const [DropOperation.copy];
  }

  Widget _wrapDraggable(
    Widget child,
    String sessionId,
    String cwd,
    String name,
  ) {
    final controller = AppScope.of(context);
    if (controller.prefs.inputMode == 'touch') return child;
    final payload = <String, dynamic>{
      'sessionId': sessionId,
      'cwd': cwd,
      'name': name,
      'names': [name],
    };
    return DragItemWidget(
      allowedOperations: _dragOutOperations,
      dragItemProvider: (_) async => DragItem(localData: payload),
      child: DraggableWidget(
        isLocationDraggable: (_) =>
            _lastDragPointerKind != PointerDeviceKind.touch,
        onDragConfiguration: (config, session) =>
            _configureDrag(config, session, sessionId, name, payload),
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) => _lastDragPointerKind = event.kind,
          child: child,
        ),
      ),
    );
  }

  Future<DragConfiguration?> _configureDrag(
    DragConfiguration config,
    DragSession session,
    String sessionId,
    String name,
    Map<String, dynamic> payload,
  ) async {
    if (!mounted) return null;
    final controller = AppScope.of(context);
    try {
      final data = await controller.bridge.terminalFilesPrepareDrag(sessionId, [
        name,
      ]);
      if (data.error != null || data.paths.isEmpty) {
        _showError(
          controller.l10n.t('fm_drag_failed', {'error': data.error ?? 'empty'}),
        );
        return null;
      }
      if (data.tempDir != null) {
        _tempDirs.add(data.tempDir!);
        final temp = data.tempDir!;
        void listener() {
          if (session.dragCompleted.value != null) {
            session.dragCompleted.removeListener(listener);
            _tempDirs.remove(temp);
            controller.bridge.filesCleanupTempDir(temp);
          }
        }

        session.dragCompleted.addListener(listener);
      }
      if (config.items.isEmpty) return null;
      final image = config.items.first.image;
      final items = <DragConfigurationItem>[];
      for (var i = 0; i < data.paths.length; i++) {
        final item = DragItem(localData: payload, suggestedName: name);
        item.add(Formats.fileUri(Uri.file(data.paths[i])));
        items.add(DragConfigurationItem(item: item, image: image));
      }
      return DragConfiguration(
        items: items,
        allowedOperations: _dragOutOperations(),
      );
    } catch (e) {
      if (mounted) {
        _showError(controller.l10n.t('fm_drag_failed', {'error': '$e'}));
      }
      return null;
    }
  }

  Widget _wrapDropRegion(
    String sessionId,
    String cwd,
    Widget child, {
    String? folderRel,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return DropRegion(
      formats: const [Formats.fileUri],
      hitTestBehavior: HitTestBehavior.translucent,
      onDropEnter: (_) {
        if (mounted) setState(() => _dropHover = true);
      },
      onDropLeave: (_) {
        if (mounted) setState(() => _dropHover = false);
      },
      onDropEnded: (_) {
        if (mounted) setState(() => _dropHover = false);
      },
      onDropOver: (event) {
        final items = event.session.items;
        final localPayloads = _localPayloads(items, sessionId);
        final hasExternal = items.any(
          (i) => i.localData == null && i.canProvide(Formats.fileUri),
        );
        if (!hasExternal && localPayloads.isEmpty) return DropOperation.none;
        if (localPayloads.isNotEmpty) {
          final payload = localPayloads.first;
          final sourceCwd = payload['cwd'] as String? ?? '';
          final names = ((payload['names'] as List?) ?? [payload['name']])
              .whereType<String>()
              .toList(growable: false);
          if (sourceCwd == cwd && folderRel == null) return DropOperation.none;
          if (folderRel != null &&
              names.any((n) => n == folderRel || folderRel.startsWith('$n/'))) {
            return DropOperation.none;
          }
        }
        final keyboard = HardwareKeyboard.instance;
        final canMove = event.session.allowedOperations.contains(
          DropOperation.move,
        );
        final canCopy = event.session.allowedOperations.contains(
          DropOperation.copy,
        );
        if (keyboard.isShiftPressed && canMove) return DropOperation.move;
        if (canCopy) return DropOperation.copy;
        if (canMove) return DropOperation.move;
        return DropOperation.none;
      },
      onPerformDrop: (event) {
        unawaited(
          _performDrop(
            sessionId,
            folderRel == null ? cwd : _joinSidebarPath(cwd, folderRel),
            List<DropItem>.of(event.session.items),
            event.acceptedOperation,
          ),
        );
        return Future<void>.value();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: _dropHover
            ? BoxDecoration(
                color: scheme.primary.withValues(alpha: .08),
                border: Border.all(
                  color: scheme.primary.withValues(alpha: .55),
                ),
              )
            : null,
        child: child,
      ),
    );
  }

  Future<void> _performDrop(
    String sessionId,
    String destDir,
    List<DropItem> items,
    DropOperation operation,
  ) async {
    if (!mounted) return;
    final controller = AppScope.of(context);
    final localPayloads = _localPayloads(items, sessionId);
    if (localPayloads.isNotEmpty) {
      final payload = localPayloads.first;
      final names = ((payload['names'] as List?) ?? [payload['name']])
          .whereType<String>()
          .toList(growable: false);
      try {
        final res = await controller.bridge.terminalFilesMoveCopy(
          sessionId,
          names,
          destDir,
          cut: operation == DropOperation.move,
          conflict: 'rename',
        );
        if (!res.ok) {
          _showError(
            res.message ?? controller.l10n.t('fm_drop_failed', {'error': ''}),
          );
        }
        _poll();
      } catch (e) {
        if (mounted) {
          _showError(controller.l10n.t('fm_drop_failed', {'error': '$e'}));
        }
      }
      return;
    }
    final paths = <String>[];
    for (final item in items) {
      if (item.localData != null) continue;
      final reader = item.dataReader;
      if (reader == null || !reader.canProvide(Formats.fileUri)) continue;
      final completer = Completer<String?>();
      reader.getValue<Uri>(
        Formats.fileUri,
        (uri) {
          if (!completer.isCompleted) {
            completer.complete(
              uri != null && uri.isScheme('file') ? uri.toFilePath() : null,
            );
          }
        },
        onError: (_) {
          if (!completer.isCompleted) completer.complete(null);
        },
      );
      final path = await completer.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => null,
      );
      if (path != null) paths.add(path);
    }
    if (!mounted || paths.isEmpty) return;
    try {
      final res = await controller.bridge.terminalFilesImportExternal(
        sessionId,
        destDir,
        paths,
        cut: operation == DropOperation.move,
        conflict: 'rename',
      );
      if (!res.ok) {
        _showError(
          res.message ?? controller.l10n.t('fm_drop_failed', {'error': ''}),
        );
      }
      _poll();
    } catch (e) {
      if (mounted) {
        _showError(controller.l10n.t('fm_drop_failed', {'error': '$e'}));
      }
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
      onLoadDirectorySize: info.kind == 'Folder'
          ? () => controller.bridge.terminalFilesDirSize(sessionId, name)
          : null,
    );
    if (mounted && saved) _poll();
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
                      initialPath: data.cwd,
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
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final contentWidth = math.max(constraints.maxWidth, 380.0);
                    final list = Scrollbar(
                      controller: _listV,
                      thumbVisibility: true,
                      child: ListView.builder(
                        controller: _listV,
                        padding: const EdgeInsets.fromLTRB(2, 2, 2, 8),
                        itemCount: data.entries.length,
                        itemBuilder: (context, index) {
                          final e = data.entries[index];
                          Widget tile = FileEntryTile(
                            name: e.name,
                            isDir: e.isDir,
                            modifiedLabel: formatFileTime(
                              e.modified,
                              l10n.isZh,
                            ),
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
                          if (sessionId == null) return tile;
                          var wrapped = tile;
                          if (e.isDir) {
                            wrapped = _wrapDropRegion(
                              sessionId,
                              data.cwd ?? '',
                              wrapped,
                              folderRel: e.name,
                            );
                          }
                          return _wrapDraggable(
                            wrapped,
                            sessionId,
                            data.cwd ?? '',
                            e.name,
                          );
                        },
                      ),
                    );
                    if (contentWidth <= constraints.maxWidth + 0.5) {
                      return sessionId == null
                          ? list
                          : _wrapDropRegion(sessionId, data.cwd ?? '', list);
                    }
                    final horizontal = Scrollbar(
                      controller: _listH,
                      thumbVisibility: true,
                      notificationPredicate: (notification) =>
                          notification.metrics.axis == Axis.horizontal,
                      child: SingleChildScrollView(
                        controller: _listH,
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: contentWidth,
                          height: constraints.maxHeight,
                          child: list,
                        ),
                      ),
                    );
                    return sessionId == null
                        ? horizontal
                        : _wrapDropRegion(
                            sessionId,
                            data.cwd ?? '',
                            horizontal,
                          );
                  },
                ),
        ),
        FileActivityFooter(
          l10n: l10n,
          storageTotal: data.storageTotal,
          storageAvail: data.storageAvail,
          openJobs: sessionId == null
              ? const []
              : controller.openJobsForSession(sessionId),
          onCancelOpenJob: controller.cancelOpenJob,
        ),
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
