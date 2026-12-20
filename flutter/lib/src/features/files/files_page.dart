import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/app_shortcuts.dart';
import '../../rust/api/types.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/widgets.dart';
import 'file_entry_tile.dart';
import 'file_properties_dialog.dart';
import 'text_editor_dialog.dart';

class FilesPage extends StatefulWidget {
  const FilesPage({super.key, required this.sessionId});

  final String sessionId;

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _PaneUi {
  final TextEditingController search = TextEditingController();
  final FocusNode searchFocus = FocusNode();
  final TextEditingController path = TextEditingController();
  final FocusNode pathFocus = FocusNode();
  Timer? searchDebounce;
  Timer? autocompleteDebounce;
  bool searchInitialized = false;
  bool editingPath = false;
  bool recursive = true;
  bool regex = false;
  bool caseSensitive = false;
  bool searching = false;
  List<FileSearchResultData>? searchResults;
  String? searchQuery;
  List<String> history = [];
  int historyIndex = -1;
  String sortKey = 'name';
  bool sortAsc = true;
  bool showHidden = false;
  final Set<String> expanded = {};
  final Map<String, List<FileEntryData>> children = {};
  final Set<String> loadingChildren = {};
  final Map<String, String> childErrors = {};
  final Set<String> previewRequested = {};
  List<String> suggestions = [];
  String? lastCwd;

  void dispose() {
    searchDebounce?.cancel();
    autocompleteDebounce?.cancel();
    search.dispose();
    searchFocus.dispose();
    path.dispose();
    pathFocus.dispose();
  }
}

class _VisibleRow {
  const _VisibleRow.entry({
    required this.entry,
    required this.relativePath,
    required this.depth,
    required this.expanded,
  }) : loading = false,
       error = null;

  const _VisibleRow.loading({required this.relativePath, required this.depth})
    : entry = null,
      expanded = true,
      loading = true,
      error = null;

  const _VisibleRow.error({
    required this.relativePath,
    required this.depth,
    required this.error,
  }) : entry = null,
       expanded = true,
       loading = false;

  final FileEntryData? entry;
  final String relativePath;
  final int depth;
  final bool expanded;
  final bool loading;
  final String? error;
}

class _FilesPageState extends State<FilesPage> {
  Timer? _timer;
  FileManagerFrame? _frame;
  int _remoteRevision = -1;
  String _activePane = 'right';
  final Map<String, _PaneUi> _ui = {};
  final Map<String, Set<String>> _selected = {};
  final Map<String, String?> _anchor = {};
  final Map<String, FilePaneData> _lastPanes = {};
  Timer? _externalTimer;
  bool _externalPolling = false;
  final Set<String> _promptedExternal = {};
  String? _lastTapKey;
  DateTime? _lastTapAt;
  PointerDeviceKind? _lastDragPointerKind;
  final Map<String, Timer> _autoExpandTimers = {};
  final Set<String> _tempDirs = {};
  final Map<String, String> _dropHover = {};
  final FocusNode _pageFocus = FocusNode(debugLabel: 'files-page');
  int _tileLevel = 1;
  bool _prefInitDone = false;
  bool _activePaneInitialized = false;

  AppController get _controller => AppScope.of(context);

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 300), (_) => _poll());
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
    _pageFocus.dispose();
    for (final t in _autoExpandTimers.values) {
      t.cancel();
    }
    for (final ui in _ui.values) {
      ui.dispose();
    }
    for (final dir in _tempDirs) {
      _controller.bridge.filesCleanupTempDir(dir);
    }
    super.dispose();
  }

  _PaneUi _paneUi(String pane) => _ui.putIfAbsent(pane, _PaneUi.new);

  Set<String> _selectedFor(String pane) =>
      _selected.putIfAbsent(pane, () => <String>{});

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_frame != null) return;
    try {
      final revision = _controller.bridge.filesRevision(widget.sessionId);
      final frame = _controller.bridge.filesFrame(widget.sessionId);
      if (frame != null) {
        _remoteRevision = revision;
        _applyFrame(frame);
      }
    } catch (_) {}
  }

  void _poll() {
    if (!mounted) return;
    try {
      final revision = _controller.bridge.filesRevision(widget.sessionId);
      if (_frame != null && revision == _remoteRevision) return;
      final frame = _controller.bridge.filesFrame(widget.sessionId);
      if (frame == null) return;
      _remoteRevision = revision;
      _applyFrame(frame);
    } catch (_) {}
  }

  void _applyFrame(FileManagerFrame frame) {
    final panes = _allPanes(frame);
    if (!_activePaneInitialized && panes.isNotEmpty) {
      _activePaneInitialized = true;
      _activePane = panes.any((p) => p.pane == frame.activePane)
          ? frame.activePane
          : panes.first.pane;
    }
    if (!panes.any((p) => p.pane == _activePane) && panes.isNotEmpty) {
      _activePane = panes.any((p) => p.pane == frame.activePane)
          ? frame.activePane
          : panes.first.pane;
    }
    if (_controller.prefs.filePaneLayout == 'single' && panes.isNotEmpty) {
      _activePane = _primaryPane(panes).pane;
    }
    final transferFinished =
        (_frame?.transfer.active ?? false) && !frame.transfer.active;
    final refreshPanes = <String>[];
    for (final pane in frame.panes) {
      final ui = _paneUi(pane.pane);
      final old = _lastPanes[pane.pane];
      if (!ui.searchInitialized) {
        ui.search.text = pane.filter;
        ui.searchInitialized = true;
      }
      if (old == null) {
        ui.sortKey = pane.sortKey;
        ui.sortAsc = pane.sortAsc;
        ui.showHidden = pane.showHidden;
        ui.history = [pane.cwd];
        ui.historyIndex = 0;
        ui.lastCwd = pane.cwd;
      }
      if (!ui.editingPath && !ui.pathFocus.hasFocus) {
        ui.path.text = pane.cwd;
      }
      final cwdChanged = old != null && old.cwd != pane.cwd;
      final loadingFinished = old != null && old.loading && !pane.loading;
      final entriesChanged =
          old != null && !_sameEntries(old.entries, pane.entries);
      final optionsChanged =
          old != null &&
          (old.filter != pane.filter ||
              old.sortKey != pane.sortKey ||
              old.sortAsc != pane.sortAsc ||
              old.showHidden != pane.showHidden);
      if (cwdChanged) {
        _selectedFor(pane.pane).clear();
        _anchor[pane.pane] = null;
        ui.searchResults = null;
        ui.searching = false;
        ui.searchQuery = null;
        ui.expanded.clear();
        ui.children.clear();
        ui.loadingChildren.clear();
        ui.childErrors.clear();
        ui.previewRequested.clear();
        ui.search.clear();
        ui.searchInitialized = true;
      } else {
        _pruneSelection(pane, ui);
      }
      if (loadingFinished ||
          cwdChanged ||
          entriesChanged ||
          optionsChanged ||
          (transferFinished && !refreshPanes.contains(pane.pane))) {
        refreshPanes.add(pane.pane);
      }
      _lastPanes[pane.pane] = pane;
    }
    if (mounted) {
      setState(() => _frame = frame);
    } else {
      _frame = frame;
    }
    for (final pane in refreshPanes) {
      _refreshExpanded(pane);
    }
    if (!_prefInitDone) {
      _prefInitDone = true;
      final hidden = _controller.prefs.fileShowHidden;
      if (panes.any((p) => p.showHidden != hidden)) {
        unawaited(_applyHiddenToAll(hidden));
      }
    }
  }

  bool _sameEntries(List<FileEntryData> a, List<FileEntryData> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  bool _relativeExists(FilePaneData pane, _PaneUi ui, String rel) {
    final parts = rel.split('/');
    if (parts.isEmpty || parts.first.isEmpty) return false;
    FileEntryData? entry;
    for (final e in pane.entries) {
      if (e.name == parts.first) {
        entry = e;
        break;
      }
    }
    if (entry == null) return false;
    var prefix = parts.first;
    for (var i = 1; i < parts.length; i++) {
      if (!entry!.isDir) return false;
      final children = ui.children[prefix];
      if (children == null) return true;
      FileEntryData? child;
      for (final c in children) {
        if (c.name == parts[i]) {
          child = c;
          break;
        }
      }
      if (child == null) return false;
      entry = child;
      prefix = '$prefix/${parts[i]}';
    }
    return true;
  }

  /// Drops selections for entries that vanished, while retaining every
  /// selected entry that still exists across refreshes.
  void _pruneSelection(FilePaneData pane, _PaneUi ui) {
    final selected = _selectedFor(pane.pane);
    selected.removeWhere((rel) => !_relativeExists(pane, ui, rel));
    final anchor = _anchor[pane.pane];
    if (anchor != null && !_relativeExists(pane, ui, anchor)) {
      _anchor[pane.pane] = null;
    }
  }

  List<FilePaneData> _allPanes(FileManagerFrame frame) {
    final all = frame.mode == 'ssh_sftp'
        ? frame.panes.where((p) => p.pane != 'left').toList()
        : frame.panes.where((p) => p.pane != 'remote').toList();
    return all;
  }

  FilePaneData _primaryPane(List<FilePaneData> panes) =>
      panes.firstWhere((p) => p.pane == 'remote', orElse: () => panes.first);

  FilePaneData _activePaneData(List<FilePaneData> panes) =>
      panes.firstWhere((p) => p.pane == _activePane, orElse: () => panes.first);

  FilePaneData _effectiveActive(List<FilePaneData> panes) =>
      _controller.prefs.filePaneLayout == 'single'
      ? _primaryPane(panes)
      : _activePaneData(panes);

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final l10n = controller.l10n;
    final frame = _frame;
    if (frame == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final panes = _allPanes(frame);
    final singlePref = controller.prefs.filePaneLayout == 'single';
    final active = singlePref ? _primaryPane(panes) : _activePaneData(panes);
    final showBoth = !singlePref && panes.length > 1;
    final visiblePanes = showBoth ? panes : [active];
    final selected = _selectedFor(active.pane);
    return LayoutBuilder(
      builder: (context, constraints) {
        return Focus(
          focusNode: _pageFocus,
          autofocus: true,
          onKeyEvent: _onPageKey,
          child: Listener(
            onPointerSignal: _onFilePointerSignal,
            child: Column(
              children: [
                _toolbar(context, frame, active, l10n, constraints.maxWidth),
                if (frame.transfer.active || frame.transfer.failed)
                  _transferBar(context, frame, l10n),
                const Divider(height: 1),
                Expanded(
                  child: showBoth
                      ? Row(
                          children: [
                            for (var i = 0; i < visiblePanes.length; i++) ...[
                              if (i > 0)
                                Container(
                                  width: 1,
                                  color: Theme.of(context).dividerColor,
                                ),
                              Expanded(
                                child: _paneView(
                                  context,
                                  visiblePanes[i],
                                  l10n,
                                ),
                              ),
                            ],
                          ],
                        )
                      : _paneView(context, active, l10n),
                ),
                if (selected.isNotEmpty)
                  _selectionBar(context, active, selected, l10n),
              ],
            ),
          ),
        );
      },
    );
  }

  KeyEventResult _onPageKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final frame = _frame;
    if (frame == null) return KeyEventResult.ignored;
    final panes = _allPanes(frame);
    if (panes.isEmpty) return KeyEventResult.ignored;
    final active = _effectiveActive(panes);
    final ui = _paneUi(active.pane);
    final editingText = ui.pathFocus.hasFocus || ui.searchFocus.hasFocus;
    if (editingText) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        if (ui.editingPath) {
          setState(() {
            ui.editingPath = false;
            ui.path.text = active.cwd;
            ui.suggestions = [];
          });
        } else if (ui.search.text.isNotEmpty || ui.searchResults != null) {
          _clearSearch(active, ui);
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final handled = AppShortcutRegistry.instance.handle(
      event,
      ShortcutScope.files,
      _invokeFileShortcut,
    );
    return handled ? KeyEventResult.handled : KeyEventResult.ignored;
  }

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
        if (frame.clipboardCount > 0) unawaited(_paste());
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
        ui.searchFocus.requestFocus();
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
        setState(() => selected.clear());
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

  Widget _toolbar(
    BuildContext context,
    FileManagerFrame frame,
    FilePaneData active,
    dynamic l10n,
    double width,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final ui = _paneUi(active.pane);
    final transfer = frame.transfer;
    final activeCount = transfer.tasks
        .where((t) => t.state == 'running' || t.state == 'queued')
        .length;
    final navButtons = <Widget>[
      _ToolbarButton(
        icon: Icon(Icons.arrow_back, size: 18),
        tooltip: l10n.t('fm_history_back'),
        onPressed: _canGoBack(ui) ? () => _goHistory(active, ui, -1) : null,
      ),
      _ToolbarButton(
        icon: Icon(Icons.arrow_forward, size: 18),
        tooltip: l10n.t('fm_history_forward'),
        onPressed: _canGoForward(ui) ? () => _goHistory(active, ui, 1) : null,
      ),
      _ToolbarButton(
        icon: Icon(Icons.arrow_upward, size: 18),
        tooltip: l10n.t('parent_folder'),
        onPressed: () => _navigateUp(active.pane),
      ),
      _ToolbarButton(
        icon: Icon(Icons.refresh, size: 18),
        tooltip: l10n.t('refresh'),
        onPressed: () => _refresh(),
      ),
    ];
    final actionButtons = <Widget>[
      _ToolbarButton(
        icon: Icon(Icons.create_new_folder_outlined, size: 18),
        tooltip: l10n.t('fm_create_folder'),
        onPressed: () => _createFolder(),
      ),
      _ToolbarButton(
        icon: Badge(
          isLabelVisible: frame.clipboardCount > 0,
          label: Text('${frame.clipboardCount}'),
          child: const Icon(Icons.content_paste_outlined, size: 17),
        ),
        tooltip: l10n.t('paste'),
        onPressed: frame.clipboardCount > 0 ? () => _paste() : null,
      ),
      _ToolbarButton(
        icon: Badge(
          isLabelVisible: activeCount > 0,
          label: Text('$activeCount'),
          child: const Icon(Icons.swap_vert, size: 18),
        ),
        tooltip: l10n.t('fm_transfer_tasks'),
        onPressed: () => _showTransferQueue(frame),
      ),
      _viewMenu(context, active, l10n),
    ];
    final searchField = _searchField(context, active, l10n, ui);
    final toolbar = width < 720
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [...navButtons, const Spacer(), ...actionButtons]),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
                child: searchField,
              ),
            ],
          )
        : Row(
            children: [
              ...navButtons,
              ...actionButtons,
              const SizedBox(width: 2),
              Expanded(child: searchField),
            ],
          );
    return Container(
      padding: const EdgeInsets.fromLTRB(2, 2, 2, 2),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: toolbar,
    );
  }

  Widget _searchField(
    BuildContext context,
    FilePaneData pane,
    dynamic l10n,
    _PaneUi ui,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 32,
      child: TextField(
        key: ValueKey('search-${pane.pane}'),
        controller: ui.search,
        focusNode: ui.searchFocus,
        style: const TextStyle(fontSize: 12),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          isDense: true,
          hintText: l10n.t('fm_search_hint'),
          hintStyle: const TextStyle(fontSize: 11.5),
          prefixIcon: const Icon(Icons.search, size: 16),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 28,
            minHeight: 30,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 6,
            vertical: 6,
          ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 30,
            minHeight: 30,
          ),
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (ui.searching)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (ui.search.text.isNotEmpty || ui.searchResults != null)
                _iconTap(
                  Icons.close,
                  l10n.t('fm_search_clear'),
                  () => _clearSearch(pane, ui),
                ),
              PopupMenuButton<String>(
                tooltip: l10n.t('fm_search_options'),
                padding: EdgeInsets.zero,
                iconSize: 17,
                icon: Icon(
                  Icons.tune,
                  size: 16,
                  color: ui.recursive || ui.regex || ui.caseSensitive
                      ? scheme.primary
                      : null,
                ),
                onSelected: (value) {
                  setState(() {
                    switch (value) {
                      case 'recursive':
                        ui.recursive = !ui.recursive;
                      case 'regex':
                        ui.regex = !ui.regex;
                      case 'case':
                        ui.caseSensitive = !ui.caseSensitive;
                      case 'submit':
                        unawaited(_runSearch(pane, ui));
                    }
                  });
                },
                itemBuilder: (context) => [
                  CheckedPopupMenuItem(
                    value: 'recursive',
                    checked: ui.recursive,
                    child: Text(l10n.t('fm_search_recursive')),
                  ),
                  CheckedPopupMenuItem(
                    value: 'regex',
                    checked: ui.regex,
                    child: Text(l10n.t('fm_search_regex')),
                  ),
                  CheckedPopupMenuItem(
                    value: 'case',
                    checked: ui.caseSensitive,
                    child: Text(l10n.t('fm_search_match_case')),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'submit',
                    child: Text(l10n.t('fm_search_toggle')),
                  ),
                ],
              ),
            ],
          ),
        ),
        onChanged: (value) => _onSearchChanged(pane, ui, value),
        onSubmitted: (_) => _runSearch(pane, ui),
      ),
    );
  }

  Widget _iconTap(IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: 16),
        ),
      ),
    );
  }

  void _onSearchChanged(FilePaneData pane, _PaneUi ui, String value) {
    ui.searchDebounce?.cancel();
    ui.searchDebounce = Timer(const Duration(milliseconds: 90), () {
      if (!mounted) return;
      if (ui.searchResults != null || ui.searching) {
        _controller.bridge.filesSearchCancel(widget.sessionId);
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
    _controller.bridge.filesSearchCancel(widget.sessionId);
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
      _controller.bridge.filesSearchCancel(widget.sessionId);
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

  Widget _viewMenu(BuildContext context, FilePaneData active, dynamic l10n) {
    final ui = _paneUi(active.pane);
    final prefs = _controller.prefs;
    final grid = _isGrid(prefs.fileViewMode);
    final details = _isDetails(prefs.fileViewMode);
    final list = !grid && !details;
    final single = prefs.filePaneLayout == 'single';
    final scheme = Theme.of(context).colorScheme;
    final sortArrow = ui.sortAsc ? Icons.arrow_upward : Icons.arrow_downward;
    AnchoredMenuItem sortEntry(String key, String label) => AnchoredMenuItem(
      label: label,
      leading: ui.sortKey == key
          ? Icon(sortArrow, size: 15, color: scheme.primary)
          : null,
      onSelected: () => unawaited(_sortBy(active, ui, key)),
    );
    return AnchoredMenuButton(
      tooltip: l10n.t('fm_view_options'),
      menuWidth: 220,
      entries: [
        sortEntry('name', l10n.t('fm_col_name')),
        sortEntry('size', l10n.t('fm_col_size')),
        sortEntry('modified', l10n.t('fm_col_modified')),
        const AnchoredMenuDivider(),
        AnchoredMenuItem(
          label: l10n.t('fm_show_hidden'),
          checked: ui.showHidden,
          onSelected: () => unawaited(_handleViewAction('hidden', active)),
        ),
        const AnchoredMenuDivider(),
        AnchoredMenuItem(
          label: l10n.t('fm_view_list'),
          checked: list,
          onSelected: () => unawaited(_handleViewAction('view_list', active)),
        ),
        AnchoredMenuItem(
          label: l10n.t('fm_view_grid'),
          checked: grid,
          onSelected: () => unawaited(_handleViewAction('view_grid', active)),
        ),
        AnchoredMenuItem(
          label: l10n.t('fm_view_details'),
          checked: details,
          onSelected: () =>
              unawaited(_handleViewAction('view_details', active)),
        ),
        const AnchoredMenuDivider(),
        AnchoredMenuItem(
          label: l10n.t('fm_layout_single'),
          checked: single,
          onSelected: () =>
              unawaited(_handleViewAction('layout_single', active)),
        ),
        AnchoredMenuItem(
          label: l10n.t('fm_layout_dual'),
          checked: !single,
          onSelected: () => unawaited(_handleViewAction('layout_dual', active)),
        ),
      ],
      child: SizedBox(
        width: 32,
        height: 32,
        child: Center(child: Icon(Icons.tune, size: 18)),
      ),
    );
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
    _poll();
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
    _poll();
  }

  bool _isGrid(String mode) =>
      mode == 'grid' || mode == 'icons_small' || mode == 'icons_large';

  bool _isDetails(String mode) => mode == 'details';

  Widget _transferBar(
    BuildContext context,
    FileManagerFrame frame,
    dynamic l10n,
  ) {
    final t = frame.transfer;
    final scheme = Theme.of(context).colorScheme;
    final failed = t.failed && !t.active;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
      color: (failed ? scheme.errorContainer : scheme.surfaceContainerHighest)
          .withValues(alpha: .45),
      child: Row(
        children: [
          if (t.active)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(
              failed ? Icons.error_outline : Icons.check_circle_outline,
              size: 16,
              color: failed ? scheme.error : scheme.primary,
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.label.isEmpty
                      ? (t.statusMessage ?? l10n.t('fm_transfer_tasks'))
                      : t.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5),
                ),
                if (t.active) ...[
                  const SizedBox(height: 3),
                  LinearProgressIndicator(
                    value: t.progress.clamp(0, 1),
                    minHeight: 3,
                  ),
                ],
              ],
            ),
          ),
          if (t.active)
            _ToolbarButton(
              icon: Icon(Icons.stop_circle_outlined, size: 18),
              tooltip: l10n.t('stop'),
              onPressed: () =>
                  _controller.bridge.filesTransferCancel(widget.sessionId),
            ),
          if (failed)
            _ToolbarButton(
              icon: Icon(Icons.replay, size: 18),
              tooltip: l10n.t('fm_retry'),
              onPressed: () async {
                await _controller.bridge.filesTransferRetry(widget.sessionId);
                _poll();
              },
            ),
          _ToolbarButton(
            icon: Icon(Icons.list_alt, size: 18),
            tooltip: l10n.t('fm_transfer_tasks'),
            onPressed: () => _showTransferQueue(frame),
          ),
        ],
      ),
    );
  }

  Widget _selectionBar(
    BuildContext context,
    FilePaneData pane,
    Set<String> selected,
    dynamic l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final single = selected.length == 1 ? selected.first : null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          Text(
            '${selected.length}',
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 6),
          _ToolbarButton(
            icon: Icon(Icons.copy, size: 18),
            tooltip: l10n.t('copy'),
            onPressed: () => _setClipboard(pane.pane, selected, false),
          ),
          _ToolbarButton(
            icon: Icon(Icons.content_cut, size: 18),
            tooltip: l10n.t('cut'),
            onPressed: () => _setClipboard(pane.pane, selected, true),
          ),
          if (single != null)
            _ToolbarButton(
              icon: Icon(Icons.drive_file_rename_outline, size: 18),
              tooltip: l10n.t('rename'),
              onPressed: () => _rename(pane.pane, single),
            ),
          _ToolbarButton(
            icon: Icon(Icons.delete_outline, size: 18),
            tooltip: l10n.t('delete'),
            onPressed: () => _delete(pane.pane, selected.toList()),
          ),
          const Spacer(),
          _ToolbarButton(
            icon: Icon(Icons.close, size: 18),
            tooltip: l10n.t('clear_selection'),
            onPressed: () => setState(() => selected.clear()),
          ),
        ],
      ),
    );
  }

  Widget _paneView(BuildContext context, FilePaneData pane, dynamic l10n) {
    final ui = _paneUi(pane.pane);
    final selected = _selectedFor(pane.pane);
    final scheme = Theme.of(context).colorScheme;
    final active = pane.pane == _activePane;
    final touch = _touchInput;
    return Listener(
      onPointerDown: (_) => _setActivePane(pane.pane),
      child: Container(
        decoration: BoxDecoration(
          border: active
              ? Border.all(color: scheme.primary.withValues(alpha: .32))
              : null,
        ),
        child: Column(
          children: [
            _paneHeader(context, pane, ui, l10n),
            if (ui.suggestions.isNotEmpty) _suggestionsView(pane, ui),
            if (pane.error != null)
              Container(
                width: double.infinity,
                color: scheme.errorContainer,
                padding: const EdgeInsets.all(8),
                child: Text(
                  pane.error!,
                  style: TextStyle(
                    color: scheme.onErrorContainer,
                    fontSize: 11.5,
                  ),
                ),
              ),
            const Divider(height: 1),
            Expanded(
              child: _paneBody(context, pane, ui, selected, l10n, touch),
            ),
            Container(
              height: 23,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              color: scheme.surfaceContainerLow,
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: Text(
                      '${pane.entries.length} · ${pane.cwd}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurfaceVariant,
                        fontFamily: 'RsTerminalMono',
                      ),
                    ),
                  ),
                  if (_asDouble(pane.storageTotal) > 0) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      flex: 2,
                      child: _storageUsage(context, pane, l10n),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _paneHeader(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
    dynamic l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    if (ui.editingPath) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 3),
        child: TextField(
          controller: ui.path,
          focusNode: ui.pathFocus,
          autofocus: true,
          style: const TextStyle(fontFamily: 'RsTerminalMono', fontSize: 12),
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 7,
            ),
            prefixIcon: const Icon(Icons.folder_outlined, size: 15),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 28,
              minHeight: 28,
            ),
            suffixIcon: _iconTap(Icons.close, l10n.t('cancel'), () {
              setState(() {
                ui.editingPath = false;
                ui.path.text = pane.cwd;
                ui.suggestions = [];
              });
            }),
          ),
          onSubmitted: (value) {
            setState(() {
              ui.editingPath = false;
              ui.suggestions = [];
            });
            unawaited(_navigate(pane.pane, value.trim()));
          },
          onChanged: (value) => _requestAutocomplete(pane.pane, value),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(3, 4, 4, 3),
      child: Row(
        children: [
          if (pane.pane == 'remote')
            Padding(
              padding: const EdgeInsets.only(right: 5),
              child: Icon(
                Icons.cloud_outlined,
                size: 15,
                color: scheme.primary,
              ),
            ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => ui.editingPath = true),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: _breadcrumbs(context, pane, ui)),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            l10n.t('fm_items', {'count': pane.entries.length}),
            style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  List<Widget> _breadcrumbs(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final cwd = pane.cwd;
    final remote = pane.pane == 'remote';
    final sep = remote
        ? '/'
        : (cwd.contains('\\') && !cwd.contains('/') ? '\\' : '/');
    final parts = <(String, String)>[];
    if (remote) {
      var acc = '';
      for (final part in cwd.split('/').where((p) => p.isNotEmpty)) {
        acc = '$acc/$part';
        parts.add((part, acc));
      }
      if (parts.isEmpty) parts.add(('/', '/'));
    } else if (RegExp(r'^[A-Za-z]:').hasMatch(cwd)) {
      final drive = cwd.substring(0, 2);
      var acc = '$drive$sep';
      parts.add((drive, acc));
      for (final part
          in cwd
              .substring(2)
              .split(RegExp(r'[/\\]'))
              .where((p) => p.isNotEmpty)) {
        acc = acc.endsWith(sep) ? '$acc$part' : '$acc$sep$part';
        parts.add((part, acc));
      }
    } else {
      var acc = '';
      for (final part in cwd.split('/').where((p) => p.isNotEmpty)) {
        acc = '$acc/$part';
        parts.add((part, acc));
      }
      if (parts.isEmpty) parts.add(('/', '/'));
    }
    final children = <Widget>[];
    for (var i = 0; i < parts.length; i++) {
      if (i > 0) {
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Icon(
              Icons.chevron_right,
              size: 14,
              color: scheme.onSurfaceVariant.withValues(alpha: .65),
            ),
          ),
        );
      }
      final part = parts[i];
      children.add(
        InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => unawaited(_navigate(pane.pane, part.$2)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            child: Text(
              part.$1,
              maxLines: 1,
              style: TextStyle(
                fontSize: 11.5,
                fontFamily: 'RsTerminalMono',
                color: i == parts.length - 1
                    ? scheme.onSurface
                    : scheme.onSurfaceVariant,
                fontWeight: i == parts.length - 1
                    ? FontWeight.w600
                    : FontWeight.w400,
              ),
            ),
          ),
        ),
      );
    }
    return children;
  }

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
    _poll();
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
    return Material(
      elevation: 4,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 150),
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final path in items)
              InkWell(
                onTap: () {
                  ui.path.text = path;
                  setState(() {
                    ui.suggestions = [];
                    ui.editingPath = false;
                  });
                  unawaited(_navigate(pane.pane, path));
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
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
              ),
          ],
        ),
      ),
    );
  }

  Widget _paneBody(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
    Set<String> selected,
    dynamic l10n,
    bool touch,
  ) {
    if (ui.searchResults != null) {
      return _searchResultsView(pane, ui, selected, l10n, touch);
    }
    if (ui.searching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (pane.loading && pane.entries.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final content = pane.entries.isEmpty
        ? EmptyState(icon: Icons.folder_open, title: l10n.t('empty_folder'))
        : _isGrid(_controller.prefs.fileViewMode)
        ? _entriesGrid(context, pane, ui, selected, l10n, touch)
        : _isDetails(_controller.prefs.fileViewMode)
        ? _entriesDetails(context, pane, ui, selected, l10n, touch)
        : _entriesList(context, pane, ui, selected, l10n, touch);
    return _paneDropRegion(pane, ui, content);
  }

  List<_VisibleRow> _visibleRows(FilePaneData pane, _PaneUi ui) {
    final rows = <_VisibleRow>[];
    void addEntries(List<FileEntryData> entries, String prefix, int depth) {
      for (final e in entries) {
        final rel = prefix.isEmpty ? e.name : '$prefix/${e.name}';
        final expanded = e.isDir && ui.expanded.contains(rel);
        rows.add(
          _VisibleRow.entry(
            entry: e,
            relativePath: rel,
            depth: depth,
            expanded: expanded,
          ),
        );
        if (!expanded) continue;
        if (ui.loadingChildren.contains(rel) && !ui.children.containsKey(rel)) {
          rows.add(_VisibleRow.loading(relativePath: rel, depth: depth + 1));
        } else if (ui.childErrors[rel] != null &&
            !ui.children.containsKey(rel)) {
          rows.add(
            _VisibleRow.error(
              relativePath: rel,
              depth: depth + 1,
              error: ui.childErrors[rel]!,
            ),
          );
        } else {
          final children = ui.children[rel];
          if (children != null) addEntries(children, rel, depth + 1);
        }
      }
    }

    addEntries(pane.entries, '', 0);
    return rows;
  }

  Widget _entriesList(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
    Set<String> selected,
    dynamic l10n,
    bool touch,
  ) {
    final rows = _visibleRows(pane, ui);
    final l10nZh = l10n.isZh == true;
    return ListView.builder(
      physics: _fileScrollPhysics,
      padding: const EdgeInsets.symmetric(vertical: 2),
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        if (row.loading) {
          return FileLoadingRow(depth: row.depth);
        }
        if (row.error != null) {
          return Padding(
            padding: EdgeInsets.only(
              left: 30 + row.depth * 16.0,
              top: 4,
              bottom: 4,
            ),
            child: Text(
              '${l10n.t('fm_children_load_failed')}: ${row.error}',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          );
        }
        final e = row.entry!;
        final rel = row.relativePath;
        final isSelected = selected.contains(rel);
        final tile = FileEntryTile(
          name: e.name,
          isDir: e.isDir,
          modifiedLabel: formatFileTime(e.modified, l10nZh),
          modifiedTooltip: formatFileFullTime(e.modified),
          sizeLabel: _metaRight(l10n, ui, rel, e),
          permissions: e.permissions,
          ownerGroup: formatOwnerGroup(e.owner, e.group),
          depth: row.depth,
          expanded: row.expanded,
          showChevron: e.isDir,
          loadingChildren: ui.loadingChildren.contains(rel),
          selected: isSelected,
          dropHover: _dropHover.containsKey('${pane.pane}|$rel'),
          dragging: _isDraggingSelected(pane.pane, rel, selected),
          onTap: () => _tapEntry(
            pane,
            rel,
            e.isDir,
            selected,
            rows,
            onDoubleTap: touch ? null : () => _openEntry(pane, rel, e.isDir),
          ),
          onLongPress: () =>
              _showEntryMenu(pane, rel, e.isDir, e.name, selected, null),
          onSecondaryTapDown: (details) => _showEntryMenu(
            pane,
            rel,
            e.isDir,
            e.name,
            selected,
            details.globalPosition,
          ),
          onToggleExpand: e.isDir ? () => _toggleFolder(pane, rel) : null,
        );
        final draggable = _wrapDraggable(tile, pane, _dragNames(rel, selected));
        if (!e.isDir) return draggable;
        return _folderDropRegion(
          pane,
          ui,
          rel,
          _folderRowWithDropHighlight(tile, pane, rel, ui),
        );
      },
    );
  }

  Widget _folderRowWithDropHighlight(
    Widget tile,
    FilePaneData pane,
    String rel,
    _PaneUi ui,
  ) {
    // FileEntryTile already renders drop hover through its property; this
    // wrapper keeps the drop target lifecycle simple.
    return tile;
  }

  Widget _entriesDetails(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
    Set<String> selected,
    dynamic l10n,
    bool touch,
  ) {
    final rows = _visibleRows(pane, ui);
    final l10nZh = l10n.isZh == true;
    final scheme = Theme.of(context).colorScheme;
    final showPermissions = pane.entries.any(
      (e) => e.permissions != null && e.permissions!.isNotEmpty,
    );
    Widget headerCell(
      String label,
      String key, {
      required Alignment alignment,
    }) {
      final active = ui.sortKey == key;
      final arrow = ui.sortAsc ? Icons.arrow_upward : Icons.arrow_downward;
      return InkWell(
        onTap: () => unawaited(_sortBy(pane, ui, key)),
        child: Align(
          alignment: alignment,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (active) ...[
                Icon(arrow, size: 12, color: scheme.primary),
                const SizedBox(width: 2),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  color: active ? scheme.primary : scheme.onSurfaceVariant,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Container(
          height: 26,
          padding: const EdgeInsets.only(left: 2, right: 6),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
          ),
          child: Row(
            children: [
              const SizedBox(width: 15),
              const SizedBox(width: 16),
              const SizedBox(width: 5),
              Expanded(
                child: headerCell(
                  l10n.t('fm_col_name'),
                  'name',
                  alignment: Alignment.centerLeft,
                ),
              ),
              if (showPermissions) ...[
                const SizedBox(width: 8),
                SizedBox(
                  width: 140,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      l10n.t('fm_col_permissions_owner'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              SizedBox(
                width: 108,
                child: headerCell(
                  l10n.t('fm_col_modified'),
                  'modified',
                  alignment: Alignment.centerRight,
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 64,
                child: headerCell(
                  l10n.t('fm_col_size'),
                  'size',
                  alignment: Alignment.centerRight,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            physics: _fileScrollPhysics,
            padding: const EdgeInsets.symmetric(vertical: 2),
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              if (row.loading) return FileLoadingRow(depth: row.depth);
              if (row.error != null) {
                return Padding(
                  padding: EdgeInsets.only(
                    left: 30 + row.depth * 16.0,
                    top: 4,
                    bottom: 4,
                  ),
                  child: Text(
                    '${l10n.t('fm_children_load_failed')}: ${row.error}',
                    style: TextStyle(fontSize: 11, color: scheme.error),
                  ),
                );
              }
              final e = row.entry!;
              final rel = row.relativePath;
              final isSelected = selected.contains(rel);
              final rowWidget = FileDetailRow(
                name: e.name,
                isDir: e.isDir,
                modifiedLabel: formatFileTime(e.modified, l10nZh),
                modifiedTooltip: formatFileFullTime(e.modified),
                sizeLabel: _metaRight(l10n, ui, rel, e),
                permissions: showPermissions ? (e.permissions ?? '—') : null,
                ownerGroup: showPermissions
                    ? formatOwnerGroup(e.owner, e.group)
                    : null,
                depth: row.depth,
                expanded: row.expanded,
                loadingChildren: ui.loadingChildren.contains(rel),
                selected: isSelected,
                dropHover: _dropHover.containsKey('${pane.pane}|$rel'),
                onTap: () => _tapEntry(
                  pane,
                  rel,
                  e.isDir,
                  selected,
                  rows,
                  onDoubleTap: touch
                      ? null
                      : () => _openEntry(pane, rel, e.isDir),
                ),
                onLongPress: () =>
                    _showEntryMenu(pane, rel, e.isDir, e.name, selected, null),
                onSecondaryTapDown: (details) => _showEntryMenu(
                  pane,
                  rel,
                  e.isDir,
                  e.name,
                  selected,
                  details.globalPosition,
                ),
                onToggleExpand: e.isDir ? () => _toggleFolder(pane, rel) : null,
              );
              final draggable = _wrapDraggable(
                rowWidget,
                pane,
                _dragNames(rel, selected),
              );
              if (!e.isDir) return draggable;
              return _folderDropRegion(pane, ui, rel, draggable);
            },
          ),
        ),
      ],
    );
  }

  Widget _entriesGrid(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
    Set<String> selected,
    dynamic l10n,
    bool touch,
  ) {
    final l10nZh = l10n.isZh == true;
    final entries = pane.entries;
    _schedulePreviewPrefetch(pane, ui, entries);
    final (maxExtent, mainExtent) = switch (_tileLevel.clamp(0, 2)) {
      0 => (112.0, 90.0),
      2 => (190.0, 146.0),
      _ => (144.0, 112.0),
    };
    final rows = [
      for (final entry in entries)
        _VisibleRow.entry(
          entry: entry,
          relativePath: entry.name,
          depth: 0,
          expanded: false,
        ),
    ];
    return GridView.builder(
      physics: _fileScrollPhysics,
      padding: const EdgeInsets.all(6),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: maxExtent,
        mainAxisExtent: mainExtent,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final e = entries[index];
        final rel = e.name;
        final isSelected = selected.contains(rel);
        final children = e.isDir ? ui.children[rel] : null;
        final preview = children?.map((c) => c.name).toList(growable: false);
        final tile = FileGridTile(
          name: e.name,
          isDir: e.isDir,
          modifiedLabel: formatFileTime(e.modified, l10nZh),
          modifiedTooltip: formatFileFullTime(e.modified),
          sizeLabel: _metaRight(l10n, ui, rel, e),
          childrenPreview: preview ?? const [],
          selected: isSelected,
          dropHover: _dropHover.containsKey('${pane.pane}|$rel'),
          dragging: _isDraggingSelected(pane.pane, rel, selected),
          onTap: () => _tapEntry(
            pane,
            rel,
            e.isDir,
            selected,
            rows,
            onDoubleTap: touch ? null : () => _openEntry(pane, rel, e.isDir),
          ),
          onLongPress: () =>
              _showEntryMenu(pane, rel, e.isDir, e.name, selected, null),
          onSecondaryTapDown: (details) => _showEntryMenu(
            pane,
            rel,
            e.isDir,
            e.name,
            selected,
            details.globalPosition,
          ),
        );
        final draggable = _wrapDraggable(tile, pane, _dragNames(rel, selected));
        if (!e.isDir) return draggable;
        return _folderDropRegion(pane, ui, rel, draggable);
      },
    );
  }

  Widget _searchResultsView(
    FilePaneData pane,
    _PaneUi ui,
    Set<String> selected,
    dynamic l10n,
    bool touch,
  ) {
    final results = ui.searchResults ?? const <FileSearchResultData>[];
    final scheme = Theme.of(context).colorScheme;
    final l10nZh = l10n.isZh == true;
    final rows = [
      for (final res in results)
        _VisibleRow.entry(
          entry: FileEntryData(
            name: res.name,
            isDir: res.isDir,
            size: res.size,
            modified: res.modified,
          ),
          relativePath: res.relativePath,
          depth: 0,
          expanded: false,
        ),
    ];
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          color: scheme.secondaryContainer.withValues(alpha: .35),
          child: Row(
            children: [
              Text(
                l10n.t('fm_search_results', {'count': results.length}),
                style: const TextStyle(fontSize: 11.5),
              ),
              const Spacer(),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 26),
                ),
                onPressed: () => _clearSearch(pane, ui),
                child: Text(l10n.t('fm_search_clear')),
              ),
            ],
          ),
        ),
        Expanded(
          child: results.isEmpty
              ? EmptyState(
                  dense: true,
                  icon: Icons.search_off,
                  title: l10n.t('fm_search_no_results'),
                )
              : ListView.builder(
                  physics: _fileScrollPhysics,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  itemCount: results.length,
                  itemBuilder: (context, index) {
                    final r = results[index];
                    final rel = r.relativePath;
                    final isSelected = selected.contains(rel);
                    final tile = FileEntryTile(
                      name: r.name,
                      isDir: r.isDir,
                      modifiedLabel: formatFileTime(r.modified, l10nZh),
                      modifiedTooltip: formatFileFullTime(r.modified),
                      sizeLabel: r.isDir ? '—' : formatBytes(r.size),
                      pathHint: _relativeParent(rel),
                      selected: isSelected,
                      onTap: () => _tapEntry(
                        pane,
                        rel,
                        r.isDir,
                        selected,
                        rows,
                        onDoubleTap: touch
                            ? null
                            : () => _revealSearchResult(pane, ui, r),
                      ),
                      onLongPress: () => _showEntryMenu(
                        pane,
                        rel,
                        r.isDir,
                        r.name,
                        selected,
                        null,
                      ),
                      onSecondaryTapDown: (details) => _showEntryMenu(
                        pane,
                        rel,
                        r.isDir,
                        r.name,
                        selected,
                        details.globalPosition,
                      ),
                    );
                    return _wrapDraggable(
                      tile,
                      pane,
                      _dragNames(rel, selected),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _schedulePreviewPrefetch(
    FilePaneData pane,
    _PaneUi ui,
    List<FileEntryData> entries,
  ) {
    if (!_isGrid(_controller.prefs.fileViewMode)) return;
    var scheduled = 0;
    for (final e in entries) {
      if (!e.isDir) continue;
      if (ui.children.containsKey(e.name) ||
          ui.loadingChildren.contains(e.name) ||
          ui.previewRequested.contains(e.name)) {
        continue;
      }
      if (scheduled >= 12) break;
      ui.previewRequested.add(e.name);
      scheduled++;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadChildren(pane, e.name));
      });
    }
  }

  String _metaRight(dynamic l10n, _PaneUi ui, String rel, FileEntryData e) {
    if (!e.isDir) return formatBytes(e.size);
    final children = ui.children[rel];
    if (children != null) {
      return l10n.t('fm_items', {'count': children.length});
    }
    return '—';
  }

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
    return DragItemWidget(
      allowedOperations: _dragOutOperations,
      dragItemProvider: (request) async {
        final item = DragItem(localData: payload);
        return item;
      },
      child: DraggableWidget(
        // A touchscreen used in pointer mode must still be able to long-press.
        isLocationDraggable: (_) =>
            _lastDragPointerKind != PointerDeviceKind.touch,
        onDragConfiguration: (config, session) =>
            _configureDrag(config, session, payload),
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
    Map<String, dynamic> payload,
  ) async {
    final pane = payload['pane'] as String;
    final names = (payload['names'] as List).cast<String>();
    try {
      final data = await _controller.bridge.filesPrepareDrag(
        widget.sessionId,
        pane,
        names,
      );
      if (data.error != null || data.paths.isEmpty) {
        if (mounted) {
          _error(
            _controller.l10n.t('fm_drag_failed', {
              'error': data.error ?? 'empty',
            }),
          );
        }
        return null;
      }
      if (data.tempDir != null) {
        _tempDirs.add(data.tempDir!);
        final temp = data.tempDir!;
        void listener() {
          if (session.dragCompleted.value != null) {
            session.dragCompleted.removeListener(listener);
            _tempDirs.remove(temp);
            _controller.bridge.filesCleanupTempDir(temp);
          }
        }

        session.dragCompleted.addListener(listener);
      }
      if (config.items.isEmpty) return null;
      final image = config.items.first.image;
      final items = <DragConfigurationItem>[];
      for (var i = 0; i < data.paths.length; i++) {
        final name = names.length == data.paths.length
            ? names[i].split(RegExp(r'[/\\]')).last
            : names.first.split(RegExp(r'[/\\]')).last;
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
        _error(_controller.l10n.t('fm_drag_failed', {'error': '$e'}));
      }
      return null;
    }
  }

  Widget _paneDropRegion(FilePaneData pane, _PaneUi ui, Widget child) {
    final destDir = pane.cwd;
    final hoverKey = '${pane.pane}|';
    return DropRegion(
      formats: const [Formats.fileUri],
      hitTestBehavior: HitTestBehavior.translucent,
      onDropEnter: (_) => _setDropHover(hoverKey, true),
      onDropLeave: (_) => _setDropHover(hoverKey, false),
      onDropEnded: (_) => _setDropHover(hoverKey, false),
      onDropOver: (event) => _dropOperation(event, pane.pane, destDir, ui: ui),
      onPerformDrop: (event) {
        final items = List<DropItem>.of(event.session.items);
        final pathsFuture = _collectDroppedPaths(items);
        final localPayloads = _collectLocalPayloads(items);
        unawaited(
          _finishDrop(
            pane: pane,
            destDir: destDir,
            items: items,
            localPayloads: localPayloads,
            pathsFuture: pathsFuture,
            operation: event.acceptedOperation,
            ui: ui,
          ),
        );
        return Future<void>.value();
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
      onDropEnded: (_) {
        _setDropHover(hoverKey, false);
        _cancelAutoExpand(hoverKey);
      },
      onDropOver: (event) =>
          _dropOperation(event, pane.pane, destDir, ui: ui, folderRel: rel),
      onPerformDrop: (event) {
        final items = List<DropItem>.of(event.session.items);
        final pathsFuture = _collectDroppedPaths(items);
        final localPayloads = _collectLocalPayloads(items);
        unawaited(
          _finishDrop(
            pane: pane,
            destDir: destDir,
            items: items,
            localPayloads: localPayloads,
            pathsFuture: pathsFuture,
            operation: event.acceptedOperation,
            ui: ui,
          ),
        );
        return Future<void>.value();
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

  Future<List<String>> _collectDroppedPaths(List<DropItem> items) async {
    final futures = <Future<List<String>>>[];
    for (final item in items) {
      if (item.localData != null) continue;
      final reader = item.dataReader;
      if (reader == null || !reader.canProvide(Formats.fileUri)) continue;
      final completer = Completer<List<String>>();
      reader.getValue<Uri>(
        Formats.fileUri,
        (uri) {
          final path = uri != null && uri.isScheme('file')
              ? uri.toFilePath()
              : null;
          if (!completer.isCompleted) {
            completer.complete(path == null ? const [] : [path]);
          }
        },
        onError: (_) {
          if (!completer.isCompleted) completer.complete(const []);
        },
      );
      futures.add(
        completer.future.timeout(
          const Duration(seconds: 10),
          onTimeout: () => const [],
        ),
      );
    }
    final lists = await Future.wait(futures);
    return lists.expand((e) => e).toList(growable: false);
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
    required List<DropItem> items,
    required List<Map<String, dynamic>> localPayloads,
    required Future<List<String>> pathsFuture,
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
      final paths = await pathsFuture;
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
    if (_dropHover.containsKey(key) == value) return;
    if (mounted) {
      setState(() {
        if (value) {
          _dropHover[key] = '1';
        } else {
          _dropHover.remove(key);
        }
      });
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
    ui.previewRequested.clear();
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

  void _openEntry(FilePaneData pane, String rel, bool isDir) {
    if (isDir) {
      unawaited(_navigate(pane.pane, _joinPath(pane.cwd, rel)));
    } else {
      unawaited(_openFile(pane, rel));
    }
  }

  Future<void> _openFile(
    FilePaneData pane,
    String rel, {
    bool withChooser = false,
  }) async {
    final l10n = _controller.l10n;
    try {
      final data = await _controller.bridge.filesOpen(
        widget.sessionId,
        pane.pane,
        rel,
        withChooser: withChooser,
      );
      if (!mounted) return;
      if (data.kind == 'text') {
        await showTextEditorDialog(
          context,
          sessionId: widget.sessionId,
          data: data,
        );
        if (!mounted) return;
        _poll();
        _refreshExpanded(pane.pane);
      } else if (data.kind == 'error') {
        _error(data.message ?? l10n.t('file_open_failed'));
      } else if (data.message != null && data.message!.isNotEmpty) {
        _error(data.message);
      }
    } catch (e) {
      if (mounted) _error('$e');
    }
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
          _poll();
          _refreshExpanded(item.pane);
          continue;
        }
        final key = '${item.id}:${item.signature}';
        if (!_promptedExternal.add(key)) continue;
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
      _poll();
      _refreshExpanded(item.pane);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.t('saved_to_remote'))));
      }
    } catch (e) {
      if (mounted) _error('$e');
    }
  }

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
    final now = DateTime.now();
    final tapKey = '${pane.pane}|${pane.cwd}|$rel';
    final isDouble =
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
    setState(() {
      _activePane = pane.pane;
      if (keyboard.isShiftPressed && _anchor[pane.pane] != null) {
        final names = rows.map((r) => r.relativePath).toList(growable: false);
        final a = names.indexOf(_anchor[pane.pane]!);
        final b = names.indexOf(rel);
        if (a >= 0 && b >= 0) {
          selected
            ..clear()
            ..addAll(names.sublist(a < b ? a : b, (a > b ? a : b) + 1));
          return;
        }
      }
      if (keyboard.isControlPressed || keyboard.isMetaPressed) {
        if (!selected.add(rel)) selected.remove(rel);
      } else {
        selected
          ..clear()
          ..add(rel);
      }
      _anchor[pane.pane] = rel;
    });
  }

  Future<void> _refresh() async {
    await _controller.bridge.filesRefresh(widget.sessionId);
    _poll();
  }

  Future<void> _setClipboard(String pane, Set<String> names, bool cut) async {
    if (names.isEmpty) return;
    final res = await _controller.bridge.filesSetClipboard(
      widget.sessionId,
      pane,
      names.toList(),
      cut,
    );
    if (!res.ok) _error(res.message);
    _poll();
  }

  Future<void> _paste() async {
    final frame = _frame;
    if (frame == null) return;
    final panes = _allPanes(frame);
    if (panes.isEmpty) return;
    final paneData = _effectiveActive(panes);
    final pane = paneData.pane;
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
    _poll();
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
    _poll();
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
    _poll();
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
    _poll();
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
    );
    if (!mounted || !saved) return;
    _poll();
    _refreshExpanded(pane);
  }

  Widget _storageUsage(
    BuildContext context,
    FilePaneData pane,
    dynamic l10n,
  ) {
    final total = _asDouble(pane.storageTotal);
    if (total <= 0) return const SizedBox.shrink();
    final avail = _asDouble(pane.storageAvail).clamp(0.0, total).toDouble();
    final ratio = ((total - avail) / total).clamp(0.0, 1.0).toDouble();
    final scheme = Theme.of(context).colorScheme;
    final label = l10n.t('fm_storage_usage', {
      'percent': (ratio * 100).toStringAsFixed(0),
      'avail': formatBytes(_asDouble(pane.storageAvail)),
      'total': formatBytes(_asDouble(pane.storageTotal)),
    });
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 400),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 34,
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
          const SizedBox(width: 5),
          Flexible(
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
    );
  }

  double _asDouble(Object? value) {
    if (value is BigInt) return value.toDouble();
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0;
    return 0;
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
    final entries = <(String, String, IconData)>[
      if (isDir)
        ('open', l10n.t('open'), Icons.folder_open_outlined)
      else ...[
        ('open', l10n.t('open'), Icons.open_in_new_outlined),
        ('open_with', l10n.t('open_with'), Icons.apps_outlined),
      ],
      ('info', l10n.t('file_properties'), Icons.info_outline),
      ('rename', l10n.t('rename'), Icons.drive_file_rename_outline),
      ('copy', l10n.t('copy'), Icons.copy),
      ('cut', l10n.t('cut'), Icons.content_cut),
      ('delete', l10n.t('delete'), Icons.delete_outline),
    ];
    String? action;
    if (_touchInput || globalPosition == null) {
      action = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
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
                  leading: Icon(entry.$3, size: 19),
                  title: Text(entry.$2),
                  onTap: () => Navigator.pop(context, entry.$1),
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
    switch (action) {
      case 'open':
        if (isDir) {
          unawaited(_navigate(pane.pane, _joinPath(pane.cwd, rel)));
        } else {
          await _openFile(pane, rel);
        }
      case 'open_with':
        if (!isDir) await _openFile(pane, rel, withChooser: true);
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
                      icon: const Icon(Icons.stop_circle_outlined, size: 16),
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
                      icon: const Icon(Icons.replay, size: 16),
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
                                Icon(
                                  switch (t.state) {
                                    'done' => Icons.check_circle_outline,
                                    'failed' => Icons.error_outline,
                                    'cancelled' => Icons.cancel_outlined,
                                    'running' => Icons.swap_vert,
                                    _ => Icons.schedule,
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

  bool get _touchInput => _controller.prefs.inputMode == 'touch';

  void _error(String? message) {
    if (message == null || message.isEmpty) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _ToolbarButton extends StatelessWidget {
  const _ToolbarButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final Widget icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: icon,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
      style: IconButton.styleFrom(
        minimumSize: const Size(30, 30),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      ),
    );
  }
}

class _CtrlWheelScrollPhysics extends ClampingScrollPhysics {
  const _CtrlWheelScrollPhysics({super.parent});

  @override
  _CtrlWheelScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _CtrlWheelScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) {
    if (HardwareKeyboard.instance.isControlPressed) return false;
    return super.shouldAcceptUserOffset(position);
  }
}

const _fileScrollPhysics = _CtrlWheelScrollPhysics();

String _baseName(String path) {
  final idx = path.lastIndexOf(RegExp(r'[/\\]'));
  return idx >= 0 ? path.substring(idx + 1) : path;
}

String _relativeParent(String rel) {
  final idx = rel.lastIndexOf(RegExp(r'[/\\]'));
  return idx >= 0 ? rel.substring(0, idx) : '';
}

String _joinPath(String base, String rel) {
  if (rel.isEmpty) return base;
  final sep = base.contains('\\') && !base.contains('/') ? '\\' : '/';
  if (base.endsWith('/') || base.endsWith('\\')) return '$base$rel';
  return '$base$sep$rel';
}
