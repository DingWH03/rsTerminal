part of 'files_page.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Keyboard shortcuts, navigation, search, sorting and file open actions.
extension _FilesPageActions on _FilesPageState {
  bool _invokeFileShortcut(String action) {
    final frame = _frame;
    if (frame == null) return false;
    final panes = _allPanes(frame);
    if (panes.isEmpty) return false;
    final active = _effectiveActive(panes);
    final ui = _paneUi(active.pane);
    final selected = _selectedFor(active.pane);
    switch (action) {
      case 'files.copy':
        unawaited(_setClipboard(active.pane, selected, false));
        return true;
      case 'files.cut':
        unawaited(_setClipboard(active.pane, selected, true));
        return true;
      case 'files.paste':
        unawaited(_paste());
        return true;
      case 'files.selectAll':
        final rows = ui.searchResults != null
            ? ui.searchResults!
                  .map((r) => r.relativePath)
                  .toList(growable: false)
            : _visibleRows(active, ui)
                  .where((r) => r.entry != null)
                  .map((r) => r.relativePath)
                  .toList(growable: false);
        setState(() {
          selected
            ..clear()
            ..addAll(rows);
        });
        return true;
      case 'files.search':
        _openSearch(active, ui);
        return true;
      case 'files.editPath':
        setState(() => ui.editingPath = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) ui.pathFocus.requestFocus();
        });
        return true;
      case 'files.hidden':
        unawaited(_handleViewAction('hidden', active));
        return true;
      case 'files.newFolder':
        unawaited(_createFolder());
        return true;
      case 'files.rename':
        if (selected.length == 1) {
          unawaited(_rename(active.pane, selected.first));
        }
        return true;
      case 'files.delete':
        if (selected.isNotEmpty) {
          unawaited(_delete(active.pane, selected.toList()));
        }
        return true;
      case 'files.refresh':
        unawaited(_refresh());
        return true;
      case 'files.parent':
        unawaited(_navigateUp(active.pane));
        return true;
      case 'files.open':
        if (selected.length == 1) {
          final rel = selected.first;
          if (ui.searchResults != null) {
            final result = ui.searchResults!
                .where((r) => r.relativePath == rel)
                .firstOrNull;
            if (result != null) _revealSearchResult(active, ui, result);
          } else {
            final row = _visibleRows(active, ui)
                .where((r) => r.relativePath == rel && r.entry != null)
                .firstOrNull;
            if (row != null) _openEntry(active, rel, row.entry!.isDir);
          }
        }
        return true;
      case 'files.escape':
        if (ui.search.text.isNotEmpty || ui.searchResults != null) {
          _clearSearch(active, ui);
        }
        _clearSelection(active);
        return true;
      default:
        return false;
    }
  }

  void _onFilePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (!HardwareKeyboard.instance.isControlPressed) return;
    if (event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      if (e is PointerScrollEvent) {
        _applyCtrlWheelZoom(e.scrollDelta.dy);
        e.respond(allowPlatformDefault: false);
      }
    });
  }

  int _currentViewStep() {
    final mode = _controller.prefs.fileViewMode;
    if (_isDetails(mode)) return 0;
    if (_isGrid(mode)) return 2 + _tileLevel.clamp(0, 2);
    return 1;
  }

  void _applyCtrlWheelZoom(double dy) {
    final step = _currentViewStep();
    final next = (step + (dy < 0 ? 1 : -1)).clamp(0, 4);
    if (next == step) return;
    if (next == 0) {
      unawaited(_controller.setFileViewMode('details'));
    } else if (next == 1) {
      unawaited(_controller.setFileViewMode('list'));
    } else {
      final mode = _controller.prefs.fileViewMode;
      setState(() => _tileLevel = next - 2);
      if (!_isGrid(mode)) {
        unawaited(_controller.setFileViewMode('grid'));
      }
    }
  }

  void _setActivePane(String pane) {
    if (_activePane == pane) return;
    setState(() => _activePane = pane);
  }

  void _onSearchChanged(FilePaneData pane, _PaneUi ui, String value) {
    ui.searchDebounce?.cancel();
    ui.searchDebounce = Timer(const Duration(milliseconds: 90), () {
      if (!mounted) return;
      if (ui.searchResults != null || ui.searching) {
        unawaited(_controller.bridge.filesSearchCancel(widget.sessionId));
        setState(() {
          ui.searchResults = null;
          ui.searching = false;
          ui.searchQuery = null;
        });
      }
      unawaited(_applyOptions(pane.pane));
    });
    setState(() {});
  }

  Future<void> _runSearch(FilePaneData pane, _PaneUi ui) async {
    final query = ui.search.text.trim();
    if (query.isEmpty) {
      _clearSearch(pane, ui);
      return;
    }
    unawaited(_controller.bridge.filesSearchCancel(widget.sessionId));
    setState(() {
      ui.searching = true;
      ui.searchResults = null;
      ui.searchQuery = query;
    });
    try {
      final results = await _controller.bridge.filesSearch(
        widget.sessionId,
        pane.pane,
        query: query,
        regex: ui.regex,
        caseSensitive: ui.caseSensitive,
        showHidden: ui.showHidden,
        recursive: ui.recursive,
      );
      if (!mounted ||
          ui.search.text.trim() != query ||
          _paneUi(pane.pane) != ui) {
        return;
      }
      setState(() {
        ui.searchResults = results;
        ui.searching = false;
      });
    } catch (_) {
      if (mounted) setState(() => ui.searching = false);
    }
  }

  void _clearSearch(FilePaneData pane, _PaneUi ui) {
    ui.searchDebounce?.cancel();
    if (ui.searching) {
      unawaited(_controller.bridge.filesSearchCancel(widget.sessionId));
    }
    ui.search.clear();
    setState(() {
      ui.searchResults = null;
      ui.searching = false;
      ui.searchQuery = null;
    });
    unawaited(_applyOptions(pane.pane));
  }

  void _setSortKey(_PaneUi ui, String key) {
    if (ui.sortKey == key) {
      ui.sortAsc = !ui.sortAsc;
    } else {
      ui.sortKey = key;
      ui.sortAsc = true;
    }
  }

  Future<void> _sortBy(FilePaneData pane, _PaneUi ui, String key) async {
    setState(() => _setSortKey(ui, key));
    await _applyOptions(pane.pane);
  }

  Future<void> _handleViewAction(String value, FilePaneData active) async {
    final ui = _paneUi(active.pane);
    switch (value) {
      case 'sort_name':
        await _sortBy(active, ui, 'name');
      case 'sort_size':
        await _sortBy(active, ui, 'size');
      case 'sort_modified':
        await _sortBy(active, ui, 'modified');
      case 'hidden':
        final next = !ui.showHidden;
        await _applyHiddenToAll(next);
        await _controller.setShowHidden(next);
      case 'view_list':
        await _controller.setFileViewMode('list');
      case 'view_grid':
        _tileLevel = 1;
        await _controller.setFileViewMode('grid');
      case 'view_details':
        await _controller.setFileViewMode('details');
      case 'layout_single':
        final frame = _frame;
        if (frame != null) {
          final panes = _allPanes(frame);
          if (panes.isNotEmpty) {
            _activePane = _primaryPane(panes).pane;
          }
        }
        await _controller.setFilePaneLayout('single');
      case 'layout_dual':
        await _controller.setFilePaneLayout('dual');
    }
    if (mounted) setState(() {});
  }

  Future<void> _applyHiddenToAll(bool hidden) async {
    final frame = _frame;
    if (frame == null) return;
    for (final pane in _allPanes(frame)) {
      final ui = _paneUi(pane.pane);
      ui.showHidden = hidden;
      await _controller.bridge.filesSetOptions(
        widget.sessionId,
        pane.pane,
        sortKey: ui.sortKey,
        sortAsc: ui.sortAsc,
        showHidden: hidden,
        filter: ui.search.text,
      );
    }
    unawaited(_poll());
  }

  Future<void> _applyOptions(String pane) async {
    final ui = _paneUi(pane);
    await _controller.bridge.filesSetOptions(
      widget.sessionId,
      pane,
      sortKey: ui.sortKey,
      sortAsc: ui.sortAsc,
      showHidden: ui.showHidden,
      filter: ui.search.text,
    );
    unawaited(_poll());
  }

  bool _isGrid(String mode) =>
      mode == 'grid' || mode == 'icons_small' || mode == 'icons_large';

  bool _isDetails(String mode) => mode == 'details';
  Future<void> _navigate(
    String pane,
    String path, {
    bool recordHistory = true,
  }) async {
    if (path.isEmpty) return;
    final res = await _controller.bridge.filesNavigate(
      widget.sessionId,
      pane,
      path,
    );
    if (!res.ok) _error(res.message);
    unawaited(_poll());
    if (!res.ok) return;
    final ui = _paneUi(pane);
    final resolved =
        _frame?.panes
            .where((p) => p.pane == pane)
            .map((p) => p.cwd)
            .firstOrNull ??
        path;
    if (recordHistory) {
      if (ui.historyIndex < 0 ||
          ui.history.isEmpty ||
          ui.history[ui.historyIndex] != resolved) {
        if (ui.historyIndex + 1 < ui.history.length) {
          ui.history = ui.history.sublist(0, ui.historyIndex + 1);
        }
        ui.history.add(resolved);
        ui.historyIndex = ui.history.length - 1;
      }
    }
  }

  bool _canGoBack(_PaneUi ui) => ui.historyIndex > 0;
  bool _canGoForward(_PaneUi ui) =>
      ui.historyIndex >= 0 && ui.historyIndex + 1 < ui.history.length;

  void _goHistory(FilePaneData pane, _PaneUi ui, int delta) {
    final next = ui.historyIndex + delta;
    if (next < 0 || next >= ui.history.length) return;
    ui.historyIndex = next;
    unawaited(_navigate(pane.pane, ui.history[next], recordHistory: false));
  }

  Future<void> _navigateUp([String? paneName]) async {
    final frame = _frame;
    if (frame == null) return;
    final panes = _allPanes(frame);
    final fallback = _effectiveActive(panes);
    final pane = panes.firstWhere(
      (p) => p.pane == (paneName ?? fallback.pane),
      orElse: () => fallback,
    );
    final parent = _parentPath(pane);
    if (parent != null) await _navigate(pane.pane, parent);
  }

  String? _parentPath(FilePaneData pane) {
    final path = pane.cwd;
    if (path == '/' || path.isEmpty) return null;
    if (pane.pane == 'remote') {
      final idx = path.lastIndexOf('/');
      if (idx <= 0) return '/';
      return path.substring(0, idx);
    }
    final idx = path.lastIndexOf(RegExp(r'[/\\]'));
    if (idx < 0) return null;
    if (idx == 0) return path.startsWith('/') ? '/' : null;
    if (RegExp(r'^[A-Za-z]:[\\/]$').hasMatch(path.substring(0, idx + 1))) {
      return path.substring(0, idx + 1);
    }
    if (idx == 2 && RegExp(r'^[A-Za-z]:').hasMatch(path)) {
      return path.substring(0, 3);
    }
    return path.substring(0, idx);
  }

  void _requestAutocomplete(String pane, String input) {
    final ui = _paneUi(pane);
    ui.autocompleteDebounce?.cancel();
    ui.autocompleteDebounce = Timer(
      const Duration(milliseconds: 180),
      () async {
        try {
          final suggestions = await _controller.bridge.filesAutocomplete(
            widget.sessionId,
            pane,
            input,
          );
          if (!mounted || ui.path.text != input) return;
          setState(() => ui.suggestions = suggestions);
        } catch (_) {}
      },
    );
  }

  Widget _suggestionsView(FilePaneData pane, _PaneUi ui) {
    final items = ui.suggestions;
    if (items.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppRadii.control),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .7)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 150),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 2),
          children: [
            for (final path in items)
              InkWell(
                onTap: () {
                  ui.path.text = path;
                  setState(() {
                    ui.suggestions = [];
                    ui.editingPath = false;
                  });
                  _pageFocus.requestFocus();
                  unawaited(_navigate(pane.pane, path));
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      AppFileGlyphIcon(
                        AppFileGlyph.folder,
                        size: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          path,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'RsTerminalMono',
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _openEntry(FilePaneData pane, String rel, bool isDir) {
    if (isDir) {
      unawaited(_navigate(pane.pane, _joinPath(pane.cwd, rel)));
    } else {
      unawaited(_openFile(pane, rel));
    }
  }

  bool _opensInInternalEditor(String openMode) {
    final mode = openMode == 'default'
        ? _controller.prefs.textOpenMode
        : openMode;
    return mode != 'external';
  }

  Future<void> _openFile(
    FilePaneData pane,
    String rel, {
    String openMode = 'default',
  }) async {
    if (standaloneEditorPageSupported && _opensInInternalEditor(openMode)) {
      if (!openStandaloneEditorPage()) {
        showAppToast(
          context,
          AppScope.of(context).l10n.t('editor_popup_blocked'),
          kind: AppToastKind.error,
        );
      }
    }
    await _controller.openFilesEntry(
      widget.sessionId,
      pane.pane,
      rel,
      openMode: openMode,
    );
    if (!mounted) return;
    unawaited(_poll());
    _refreshExpanded(pane.pane);
  }

  Future<void> _pollExternalOpens() async {
    if (!mounted || _externalPolling) return;
    _externalPolling = true;
    try {
      final items = await _controller.bridge.filesPollExternal(
        widget.sessionId,
      );
      if (!mounted) return;
      for (final item in items) {
        if (!item.modified) continue;
        if (!item.remote) {
          unawaited(_poll());
          _refreshExpanded(item.pane);
          continue;
        }
        final key = '${widget.sessionId}:${item.id}:${item.signature}';
        if (!_controller.claimExternalPrompt(key)) continue;
        if (!mounted) return;
        await _promptWriteExternal(item);
      }
    } catch (_) {
    } finally {
      _externalPolling = false;
    }
  }

  Future<void> _promptWriteExternal(ExternalOpenData item) async {
    final l10n = _controller.l10n;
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
      var res = await _controller.bridge.filesCommitExternal(
        widget.sessionId,
        item.id,
      );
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
        res = await _controller.bridge.filesCommitExternal(
          widget.sessionId,
          item.id,
          force: true,
        );
        if (!mounted) return;
      }
      if (!res.ok) {
        _error(res.message ?? l10n.t('save_failed'));
        return;
      }
      unawaited(_poll());
      _refreshExpanded(item.pane);
      if (mounted) {
        showAppToast(
          context,
          l10n.t('saved_to_remote'),
          kind: AppToastKind.success,
        );
      }
    } catch (e) {
      if (mounted) _error('$e');
    }
  }
}
