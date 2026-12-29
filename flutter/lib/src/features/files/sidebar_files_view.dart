import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

import '../../app/app.dart';
import '../../app/standalone_editor_page.dart';
import '../../rust/api/types.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/widgets.dart';
import 'file_activity_footer.dart';
import 'file_drag.dart';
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
  String? _sessionId;
  int _revision = -1;
  SessionFilesData? _data;
  final ScrollController _listV = ScrollController();
  final ScrollController _listH = ScrollController();
  final Set<String> _tempDirs = {};
  String? _dropHoverKey;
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
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hostController = AppScope.of(context);
    // Load synchronously before the first build so switching tabs does not
    // briefly show the loading spinner before the post-frame poll.
    _poll();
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
    showAppToast(context, message, kind: AppToastKind.error);
  }

  Future<void> _openFile(
    String sessionId,
    String name, {
    String openMode = 'default',
  }) async {
    final controller = AppScope.of(context);
    if (standaloneEditorPageSupported) {
      final mode = openMode == 'default'
          ? controller.prefs.textOpenMode
          : openMode;
      if (mode != 'external' && !openStandaloneEditorPage()) {
        _showError(AppScope.of(context).l10n.t('editor_popup_blocked'));
      }
    }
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
        final key = '$id:${item.id}:${item.signature}';
        if (!controller.claimExternalPrompt(key)) continue;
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
        showAppToast(
          context,
          l10n.t('saved_to_remote'),
          kind: AppToastKind.success,
        );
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
    return Builder(
      builder: (context) => BaseDraggableWidget(
        hitTestBehavior: HitTestBehavior.translucent,
        isLocationDraggable: (_) =>
            _lastDragPointerKind != PointerDeviceKind.touch,
        dragConfiguration: (position, session) async {
          final sessionInfo = controller.sessionById(sessionId);
          final local = sessionInfo?.connType == 'local';
          final dpr = MediaQuery.devicePixelRatioOf(context);
          return configureFileDrag(
            context: context,
            position: position,
            devicePixelRatio: dpr,
            session: session,
            names: [name],
            localData: payload,
            allowedOperations: _dragOutOperations(),
            prepare: () {
              if (local) {
                return FileDragData(paths: [_joinSidebarPath(cwd, name)]);
              }
              return controller.bridge.terminalFilesPrepareDrag(sessionId, [
                name,
              ]);
            },
            cleanupTempDir: (dir) async {
              _tempDirs.remove(dir);
              controller.bridge.filesCleanupTempDir(dir);
            },
            onTempDir: (dir) => _tempDirs.add(dir),
            onError: (message) {
              if (mounted) {
                _showError(
                  controller.l10n.t('fm_drag_failed', {'error': message}),
                );
              }
            },
          );
        },
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) => _lastDragPointerKind = event.kind,
          child: child,
        ),
      ),
    );
  }

  void _setDropHover(String key, bool value) {
    final next = value ? key : (_dropHoverKey == key ? null : _dropHoverKey);
    if (next == _dropHoverKey) return;
    if (mounted) {
      setState(() => _dropHoverKey = next);
    } else {
      _dropHoverKey = next;
    }
  }

  void _clearDropHover() {
    if (_dropHoverKey == null) return;
    if (mounted) {
      setState(() => _dropHoverKey = null);
    } else {
      _dropHoverKey = null;
    }
  }

  Widget _wrapDropRegion(
    String sessionId,
    String cwd,
    Widget child, {
    String? folderRel,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final hoverKey = folderRel == null ? 'root' : 'folder|$folderRel';
    return DropRegion(
      formats: const [Formats.fileUri],
      hitTestBehavior: HitTestBehavior.translucent,
      onDropEnter: (_) => _setDropHover(hoverKey, true),
      onDropLeave: (_) => _setDropHover(hoverKey, false),
      onDropEnded: (_) => _clearDropHover(),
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
      onPerformDrop: (event) async {
        final items = List<DropItem>.of(event.session.items);
        final localPayloads = _localPayloads(items, sessionId);
        final paths = localPayloads.isNotEmpty
            ? const <String>[]
            : await collectDroppedFilePaths(items);
        if (!mounted) return;
        unawaited(
          _performDrop(
            sessionId,
            folderRel == null ? cwd : _joinSidebarPath(cwd, folderRel),
            localPayloads,
            paths,
            event.acceptedOperation,
          ),
        );
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: _dropHoverKey == hoverKey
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
    List<Map<String, dynamic>> localPayloads,
    List<String> paths,
    DropOperation operation,
  ) async {
    if (!mounted) return;
    final controller = AppScope.of(context);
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
    if (paths.isEmpty) return;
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
    return DropMonitor(
      formats: const [Formats.fileUri],
      onDropLeave: (_) => _clearDropHover(),
      onDropEnded: (_) => _clearDropHover(),
      child: Column(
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
                      final contentWidth = math.max(
                        constraints.maxWidth,
                        380.0,
                      );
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
                              isSymlink: e.isSymlink,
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
                                      await controller.bridge
                                          .terminalFilesEnter(
                                            sessionId,
                                            e.name,
                                          );
                                      _poll();
                                    }
                                  : () =>
                                        unawaited(_openFile(sessionId, e.name)),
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
      ),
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
