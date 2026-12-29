part of 'files_page.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Drag sources, drop regions, folder expansion and tree loading.
extension _FilesPageDrag on _FilesPageState {
  bool _isDraggingSelected(String pane, String rel, Set<String> selected) {
    // The native drag layer provides the actual feedback; we don't recreate
    // the drag ghost here, which keeps row builds cheap.
    return false;
  }

  List<String> _dragNames(String rel, Set<String> selected) {
    if (selected.contains(rel)) {
      return selected.toList(growable: false);
    }
    return [rel];
  }

  List<DropOperation> _dragOutOperations() {
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed || keyboard.isMetaPressed) {
      return const [DropOperation.copy];
    }
    if (keyboard.isShiftPressed) {
      return const [DropOperation.move];
    }
    return _controller.prefs.fileDragMode == 'move'
        ? const [DropOperation.move]
        : const [DropOperation.copy];
  }

  Widget _wrapDraggable(Widget child, FilePaneData pane, List<String> names) {
    // Touch mode intentionally has no drag at all: long press opens the
    // context menu (copy/cut/paste via toolbar), and single-finger drag
    // scrolls the list. Native mobile drag otherwise steals the long press.
    if (_touchInput) return child;
    final payload = <String, dynamic>{
      'sessionId': widget.sessionId,
      'pane': pane.pane,
      'cwd': pane.cwd,
      'names': names,
    };
    return Builder(
      builder: (context) => BaseDraggableWidget(
        hitTestBehavior: HitTestBehavior.translucent,
        // A touchscreen used in pointer mode must still be able to long-press.
        isLocationDraggable: (_) =>
            _lastDragPointerKind != PointerDeviceKind.touch,
        dragConfiguration: (position, session) async {
          final dpr = MediaQuery.devicePixelRatioOf(context);
          final isRemote = pane.pane == 'remote';
          return configureFileDrag(
            context: context,
            position: position,
            devicePixelRatio: dpr,
            session: session,
            names: names,
            localData: payload,
            allowedOperations: _dragOutOperations(),
            prepare: () {
              if (!isRemote) {
                return FileDragData(
                  paths: [for (final name in names) _joinPath(pane.cwd, name)],
                );
              }
              return _controller.bridge.filesPrepareDrag(
                widget.sessionId,
                pane.pane,
                names,
              );
            },
            cleanupTempDir: (dir) async {
              _tempDirs.remove(dir);
              _controller.bridge.filesCleanupTempDir(dir);
            },
            onTempDir: (dir) => _tempDirs.add(dir),
            onError: (message) {
              if (mounted) {
                _error(
                  _controller.l10n.t('fm_drag_failed', {'error': message}),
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

  Widget _paneDropRegion(FilePaneData pane, _PaneUi ui, Widget child) {
    final destDir = pane.cwd;
    final hoverKey = '${pane.pane}|';
    return DropRegion(
      formats: const [Formats.fileUri],
      hitTestBehavior: HitTestBehavior.translucent,
      onDropEnter: (_) => _setDropHover(hoverKey, true),
      onDropLeave: (_) => _setDropHover(hoverKey, false),
      onDropEnded: (_) => _clearDropState(),
      onDropOver: (event) => _dropOperation(event, pane.pane, destDir, ui: ui),
      onPerformDrop: (event) async {
        final items = List<DropItem>.of(event.session.items);
        final localPayloads = _collectLocalPayloads(items);
        final paths = localPayloads.isNotEmpty
            ? const <String>[]
            : await collectDroppedFilePaths(items);
        if (!mounted) return;
        unawaited(
          _finishDrop(
            pane: pane,
            destDir: destDir,
            localPayloads: localPayloads,
            paths: paths,
            operation: event.acceptedOperation,
            ui: ui,
          ),
        );
      },
      child: child,
    );
  }

  Widget _folderDropRegion(
    FilePaneData pane,
    _PaneUi ui,
    String rel,
    Widget child,
  ) {
    final destDir = _joinPath(pane.cwd, rel);
    final hoverKey = '${pane.pane}|$rel';
    return DropRegion(
      formats: const [Formats.fileUri],
      hitTestBehavior: HitTestBehavior.translucent,
      onDropEnter: (_) {
        _setDropHover(hoverKey, true);
        _scheduleAutoExpand(pane, ui, rel);
      },
      onDropLeave: (_) {
        _setDropHover(hoverKey, false);
        _cancelAutoExpand(hoverKey);
      },
      onDropEnded: (_) => _clearDropState(),
      onDropOver: (event) =>
          _dropOperation(event, pane.pane, destDir, ui: ui, folderRel: rel),
      onPerformDrop: (event) async {
        final items = List<DropItem>.of(event.session.items);
        final localPayloads = _collectLocalPayloads(items);
        final paths = localPayloads.isNotEmpty
            ? const <String>[]
            : await collectDroppedFilePaths(items);
        if (!mounted) return;
        unawaited(
          _finishDrop(
            pane: pane,
            destDir: destDir,
            localPayloads: localPayloads,
            paths: paths,
            operation: event.acceptedOperation,
            ui: ui,
          ),
        );
      },
      child: child,
    );
  }

  Map<String, dynamic>? _payloadFromItem(DropItem item) {
    final data = item.localData;
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return null;
  }

  List<Map<String, dynamic>> _collectLocalPayloads(List<DropItem> items) {
    final out = <Map<String, dynamic>>[];
    for (final item in items) {
      final payload = _payloadFromItem(item);
      if (payload != null && payload['sessionId'] == widget.sessionId) {
        out.add(payload);
      }
    }
    return out;
  }

  DropOperation _preferredDropOperation(Set<DropOperation> allowed) {
    final keyboard = HardwareKeyboard.instance;
    final canCopy = allowed.contains(DropOperation.copy);
    final canMove = allowed.contains(DropOperation.move);
    // Ctrl/Command forces copy, Shift forces move; otherwise follow the
    // user's configured drag preference (default: copy).
    if ((keyboard.isControlPressed || keyboard.isMetaPressed) && canCopy) {
      return DropOperation.copy;
    }
    if (keyboard.isShiftPressed && canMove) {
      return DropOperation.move;
    }
    final preferMove = _controller.prefs.fileDragMode == 'move';
    if (preferMove && canMove) return DropOperation.move;
    if (!preferMove && canCopy) return DropOperation.copy;
    if (canMove) return DropOperation.move;
    if (canCopy) return DropOperation.copy;
    return DropOperation.none;
  }

  DropOperation _dropOperation(
    DropOverEvent event,
    String targetPane,
    String destDir, {
    required _PaneUi ui,
    String? folderRel,
  }) {
    final items = event.session.items;
    final hasInternal = items.any((i) => _payloadFromItem(i) != null);
    final hasExternal = items.any(
      (i) => i.localData == null && i.canProvide(Formats.fileUri),
    );
    if (!hasInternal && !hasExternal) return DropOperation.none;
    if (hasInternal) {
      final payload = items
          .map(_payloadFromItem)
          .whereType<Map<String, dynamic>>()
          .firstWhere(
            (p) => p['sessionId'] == widget.sessionId,
            orElse: () => const <String, dynamic>{},
          );
      if (payload.isEmpty) return DropOperation.none;
      final sourcePane = payload['pane'] as String;
      final sourceCwd = payload['cwd'] as String? ?? '';
      final names = (payload['names'] as List).cast<String>();
      if (sourcePane == targetPane && sourceCwd == destDir) {
        return DropOperation.none;
      }
      if (folderRel != null &&
          sourcePane == targetPane &&
          names.any((n) => n == folderRel || folderRel.startsWith('$n/'))) {
        return DropOperation.none;
      }
    }
    return _preferredDropOperation(event.session.allowedOperations);
  }

  Future<void> _finishDrop({
    required FilePaneData pane,
    required String destDir,
    required List<Map<String, dynamic>> localPayloads,
    required List<String> paths,
    required DropOperation operation,
    required _PaneUi ui,
  }) async {
    try {
      if (localPayloads.isNotEmpty) {
        final payload = localPayloads.first;
        final sourcePane = payload['pane'] as String;
        final names = (payload['names'] as List).cast<String>();
        final baseNames = names.map(_baseName).toList(growable: false);
        final conflicts = await _controller.bridge.filesCheckConflicts(
          widget.sessionId,
          pane.pane,
          destDir,
          baseNames,
        );
        if (!mounted) return;
        final policy = await _askConflictPolicy(conflicts);
        if (policy == null) return;
        final res = await _controller.bridge.filesPasteInto(
          widget.sessionId,
          sourcePane,
          names,
          pane.pane,
          destDir,
          operation == DropOperation.move,
          conflict: policy,
        );
        if (!res.ok) _error(res.message);
        _poll();
        if (res.ok) _refreshExpanded(pane.pane);
        return;
      }
      if (!mounted) return;
      if (paths.isEmpty) return;
      final names = paths.map(_baseName).toList(growable: false);
      final conflicts = await _controller.bridge.filesCheckConflicts(
        widget.sessionId,
        pane.pane,
        destDir,
        names,
      );
      if (!mounted) return;
      final policy = await _askConflictPolicy(conflicts);
      if (policy == null) return;
      final res = await _controller.bridge.filesImportExternal(
        widget.sessionId,
        pane.pane,
        destDir,
        paths,
        cut: operation == DropOperation.move,
        conflict: policy,
      );
      if (!res.ok) _error(res.message);
      _poll();
      if (res.ok) _refreshExpanded(pane.pane);
    } catch (e) {
      if (mounted) {
        _error(_controller.l10n.t('fm_drop_failed', {'error': '$e'}));
      }
    }
  }

  Future<String?> _askConflictPolicy(List<String> conflicts) async {
    if (conflicts.isEmpty) return 'rename';
    final l10n = _controller.l10n;
    final names = conflicts.take(5).join('、');
    final suffix = conflicts.length > 5 ? ' …' : '';
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.t('fm_conflict_title')),
        content: Text(
          l10n.t('fm_conflict_message', {'names': '$names$suffix'}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'skip'),
            child: Text(l10n.t('fm_conflict_skip')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'overwrite'),
            child: Text(l10n.t('fm_conflict_overwrite')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'rename'),
            child: Text(l10n.t('fm_conflict_rename')),
          ),
        ],
      ),
    );
  }

  void _setDropHover(String key, bool value) {
    if (!value) {
      if (!_dropHover.containsKey(key)) return;
      if (mounted) {
        setState(() => _dropHover.remove(key));
      } else {
        _dropHover.remove(key);
      }
      return;
    }
    final pane = key.split('|').first;
    final stale = _dropHover.keys
        .where((k) => k != key && k.startsWith('$pane|'))
        .toList(growable: false);
    if (_dropHover.containsKey(key) && stale.isEmpty) return;
    for (final k in stale) {
      _cancelAutoExpand(k);
    }
    void update() {
      for (final k in stale) {
        _dropHover.remove(k);
      }
      _dropHover[key] = '1';
    }

    if (mounted) {
      setState(update);
    } else {
      update();
    }
  }

  void _clearDropState() {
    for (final timer in _autoExpandTimers.values) {
      timer.cancel();
    }
    _autoExpandTimers.clear();
    if (_dropHover.isEmpty) return;
    if (mounted) {
      setState(_dropHover.clear);
    } else {
      _dropHover.clear();
    }
  }

  void _scheduleAutoExpand(FilePaneData pane, _PaneUi ui, String rel) {
    final key = '${pane.pane}|$rel';
    _autoExpandTimers[key]?.cancel();
    _autoExpandTimers[key] = Timer(const Duration(milliseconds: 600), () {
      _autoExpandTimers.remove(key);
      if (!mounted) return;
      if (!ui.expanded.contains(rel)) {
        setState(() => ui.expanded.add(rel));
      }
      _loadChildren(pane, rel);
    });
  }

  void _cancelAutoExpand(String key) {
    _autoExpandTimers.remove(key)?.cancel();
  }

  Future<void> _loadChildren(
    FilePaneData pane,
    String rel, {
    bool force = false,
  }) async {
    final ui = _paneUi(pane.pane);
    if (ui.loadingChildren.contains(rel)) return;
    if (!force && ui.children.containsKey(rel)) return;
    if (mounted) {
      setState(() {
        ui.loadingChildren.add(rel);
        ui.childErrors.remove(rel);
      });
    }
    try {
      final fullPath = _joinPath(pane.cwd, rel);
      final children = await _controller.bridge.filesListChildren(
        widget.sessionId,
        pane.pane,
        fullPath,
      );
      if (!mounted) return;
      setState(() {
        ui.children[rel] = children;
        ui.previewNames.remove(rel);
        ui.previewCounts.remove(rel);
        ui.loadingChildren.remove(rel);
        ui.childErrors.remove(rel);
        _pruneSelection(pane, ui);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        ui.loadingChildren.remove(rel);
        ui.childErrors[rel] = '$e';
      });
    }
  }

  void _toggleFolder(FilePaneData pane, String rel) {
    final ui = _paneUi(pane.pane);
    setState(() {
      if (ui.expanded.contains(rel)) {
        ui.expanded.remove(rel);
      } else {
        ui.expanded.add(rel);
      }
    });
    if (ui.expanded.contains(rel)) {
      unawaited(_loadChildren(pane, rel));
    }
  }

  void _refreshExpanded(String paneName) {
    final frame = _frame;
    if (frame == null) return;
    final pane = frame.panes.where((p) => p.pane == paneName).firstOrNull;
    if (pane == null) return;
    final ui = _paneUi(paneName);
    _resetPreviews(ui);
    if (ui.expanded.isEmpty) {
      return;
    }
    final roots = {
      for (final e in pane.entries)
        if (e.isDir) e.name,
    };
    for (final rel in ui.expanded.toList()) {
      if (!roots.contains(rel.split('/').first)) {
        ui.expanded.remove(rel);
        ui.children.remove(rel);
        ui.loadingChildren.remove(rel);
        ui.childErrors.remove(rel);
      }
    }
    for (final rel in ui.expanded.toList()) {
      // Keep the previous child snapshot visible until the fresh one arrives,
      // so refreshing does not collapse/unmount the whole tree.
      unawaited(_loadChildren(pane, rel, force: true));
    }
  }
}
