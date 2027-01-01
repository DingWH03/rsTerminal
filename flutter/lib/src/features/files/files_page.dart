import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

import '../../app/app.dart';
import '../../app/app_log.dart';
import '../../app/app_shortcuts.dart';
import '../../app/app_tokens.dart';
import '../../app/standalone_editor_page.dart';
import '../../rust/api/types.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/widgets.dart';
import 'file_activity_footer.dart';
import 'file_entry_tile.dart';
import 'file_interaction.dart';
import 'file_drag.dart';
import 'file_preview_policy.dart';
import 'file_properties_dialog.dart';
import 'system_file_clipboard.dart';
import 'open_with_dialog.dart';

part 'files_page_models.dart';
part 'files_page_toolbar.dart';
part 'files_page_render.dart';
part 'files_page_drag.dart';
part 'files_page_actions.dart';
part 'files_page_operations.dart';

class FilesPage extends StatefulWidget {
  const FilesPage({super.key, required this.sessionId});

  final String sessionId;

  @override
  State<FilesPage> createState() => _FilesPageState();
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
  String? _lastTapKey;
  DateTime? _lastTapAt;
  PointerDeviceKind? _lastDragPointerKind;
  final Map<String, Timer> _autoExpandTimers = {};
  final Map<String, String> _dropHover = {};
  final FocusNode _pageFocus = FocusNode(debugLabel: 'files-page');
  int _tileLevel = 1;
  bool _prefInitDone = false;
  bool _activePaneInitialized = false;
  bool _editorWasVisible = false;
  bool _polling = false;
  String? _lastPollError;

  AppController get _controller => AppScope.of(context);

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(
      const Duration(milliseconds: 300),
      (_) => unawaited(_poll()),
    );
    _externalTimer = Timer.periodic(
      const Duration(milliseconds: 700),
      (_) => unawaited(_pollExternalOpens()),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_poll());
    });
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
    super.dispose();
  }

  _PaneUi _paneUi(String pane) => _ui.putIfAbsent(pane, _PaneUi.new);

  Set<String> _selectedFor(String pane) =>
      _selected.putIfAbsent(pane, () => <String>{});

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_frame != null) return;
    unawaited(_poll());
  }

  Future<void> _poll() async {
    if (!mounted || _polling) return;
    _polling = true;
    try {
      final revision = await _controller.bridge.filesRevision(widget.sessionId);
      if (!mounted) return;
      final current = _frame;
      if (current == null || revision != _remoteRevision) {
        final frame = await _controller.bridge.filesFrame(widget.sessionId);
        if (!mounted || frame == null) return;
        _lastPollError = null;
        _remoteRevision = revision;
        _applyFrame(frame);
      } else if (current.transfer.active) {
        // Transfer progress is polled through a lightweight endpoint so large
        // directory listings are not rebuilt/re-encoded on every tick.
        final transfer = await _controller.bridge.filesTransfer(
          widget.sessionId,
        );
        if (!mounted || transfer == null) return;
        _lastPollError = null;
        final latest = _frame;
        if (latest != null && transfer != latest.transfer) {
          setState(() {
            _frame = FileManagerFrame(
              sessionId: latest.sessionId,
              title: latest.title,
              mode: latest.mode,
              panes: latest.panes,
              activePane: latest.activePane,
              clipboardCount: latest.clipboardCount,
              clipboardCut: latest.clipboardCut,
              clipboardFromRemote: latest.clipboardFromRemote,
              status: latest.status,
              transfer: transfer,
            );
          });
        }
      } else {
        _lastPollError = null;
      }
    } catch (e) {
      if (_lastPollError != '$e') {
        _lastPollError = '$e';
        AppLog.warn('files page poll failed: $e', target: 'rsterm::files');
      }
    } finally {
      _polling = false;
    }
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
        final history = ui.history;
        final idx = ui.historyIndex;
        if (history.isEmpty) {
          history.add(pane.cwd);
          ui.historyIndex = 0;
        } else if (idx < 0 ||
            idx >= history.length ||
            history[idx] != pane.cwd) {
          if (idx >= 0 && idx + 1 < history.length) {
            history.removeRange(idx + 1, history.length);
          }
          if (history.isEmpty || history.last != pane.cwd) {
            history.add(pane.cwd);
          }
          ui.historyIndex = history.length - 1;
        }
        ui.lastCwd = pane.cwd;
        _selectedFor(pane.pane).clear();
        _anchor[pane.pane] = null;
        ui.searchResults = null;
        ui.searching = false;
        ui.searchQuery = null;
        ui.expanded.clear();
        ui.children.clear();
        ui.loadingChildren.clear();
        ui.childErrors.clear();
        _resetPreviews(ui);
        ui.search.clear();
        ui.searchInitialized = true;
      } else {
        _pruneSelection(pane, ui);
      }
      if (entriesChanged && !cwdChanged) {
        _resetPreviews(ui);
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
    if (_editorWasVisible && !controller.editorVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_controller.editorVisible) _pageFocus.requestFocus();
      });
    }
    _editorWasVisible = controller.editorVisible;
    final panes = _allPanes(frame);
    final singlePref = controller.prefs.filePaneLayout == 'single';
    final active = singlePref ? _primaryPane(panes) : _activePaneData(panes);
    final showBoth = !singlePref && panes.length > 1;
    final visiblePanes = showBoth ? panes : [active];
    final selected = _selectedFor(active.pane);
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: DropMonitor(
        formats: const [Formats.fileUri],
        onDropLeave: (_) => _clearDropState(),
        onDropEnded: (_) => _clearDropState(),
        child: LayoutBuilder(
          builder: (context, constraints) {
            return Focus(
              focusNode: _pageFocus,
              autofocus: true,
              onKeyEvent: _onPageKey,
              child: Listener(
                onPointerSignal: _onFilePointerSignal,
                child: Column(
                  children: [
                    _toolbar(
                      context,
                      frame,
                      active,
                      l10n,
                      constraints.maxWidth,
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: showBoth
                          ? Row(
                              children: [
                                for (
                                  var i = 0;
                                  i < visiblePanes.length;
                                  i++
                                ) ...[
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
                    FileActivityFooter(
                      l10n: l10n,
                      storageTotal: active.storageTotal,
                      storageAvail: active.storageAvail,
                      transfer: frame.transfer,
                      openJobs: controller.openJobsForSession(widget.sessionId),
                      onCancelTransfer: () => unawaited(
                        _controller.bridge.filesTransferCancel(
                          widget.sessionId,
                        ),
                      ),
                      onRetryTransfer: () => unawaited(
                        _controller.bridge
                            .filesTransferRetry(widget.sessionId)
                            .whenComplete(_poll),
                      ),
                      onShowTransferQueue: () => _showTransferQueue(frame),
                      onCancelOpenJob: _controller.cancelOpenJob,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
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
          _pageFocus.requestFocus();
        } else if (ui.search.text.isNotEmpty || ui.searchResults != null) {
          _clearSearch(active, ui);
        } else {
          ui.searchFocus.unfocus();
          _pageFocus.requestFocus();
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
}
