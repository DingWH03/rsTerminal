part of 'files_page.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Selection, clipboard, filesystem mutations and contextual menus.
extension _FilesPageOperations on _FilesPageState {
  void _revealSearchResult(
    FilePaneData pane,
    _PaneUi ui,
    FileSearchResultData r,
  ) {
    if (r.isDir) {
      unawaited(_navigate(pane.pane, r.path));
    } else {
      unawaited(_navigate(pane.pane, r.parentPath));
    }
  }

  void _tapEntry(
    FilePaneData pane,
    String rel,
    bool isDir,
    Set<String> selected,
    List<_VisibleRow> rows, {
    VoidCallback? onDoubleTap,
  }) {
    if (_touchInput && isDir) {
      _openEntry(pane, rel, true);
      return;
    }
    final keyboard = HardwareKeyboard.instance;
    final hasModifier =
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed;
    final now = DateTime.now();
    final tapKey = '${pane.pane}|${pane.cwd}|$rel';
    final isDouble =
        !hasModifier &&
        onDoubleTap != null &&
        _lastTapKey == tapKey &&
        _lastTapAt != null &&
        now.difference(_lastTapAt!) < const Duration(milliseconds: 360);
    if (isDouble) {
      _lastTapKey = null;
      _lastTapAt = null;
      onDoubleTap();
      return;
    }
    _lastTapKey = tapKey;
    _lastTapAt = now;
    _select(pane, rel, selected, rows);
  }

  void _select(
    FilePaneData pane,
    String rel,
    Set<String> selected,
    List<_VisibleRow> rows,
  ) {
    final keyboard = HardwareKeyboard.instance;
    final shift = keyboard.isShiftPressed;
    final ctrl = keyboard.isControlPressed || keyboard.isMetaPressed;
    final anchor = _anchor[pane.pane];
    setState(() {
      _activePane = pane.pane;
      if (shift && anchor != null) {
        final names = rows.map((r) => r.relativePath).toList(growable: false);
        final a = names.indexOf(anchor);
        final b = names.indexOf(rel);
        if (a >= 0 && b >= 0) {
          final start = a < b ? a : b;
          final end = (a > b ? a : b) + 1;
          final range = names.sublist(start, end);
          if (ctrl) {
            selected.addAll(range);
          } else {
            selected
              ..clear()
              ..addAll(range);
          }
          return;
        }
      }
      if (ctrl) {
        if (!selected.add(rel)) selected.remove(rel);
        _anchor[pane.pane] = rel;
        return;
      }
      if (selected.length == 1 && selected.contains(rel)) {
        selected.clear();
      } else {
        selected
          ..clear()
          ..add(rel);
      }
      _anchor[pane.pane] = rel;
    });
  }

  void _tapBlank(FilePaneData pane) {
    final selected = _selectedFor(pane.pane);
    final hadSelection = selected.isNotEmpty || _anchor[pane.pane] != null;
    if (hadSelection) {
      _clearSelection(pane);
    } else {
      _lastTapKey = null;
      _lastTapAt = null;
    }
  }

  Future<void> _refresh() async {
    await _controller.bridge.filesRefresh(widget.sessionId);
    unawaited(_poll());
  }

  List<String>? _localClipboardPaths(String pane, Iterable<String> names) {
    final frame = _frame;
    if (frame == null || frame.mode == 'ssh_sftp' || pane == 'remote') {
      return null;
    }
    final paneData = _allPanes(frame).where((p) => p.pane == pane).firstOrNull;
    if (paneData == null) return null;
    return [for (final name in names) _joinPath(paneData.cwd, name)];
  }

  Future<void> _setClipboard(String pane, Set<String> names, bool cut) async {
    if (names.isEmpty) return;
    final res = await _controller.bridge.filesSetClipboard(
      widget.sessionId,
      pane,
      names.toList(),
      cut,
    );
    if (!res.ok) {
      _error(res.message);
      return;
    }
    final localPaths = _localClipboardPaths(pane, names);
    if (localPaths != null) {
      await SystemFileClipboard.writeFiles(localPaths, cut: cut);
    }
    unawaited(_poll());
  }

  Future<void> _paste() async {
    final frame = _frame;
    if (frame == null) return;
    final panes = _allPanes(frame);
    if (panes.isEmpty) return;
    final paneData = _effectiveActive(panes);
    final pane = paneData.pane;
    final hasInternal = frame.clipboardCount > 0;
    final systemClipboard = await SystemFileClipboard.readFilesWithCut();
    final systemPaths = systemClipboard.paths;
    if (!mounted) return;
    final useExternal =
        systemPaths.isNotEmpty &&
        !(hasInternal &&
            (frame.clipboardFromRemote ||
                SystemFileClipboard.matchesLastWrite(systemPaths)));
    if (useExternal) {
      final names = systemPaths.map(_baseName).toList(growable: false);
      final conflicts = await _controller.bridge.filesCheckConflicts(
        widget.sessionId,
        pane,
        paneData.cwd,
        names,
      );
      if (!mounted) return;
      final policy = await _askConflictPolicy(conflicts);
      if (policy == null) return;
      final res = await _controller.bridge.filesImportExternal(
        widget.sessionId,
        pane,
        paneData.cwd,
        systemPaths,
        cut: systemClipboard.cut,
        conflict: policy,
      );
      if (!res.ok) _error(res.message);
      unawaited(_poll());
      if (res.ok) _refreshExpanded(pane);
      return;
    }
    if (!hasInternal) {
      _error(_controller.l10n.t('clipboard_empty'));
      return;
    }
    final conflicts = await _controller.bridge.filesCheckClipboardConflicts(
      widget.sessionId,
      pane,
      paneData.cwd,
    );
    if (!mounted) return;
    final policy = await _askConflictPolicy(conflicts);
    if (policy == null) return;
    final res = await _controller.bridge.filesPaste(
      widget.sessionId,
      pane,
      conflict: policy,
    );
    if (!res.ok) _error(res.message);
    unawaited(_poll());
    if (res.ok) _refreshExpanded(pane);
  }

  Future<void> _delete(String pane, List<String> names) async {
    if (names.isEmpty) return;
    final l10n = _controller.l10n;
    final ok = await confirm(
      context,
      title: l10n.t('delete'),
      message: names.join(', '),
      danger: true,
      confirmLabel: l10n.t('delete'),
    );
    if (!ok) return;
    final res = await _controller.bridge.filesDelete(
      widget.sessionId,
      pane,
      names,
    );
    if (!res.ok) {
      _error(res.message);
      return;
    }
    setState(() {
      _selectedFor(pane).removeWhere(
        (rel) => names.any((n) => rel == n || rel.startsWith('$n/')),
      );
    });
    unawaited(_poll());
    _refreshExpanded(pane);
  }

  Future<void> _createFolder() async {
    final l10n = _controller.l10n;
    final name = await _textPrompt(
      title: l10n.t('fm_create_folder'),
      label: l10n.t('name'),
    );
    if (name == null || name.trim().isEmpty) return;
    final frame = _frame;
    if (frame == null) return;
    final panes = _allPanes(frame);
    if (panes.isEmpty) return;
    final pane = _effectiveActive(panes).pane;
    final res = await _controller.bridge.filesCreateDir(
      widget.sessionId,
      pane,
      name.trim(),
    );
    if (!res.ok) _error(res.message);
    unawaited(_poll());
    if (res.ok) _refreshExpanded(pane);
  }

  Future<void> _rename(String pane, String oldRel) async {
    final l10n = _controller.l10n;
    final oldBase = _baseName(oldRel);
    final parentRel = _relativeParent(oldRel);
    final name = await _textPrompt(
      title: l10n.t('rename'),
      label: l10n.t('new_name'),
      initial: oldBase,
    );
    if (name == null || name.trim().isEmpty || name.trim() == oldBase) return;
    final nextRel = parentRel.isEmpty
        ? name.trim()
        : '$parentRel/${name.trim()}';
    final res = await _controller.bridge.filesRename(
      widget.sessionId,
      pane,
      oldRel,
      nextRel,
    );
    if (!res.ok) {
      _error(res.message);
      return;
    }
    setState(() {
      final sel = _selectedFor(pane);
      if (sel.remove(oldRel)) sel.add(nextRel);
      if (_anchor[pane] == oldRel) _anchor[pane] = nextRel;
    });
    unawaited(_poll());
    _refreshExpanded(pane);
  }

  Future<void> _showInfo(String pane, String name) async {
    final info = await _controller.bridge.filesInfo(
      widget.sessionId,
      pane,
      name,
    );
    if (!mounted || info == null) return;
    final saved = await showFilePropertiesDialog(
      context,
      info: info,
      onSetPermissions: (mode) => _controller.bridge.filesSetPermissions(
        widget.sessionId,
        pane,
        name,
        mode,
      ),
      onSetOwner: (owner, group) => _controller.bridge.filesSetOwner(
        widget.sessionId,
        pane,
        name,
        owner,
        group,
      ),
      onLoadDirectorySize: info.kind == 'Folder'
          ? () => _controller.bridge.filesDirSize(widget.sessionId, pane, name)
          : null,
    );
    if (!mounted || !saved) return;
    unawaited(_poll());
    _refreshExpanded(pane);
  }

  Future<void> _showEntryMenu(
    FilePaneData pane,
    String rel,
    bool isDir,
    String displayName,
    Set<String> selected,
    Offset? globalPosition,
  ) async {
    final l10n = _controller.l10n;
    final names = selected.contains(rel)
        ? selected.toList(growable: false)
        : [rel];
    final scheme = Theme.of(context).colorScheme;
    final entries = <(String, String, AppFileGlyph)>[
      if (isDir)
        ('open', l10n.t('open'), AppFileGlyph.folder)
      else ...[
        ('open', l10n.t('open'), AppFileGlyph.file),
        ('open_with', l10n.t('open_with'), AppFileGlyph.sliders),
      ],
      ('rename', l10n.t('rename'), AppFileGlyph.rename),
      ('copy', l10n.t('copy'), AppFileGlyph.copy),
      ('cut', l10n.t('cut'), AppFileGlyph.cut),
      ('delete', l10n.t('delete'), AppFileGlyph.delete),
      ('info', l10n.t('file_properties'), AppFileGlyph.info),
    ];
    String? action;
    if (FileInteractionPolicy.of(context).useTouchMenu) {
      action = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                for (final entry in entries)
                  ListTile(
                    dense: true,
                    leading: AppFileGlyphIcon(
                      entry.$3,
                      size: 19,
                      color: entry.$1 == 'delete'
                          ? scheme.error
                          : scheme.onSurfaceVariant,
                    ),
                    title: Text(entry.$2),
                    onTap: () => Navigator.pop(context, entry.$1),
                  ),
              ],
            ),
          ),
        ),
      );
    } else {
      final position = globalPosition;
      if (position == null) return;
      final index = await showAnchoredMenuAt(
        context,
        globalPosition: position,
        menuWidth: 190,
        entries: [
          for (final entry in entries)
            AnchoredMenuItem(
              label: entry.$2,
              leading: AppFileGlyphIcon(
                entry.$3,
                size: 16,
                color: entry.$1 == 'delete'
                    ? scheme.error
                    : scheme.onSurfaceVariant,
              ),
              onSelected: () {},
            ),
        ],
      );
      action = index == null ? null : entries[index].$1;
    }
    if (!mounted || action == null) return;
    switch (action) {
      case 'open':
        if (isDir) {
          unawaited(_navigate(pane.pane, _joinPath(pane.cwd, rel)));
        } else {
          await _openFile(pane, rel);
        }
      case 'open_with':
        if (!isDir) {
          final mode = await chooseTextOpenMode(context, _controller, rel);
          if (!mounted || mode == null) return;
          await _controller.setTextOpenMode(mode);
          await _openFile(pane, rel, openMode: mode);
        }
      case 'info':
        await _showInfo(pane.pane, rel);
      case 'rename':
        await _rename(pane.pane, rel);
      case 'copy':
        await _setClipboard(pane.pane, names.toSet(), false);
      case 'cut':
        await _setClipboard(pane.pane, names.toSet(), true);
      case 'delete':
        await _delete(pane.pane, names);
    }
  }

  Future<String?> _textPrompt({
    required String title,
    required String label,
    String initial = '',
  }) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_controller.l10n.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(_controller.l10n.t('ok')),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  void _showTransferQueue(FileManagerFrame frame) {
    final l10n = _controller.l10n;
    final tasks = frame.transfer.tasks.reversed.toList(growable: false);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.t('fm_transfer_tasks'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (frame.transfer.active)
                    TextButton.icon(
                      onPressed: () async {
                        await _controller.bridge.filesTransferCancel(
                          widget.sessionId,
                        );
                        if (context.mounted) Navigator.pop(context);
                      },
                      icon: const AppFileGlyphIcon(AppFileGlyph.stop, size: 16),
                      label: Text(l10n.t('stop')),
                    ),
                  if (frame.transfer.failed)
                    TextButton.icon(
                      onPressed: () async {
                        await _controller.bridge.filesTransferRetry(
                          widget.sessionId,
                        );
                        if (context.mounted) Navigator.pop(context);
                      },
                      icon: const AppFileGlyphIcon(
                        AppFileGlyph.refresh,
                        size: 16,
                      ),
                      label: Text(l10n.t('fm_retry')),
                    ),
                  TextButton(
                    onPressed: () async {
                      await _controller.bridge.filesTransferClear(
                        widget.sessionId,
                      );
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: Text(l10n.t('fm_clear_queue')),
                  ),
                ],
              ),
              if (tasks.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    l10n.t('clipboard_empty'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: tasks.length,
                    itemBuilder: (context, index) {
                      final t = tasks[index];
                      final stateLabel = l10n.t('fm_transfer_state_${t.state}');
                      final failed = t.state == 'failed';
                      final running = t.state == 'running';
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                AppFileGlyphIcon(
                                  switch (t.state) {
                                    'done' => AppFileGlyph.check,
                                    'failed' => AppFileGlyph.alert,
                                    'cancelled' => AppFileGlyph.stop,
                                    'running' => AppFileGlyph.transfers,
                                    _ => AppFileGlyph.clock,
                                  },
                                  size: 16,
                                  color: failed
                                      ? Theme.of(context).colorScheme.error
                                      : Theme.of(context).colorScheme.primary,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    t.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  stateLabel,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                            if (running) ...[
                              const SizedBox(height: 3),
                              LinearProgressIndicator(
                                value: t.progress.clamp(0, 1),
                                minHeight: 3,
                              ),
                            ],
                            if (t.message != null && t.message!.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: 3,
                                  left: 22,
                                ),
                                child: Text(
                                  t.message!,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: failed
                                        ? Theme.of(context).colorScheme.error
                                        : Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  bool get _touchInput => FileInteractionPolicy.of(context).touch;

  void _error(String? message) {
    if (message == null || message.isEmpty) return;
    showAppToast(context, message, kind: AppToastKind.error);
  }
}
