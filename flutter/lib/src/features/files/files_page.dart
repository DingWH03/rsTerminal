import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart';

class FilesPage extends StatefulWidget {
  const FilesPage({
    super.key,
    required this.sessionId,
    this.maximized = false,
    this.onClose,
    this.onToggleMaximize,
  });

  final String sessionId;
  final bool maximized;
  final VoidCallback? onClose;
  final VoidCallback? onToggleMaximize;

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  Timer? _timer;
  FileManagerFrame? _frame;
  String _activePane = 'right';
  final Map<String, Set<String>> _selected = {};
  final Map<String, TextEditingController> _path = {};
  final Map<String, FocusNode> _pathFocus = {};
  final Map<String, String?> _anchor = {};
  final TextEditingController _filter = TextEditingController();
  final TextEditingController _search = TextEditingController();
  final Map<String, Timer> _autoDebounce = {};
  final Map<String, List<String>> _suggestions = {};
  List<FileEntryData>? _searchResults;
  bool _searching = false;
  bool _searchOpen = false;
  bool _searchRecursive = true;
  bool _searchRegex = false;
  bool _searchCase = false;
  String _sortKey = 'name';
  bool _sortAsc = true;
  bool _showHidden = false;
  bool _optionsLoaded = false;
  String? _optionsPane;

  AppController get _controller => AppScope.of(context);

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 300), (_) => _poll());
    WidgetsBinding.instance.addPostFrameCallback((_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in _path.values) {
      c.dispose();
    }
    for (final f in _pathFocus.values) {
      f.dispose();
    }
    _filter.dispose();
    _search.dispose();
    for (final t in _autoDebounce.values) {
      t.cancel();
    }
    super.dispose();
  }

  TextEditingController _pathController(String pane) =>
      _path.putIfAbsent(pane, () => TextEditingController());

  FocusNode _pathFocusNode(String pane) =>
      _pathFocus.putIfAbsent(pane, () => FocusNode());

  void _poll() {
    if (!mounted) return;
    try {
      final frame = _controller.bridge.filesFrame(widget.sessionId);
      if (frame == null) return;
      if (_frame != null && _sameFileManagerFrame(_frame!, frame)) return;
      if (!_panes(frame).any((p) => p.pane == _activePane)) {
        _activePane = frame.activePane;
      }
      if (!_optionsLoaded || _optionsPane != _activePane) {
        final pane = _panes(frame).firstWhere(
          (p) => p.pane == _activePane,
          orElse: () => _panes(frame).first,
        );
        _sortKey = pane.sortKey;
        _sortAsc = pane.sortAsc;
        _showHidden = pane.showHidden;
        _filter.text = pane.filter;
        _optionsLoaded = true;
        if (_optionsPane != _activePane) {
          _searchResults = null;
        }
        _optionsPane = _activePane;
      }
      for (final pane in frame.panes) {
        final focus = _pathFocusNode(pane.pane);
        if (!focus.hasFocus) {
          _pathController(pane.pane).text = pane.cwd;
        }
        final sel = _selected.putIfAbsent(pane.pane, () => <String>{});
        sel.removeWhere((name) => !pane.entries.any((e) => e.name == name));
      }
      setState(() => _frame = frame);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final l10n = controller.l10n;
    final frame = _frame;
    if (frame == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final panes = _panes(frame);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final activePane = panes.firstWhere(
          (p) => p.pane == _activePane,
          orElse: () => panes.first,
        );
        return Column(
          children: [
            _toolbar(context, frame, l10n),
            if (_searchOpen) _searchBar(context, l10n),
            if (frame.transfer.active) _transferBar(context, frame, l10n),
            const Divider(height: 1),
            if (!wide && panes.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                child: SegmentedButton<String>(
                  segments: [
                    for (final p in panes)
                      ButtonSegment(
                        value: p.pane,
                        label: Text(_paneLabel(l10n, p.pane)),
                      ),
                  ],
                  selected: {activePane.pane},
                  onSelectionChanged: (v) =>
                      setState(() => _activePane = v.first),
                ),
              ),
            Expanded(
              child: wide
                  ? Row(
                      children: [
                        for (var i = 0; i < panes.length; i++) ...[
                          if (i > 0)
                            Container(
                              width: 1,
                              color: Theme.of(context).dividerColor,
                            ),
                          Expanded(child: _paneView(context, panes[i], l10n)),
                        ],
                      ],
                    )
                  : _paneView(context, activePane, l10n),
            ),
          ],
        );
      },
    );
  }

  List<FilePaneData> _panes(FileManagerFrame frame) {
    final all = frame.mode == 'ssh_sftp'
        ? frame.panes.where((p) => p.pane != 'left').toList()
        : frame.panes.where((p) => p.pane != 'remote').toList();
    if (_controller.prefs.filePaneLayout == 'single' && all.length > 1) {
      for (final pane in all) {
        if (pane.pane == _activePane) return [pane];
      }
      return [all.first];
    }
    return all;
  }

  String _paneLabel(dynamic l10n, String pane) => switch (pane) {
    'remote' => l10n.t('home_remote_files'),
    'left' => l10n.t('fm_pane_left'),
    _ => l10n.t('fm_pane_right'),
  };

  Widget _toolbar(BuildContext context, FileManagerFrame frame, dynamic l10n) {
    final scheme = Theme.of(context).colorScheme;
    final filterField = TextField(
      controller: _filter,
      style: const TextStyle(fontSize: 11.5),
      decoration: InputDecoration(
        isDense: true,
        hintText: l10n.t('fm_filter'),
        prefixIcon: const Icon(Icons.search, size: 15),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 30,
          minHeight: 30,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      ),
      onChanged: (_) => _applyOptions(),
    );
    final sortMenu = SizedBox(
      width: 34,
      height: 34,
      child: PopupMenuButton<String>(
        tooltip: l10n.t('fm_sort_by'),
        padding: EdgeInsets.zero,
        position: PopupMenuPosition.under,
        child: const Center(child: Icon(Icons.sort, size: 18)),
        onSelected: (value) {
          setState(() {
            if (value == 'toggle') {
              _sortAsc = !_sortAsc;
            } else {
              _sortKey = value;
              _sortAsc = true;
            }
          });
          _applyOptions();
        },
        itemBuilder: (context) => [
          CheckedPopupMenuItem(
            value: 'name',
            checked: _sortKey == 'name',
            child: Text(l10n.t('fm_col_name')),
          ),
          CheckedPopupMenuItem(
            value: 'size',
            checked: _sortKey == 'size',
            child: Text(l10n.t('fm_col_size')),
          ),
          CheckedPopupMenuItem(
            value: 'modified',
            checked: _sortKey == 'modified',
            child: Text(l10n.t('fm_col_modified')),
          ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'toggle',
            child: Text('${l10n.t('fm_sort_by')} ${_sortAsc ? '↑' : '↓'}'),
          ),
        ],
      ),
    );
    final hiddenButton = _FileToolbarButton(
      icon: Icon(
        _showHidden ? Icons.visibility : Icons.visibility_off_outlined,
        size: 18,
        color: _showHidden ? scheme.primary : null,
      ),
      tooltip: l10n.t('fm_show_hidden'),
      onPressed: () {
        setState(() => _showHidden = !_showHidden);
        _applyOptions();
      },
    );
    final upButton = _FileToolbarButton(
      icon: const Icon(Icons.arrow_upward, size: 18),
      tooltip: l10n.t('parent_folder'),
      onPressed: () => _navigateUp(),
    );
    final refreshButton = _FileToolbarButton(
      icon: const Icon(Icons.refresh, size: 18),
      tooltip: l10n.t('refresh'),
      onPressed: () async {
        await _controller.bridge.filesRefresh(widget.sessionId);
        _poll();
      },
    );
    final createButton = _FileToolbarButton(
      icon: const Icon(Icons.create_new_folder_outlined, size: 18),
      tooltip: l10n.t('create'),
      onPressed: () => _createFolder(),
    );
    final pasteButton = _FileToolbarButton(
      icon: Badge(
        isLabelVisible: frame.clipboardCount > 0,
        label: Text('${frame.clipboardCount}'),
        child: const Icon(Icons.content_paste_outlined, size: 18),
      ),
      tooltip: l10n.t('paste'),
      onPressed: frame.clipboardCount > 0 ? () => _paste() : null,
    );
    final searchButton = _FileToolbarButton(
      icon: Icon(
        _searchOpen ? Icons.search_off : Icons.search,
        size: 18,
        color: _searchOpen ? scheme.primary : null,
      ),
      tooltip: l10n.t('fm_search_toggle'),
      onPressed: () => setState(() => _searchOpen = !_searchOpen),
    );
    final transferButton = _FileToolbarButton(
      icon: const Icon(Icons.swap_vert, size: 18),
      tooltip: l10n.t('fm_transfer_queue'),
      onPressed: () => _showTransferQueue(frame),
    );
    final maximizeButton = widget.onToggleMaximize == null
        ? null
        : _FileToolbarButton(
            icon: Icon(
              widget.maximized ? Icons.close_fullscreen : Icons.open_in_full,
              size: 18,
            ),
            tooltip: l10n.t(widget.maximized ? 'restore' : 'maximize'),
            onPressed: widget.onToggleMaximize,
          );
    final closeButton = widget.onClose == null
        ? null
        : _FileToolbarButton(
            icon: Icon(Icons.close, size: 18, color: scheme.error),
            tooltip: l10n.t('close_session'),
            onPressed: widget.onClose,
          );
    final overflowMenu = SizedBox(
      width: 34,
      height: 34,
      child: PopupMenuButton<String>(
        tooltip: l10n.t('fm_touch_menu'),
        padding: EdgeInsets.zero,
        position: PopupMenuPosition.under,
        child: const Center(child: Icon(Icons.more_horiz, size: 18)),
        onSelected: (value) => unawaited(_handleOverflowAction(value, frame)),
        itemBuilder: (context) => [
          PopupMenuItem(value: 'up', child: Text(l10n.t('parent_folder'))),
          PopupMenuItem(value: 'refresh', child: Text(l10n.t('refresh'))),
          PopupMenuItem(
            value: 'search',
            child: Text(l10n.t('fm_search_toggle')),
          ),
          PopupMenuItem(
            value: 'transfer',
            child: Text(l10n.t('fm_transfer_queue')),
          ),
          const PopupMenuDivider(),
          CheckedPopupMenuItem(
            value: 'hidden',
            checked: _showHidden,
            child: Text(l10n.t('fm_show_hidden')),
          ),
          PopupMenuItem(value: 'create', child: Text(l10n.t('create'))),
          PopupMenuItem(
            value: 'paste',
            enabled: frame.clipboardCount > 0,
            child: Text(l10n.t('paste')),
          ),
          const PopupMenuDivider(),
          CheckedPopupMenuItem(
            value: 'sort_name',
            checked: _sortKey == 'name',
            child: Text(l10n.t('fm_col_name')),
          ),
          CheckedPopupMenuItem(
            value: 'sort_size',
            checked: _sortKey == 'size',
            child: Text(l10n.t('fm_col_size')),
          ),
          CheckedPopupMenuItem(
            value: 'sort_modified',
            checked: _sortKey == 'modified',
            child: Text(l10n.t('fm_col_modified')),
          ),
          PopupMenuItem(
            value: 'sort_toggle',
            child: Text('${l10n.t('fm_sort_by')} ${_sortAsc ? '↑' : '↓'}'),
          ),
        ],
      ),
    );
    final title = Row(
      children: [
        Icon(Icons.folder_open_outlined, size: 17, color: scheme.primary),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            frame.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 760;
          if (constraints.maxWidth < 260) {
            return Row(
              children: [
                Expanded(child: title),
                overflowMenu,
                ?maximizeButton,
                ?closeButton,
              ],
            );
          }
          if (!narrow) {
            return Row(
              children: [
                Expanded(child: title),
                const SizedBox(width: 4),
                SizedBox(width: 168, child: filterField),
                const SizedBox(width: 4),
                sortMenu,
                hiddenButton,
                upButton,
                refreshButton,
                createButton,
                pasteButton,
                searchButton,
                transferButton,
                ?maximizeButton,
                ?closeButton,
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: title),
                  upButton,
                  refreshButton,
                  searchButton,
                  transferButton,
                  ?maximizeButton,
                  ?closeButton,
                ],
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  Expanded(child: filterField),
                  const SizedBox(width: 4),
                  sortMenu,
                  hiddenButton,
                  createButton,
                  pasteButton,
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _handleOverflowAction(
    String value,
    FileManagerFrame frame,
  ) async {
    switch (value) {
      case 'up':
        await _navigateUp();
      case 'refresh':
        await _controller.bridge.filesRefresh(widget.sessionId);
        _poll();
      case 'search':
        setState(() => _searchOpen = !_searchOpen);
      case 'transfer':
        _showTransferQueue(frame);
      case 'hidden':
        setState(() => _showHidden = !_showHidden);
        await _applyOptions();
      case 'create':
        await _createFolder();
      case 'paste':
        await _paste();
      case 'sort_name':
        setState(() {
          _sortKey = 'name';
          _sortAsc = true;
        });
        await _applyOptions();
      case 'sort_size':
        setState(() {
          _sortKey = 'size';
          _sortAsc = true;
        });
        await _applyOptions();
      case 'sort_modified':
        setState(() {
          _sortKey = 'modified';
          _sortAsc = true;
        });
        await _applyOptions();
      case 'sort_toggle':
        setState(() => _sortAsc = !_sortAsc);
        await _applyOptions();
    }
  }

  Widget _transferBar(
    BuildContext context,
    FileManagerFrame frame,
    dynamic l10n,
  ) {
    final t = frame.transfer;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
      color: scheme.surfaceContainerHighest.withValues(alpha: .4),
      child: Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t.label, style: const TextStyle(fontSize: 11.5)),
                const SizedBox(height: 3),
                LinearProgressIndicator(
                  value: t.progress.clamp(0, 1),
                  minHeight: 3,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.t('stop'),
            onPressed: () =>
                _controller.bridge.filesTransferCancel(widget.sessionId),
            icon: const Icon(Icons.stop_circle_outlined, size: 18),
          ),
          if (t.failed)
            IconButton(
              tooltip: l10n.t('fm_retry'),
              onPressed: () async {
                await _controller.bridge.filesTransferRetry(widget.sessionId);
                _poll();
              },
              icon: const Icon(Icons.replay, size: 18),
            ),
        ],
      ),
    );
  }

  Widget _searchBar(BuildContext context, dynamic l10n) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
      color: scheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  autofocus: true,
                  style: const TextStyle(fontSize: 12),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: l10n.t('fm_search_query'),
                    prefixIcon: const Icon(
                      Icons.find_in_page_outlined,
                      size: 16,
                    ),
                  ),
                  onSubmitted: (_) => _runSearch(),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: l10n.t('fm_search_toggle'),
                onPressed: _searchResults != null
                    ? () => setState(() {
                        _searchResults = null;
                        _search.clear();
                      })
                    : _runSearch,
                icon: _searching
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        _searchResults != null
                            ? Icons.close
                            : Icons.play_arrow_rounded,
                        size: 18,
                      ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              FilterChip(
                label: Text(l10n.t('fm_search_regex')),
                selected: _searchRegex,
                onSelected: (v) => setState(() => _searchRegex = v),
              ),
              FilterChip(
                label: Text(l10n.t('fm_search_match_case')),
                selected: _searchCase,
                onSelected: (v) => setState(() => _searchCase = v),
              ),
              FilterChip(
                label: Text(l10n.t('fm_search_recursive')),
                selected: _searchRecursive,
                onSelected: (v) => setState(() => _searchRecursive = v),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _runSearch() async {
    final query = _search.text.trim();
    if (query.isEmpty) return;
    final pane = _activePane;
    setState(() {
      _searchResults = null;
      _searching = true;
    });
    try {
      final results = await _controller.bridge.filesSearch(
        widget.sessionId,
        pane,
        query: query,
        regex: _searchRegex,
        caseSensitive: _searchCase,
        showHidden: _showHidden,
      );
      if (!mounted || pane != _activePane) return;
      setState(() {
        _searchResults = results;
        _searching = false;
      });
    } catch (_) {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _requestAutocomplete(String pane, String input) {
    _autoDebounce[pane]?.cancel();
    _autoDebounce[pane] = Timer(const Duration(milliseconds: 180), () async {
      try {
        final suggestions = await _controller.bridge.filesAutocomplete(
          widget.sessionId,
          pane,
          input,
        );
        if (!mounted) return;
        if (_pathController(pane).text != input) return;
        setState(() => _suggestions[pane] = suggestions);
      } catch (_) {}
    });
  }

  Widget _suggestionsView(FilePaneData pane, dynamic l10n) {
    final items = _suggestions[pane.pane] ?? const <String>[];
    if (items.isEmpty) return const SizedBox.shrink();
    return Material(
      elevation: 4,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 170),
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final path in items)
              ListTile(
                dense: true,
                leading: const Icon(Icons.subdirectory_arrow_right, size: 16),
                title: Text(
                  path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'RsTerminalMono',
                    fontSize: 11.5,
                  ),
                ),
                onTap: () {
                  _pathController(pane.pane).text = path;
                  setState(() => _suggestions[pane.pane] = const []);
                  _navigate(pane.pane, path);
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _searchResultsView(FilePaneData pane, dynamic l10n) {
    final results = _searchResults!;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          color: scheme.secondaryContainer.withValues(alpha: .4),
          child: Row(
            children: [
              Text(
                '${results.length} · ${l10n.t('fm_search_recursive')}',
                style: const TextStyle(fontSize: 11.5),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => setState(() {
                  _searchResults = null;
                  _search.clear();
                }),
                child: Text(l10n.t('fm_search_clear')),
              ),
            ],
          ),
        ),
        Expanded(
          child: results.isEmpty
              ? Center(child: Text(l10n.t('empty_folder')))
              : ListView.builder(
                  itemCount: results.length,
                  itemBuilder: (context, index) {
                    final e = results[index];
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        e.isDir
                            ? Icons.folder_outlined
                            : Icons.insert_drive_file_outlined,
                        size: 17,
                        color: e.isDir
                            ? const Color(0xFFD99A2B)
                            : scheme.onSurfaceVariant,
                      ),
                      title: Text(
                        e.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontFamily: 'RsTerminalMono',
                        ),
                      ),
                      subtitle: e.isDir
                          ? null
                          : Text(
                              formatBytes(e.size),
                              style: const TextStyle(fontSize: 10.5),
                            ),
                      onTap: () => _openEntry(pane, e),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _paneView(BuildContext context, FilePaneData pane, dynamic l10n) {
    final selected = _selected[pane.pane] ?? <String>{};
    final scheme = Theme.of(context).colorScheme;
    final active = pane.pane == _activePane;
    return Container(
      decoration: BoxDecoration(
        border: active
            ? Border.all(color: scheme.primary.withValues(alpha: .35))
            : null,
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 3),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _pathController(pane.pane),
                    focusNode: _pathFocusNode(pane.pane),
                    style: const TextStyle(
                      fontFamily: 'RsTerminalMono',
                      fontSize: 12,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 8,
                      ),
                      prefixIcon: const Icon(Icons.folder_outlined, size: 15),
                    ),
                    onSubmitted: (value) => _navigate(pane.pane, value),
                    onChanged: (value) =>
                        _requestAutocomplete(pane.pane, value),
                    onTap: () => setState(() => _activePane = pane.pane),
                  ),
                ),
                _FileToolbarButton(
                  icon: const Icon(Icons.arrow_upward, size: 17),
                  tooltip: l10n.t('parent_folder'),
                  onPressed: () => _navigateUp(pane.pane),
                ),
                _FileToolbarButton(
                  icon: const Icon(Icons.refresh, size: 17),
                  tooltip: l10n.t('refresh'),
                  onPressed: () async {
                    await _controller.bridge.filesRefresh(widget.sessionId);
                    _poll();
                  },
                ),
              ],
            ),
          ),
          _suggestionsView(pane, l10n),
          if (selected.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              color: scheme.secondaryContainer.withValues(alpha: .45),
              child: Row(
                children: [
                  Text(
                    '${selected.length}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  const SizedBox(width: 4),
                  _FileToolbarButton(
                    icon: const Icon(Icons.copy, size: 16),
                    tooltip: l10n.t('copy'),
                    onPressed: () => _setClipboard(pane.pane, selected, false),
                  ),
                  _FileToolbarButton(
                    icon: const Icon(Icons.content_cut, size: 16),
                    tooltip: l10n.t('cut'),
                    onPressed: () => _setClipboard(pane.pane, selected, true),
                  ),
                  _FileToolbarButton(
                    icon: const Icon(Icons.delete_outline, size: 16),
                    tooltip: l10n.t('delete'),
                    onPressed: () => _delete(pane.pane, selected.toList()),
                  ),
                  const Spacer(),
                  _FileToolbarButton(
                    icon: const Icon(Icons.close, size: 16),
                    tooltip: l10n.t('clear_selection'),
                    onPressed: () => setState(() => selected.clear()),
                  ),
                ],
              ),
            ),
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
            child: _searchResults != null && pane.pane == _activePane
                ? _searchResultsView(pane, l10n)
                : pane.loading && pane.entries.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : pane.entries.isEmpty
                ? EmptyState(
                    icon: Icons.folder_open,
                    title: l10n.t('empty_folder'),
                  )
                : _entriesView(pane, selected, l10n),
          ),
          Container(
            height: 21,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            alignment: Alignment.centerLeft,
            color: scheme.surfaceContainerLow,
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
        ],
      ),
    );
  }

  String _encodeDrag(String pane, String name) => '$pane\u0000$name';

  (String, String)? _decodeDrag(String data) {
    final i = data.indexOf('\u0000');
    if (i <= 0) return null;
    return (data.substring(0, i), data.substring(i + 1));
  }

  Widget _withDragSource(FilePaneData pane, FileEntryData e, Widget child) {
    return Draggable<String>(
      data: _encodeDrag(pane.pane, e.name),
      feedback: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(e.name, style: const TextStyle(fontSize: 12)),
        ),
      ),
      childWhenDragging: Opacity(opacity: .4, child: child),
      child: child,
    );
  }

  Widget _withFolderDrop(FilePaneData pane, FileEntryData e, Widget child) {
    if (!e.isDir) return child;
    final scheme = Theme.of(context).colorScheme;
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) {
        final src = _decodeDrag(details.data);
        if (src == null) return false;
        return !(src.$1 == pane.pane && src.$2 == e.name);
      },
      onAcceptWithDetails: (details) => _dropInto(pane, e.name, details.data),
      builder: (context, candidates, rejected) {
        return DecoratedBox(
          decoration: BoxDecoration(
            color: candidates.isNotEmpty
                ? scheme.primary.withValues(alpha: .18)
                : null,
            border: candidates.isNotEmpty
                ? Border.all(color: scheme.primary.withValues(alpha: .5))
                : null,
          ),
          child: child,
        );
      },
    );
  }

  Future<void> _dropInto(
    FilePaneData targetPane,
    String folder,
    String data,
  ) async {
    final src = _decodeDrag(data);
    if (src == null) return;
    final dest = _join(targetPane, folder);
    final res = await _controller.bridge.filesPasteInto(
      widget.sessionId,
      src.$1,
      [src.$2],
      targetPane.pane,
      dest,
      false,
    );
    if (!res.ok) _error(res.message);
    _poll();
  }

  Widget _entriesView(FilePaneData pane, Set<String> selected, dynamic l10n) {
    final mode = _controller.prefs.fileViewMode;
    if (mode == 'icons_small' || mode == 'icons_large') {
      return GridView.builder(
        padding: const EdgeInsets.all(6),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: mode == 'icons_large' ? 140 : 100,
          mainAxisExtent: mode == 'icons_large' ? 112 : 90,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
        ),
        itemCount: pane.entries.length,
        itemBuilder: (context, index) {
          final e = pane.entries[index];
          final isSelected = selected.contains(e.name);
          return _withDragSource(
            pane,
            e,
            _withFolderDrop(
              pane,
              e,
              Material(
                color: isSelected
                    ? Theme.of(context).colorScheme.secondaryContainer
                          .withValues(alpha: .55)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(9),
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: () => _tapEntry(pane, e, selected),
                  onDoubleTap: _touchInput ? null : () => _openEntry(pane, e),
                  onLongPress: () => _contextMenu(pane, e),
                  onSecondaryTap: () => _contextMenu(pane, e),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      children: [
                        Icon(
                          e.isDir
                              ? Icons.folder_rounded
                              : Icons.insert_drive_file_outlined,
                          size: mode == 'icons_large' ? 38 : 28,
                          color: e.isDir
                              ? const Color(0xFFD99A2B)
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 4),
                        Expanded(
                          child: Text(
                            e.name,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    }
    final details = mode == 'details';
    return LayoutBuilder(
      builder: (context, constraints) {
        final showSize = details && constraints.maxWidth >= 360;
        final showModified = details && constraints.maxWidth >= 520;
        return ListView.builder(
          itemCount: pane.entries.length,
          itemBuilder: (context, index) {
            final e = pane.entries[index];
            final isSelected = selected.contains(e.name);
            final scheme = Theme.of(context).colorScheme;
            return _withDragSource(
              pane,
              e,
              _withFolderDrop(
                pane,
                e,
                Material(
                  color: isSelected
                      ? scheme.secondaryContainer.withValues(alpha: .45)
                      : Colors.transparent,
                  child: InkWell(
                    onTap: () => _tapEntry(pane, e, selected),
                    onDoubleTap: _touchInput ? null : () => _openEntry(pane, e),
                    onLongPress: () => _contextMenu(pane, e),
                    onSecondaryTap: () => _contextMenu(pane, e),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            e.isDir
                                ? Icons.folder_outlined
                                : Icons.insert_drive_file_outlined,
                            size: 17,
                            color: e.isDir
                                ? const Color(0xFFD99A2B)
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 5,
                            child: Text(
                              e.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                          if (showSize) ...[
                            SizedBox(
                              width: 86,
                              child: Text(
                                e.isDir
                                    ? l10n.t('parent_folder')
                                    : formatBytes(e.size),
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          if (showModified)
                            SizedBox(
                              width: 130,
                              child: Text(
                                formatEpoch(e.modified),
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  bool get _touchInput => _controller.prefs.inputMode == 'touch';

  void _tapEntry(FilePaneData pane, FileEntryData entry, Set<String> selected) {
    if (_touchInput && entry.isDir) {
      _openEntry(pane, entry);
      return;
    }
    _select(pane, entry, selected);
  }

  void _select(FilePaneData pane, FileEntryData entry, Set<String> selected) {
    final keyboard = HardwareKeyboard.instance;
    setState(() {
      _activePane = pane.pane;
      if (keyboard.isShiftPressed && _anchor[pane.pane] != null) {
        final names = pane.entries.map((e) => e.name).toList();
        final a = names.indexOf(_anchor[pane.pane]!);
        final b = names.indexOf(entry.name);
        if (a >= 0 && b >= 0) {
          selected
            ..clear()
            ..addAll(names.sublist(a < b ? a : b, (a > b ? a : b) + 1));
          return;
        }
      }
      if (keyboard.isControlPressed || keyboard.isMetaPressed) {
        if (!selected.add(entry.name)) selected.remove(entry.name);
      } else {
        selected
          ..clear()
          ..add(entry.name);
      }
      _anchor[pane.pane] = entry.name;
    });
  }

  void _openEntry(FilePaneData pane, FileEntryData entry) {
    if (entry.isDir) {
      _navigate(pane.pane, _join(pane, entry.name));
    } else {
      _showInfo(pane.pane, entry.name);
    }
  }

  String _join(FilePaneData pane, String name) {
    if (pane.pane == 'remote') {
      return pane.cwd.endsWith('/') ? '${pane.cwd}$name' : '${pane.cwd}/$name';
    }
    return pane.cwd.endsWith('/') ? '${pane.cwd}$name' : '${pane.cwd}/$name';
  }

  Future<void> _applyOptions() async {
    await _controller.bridge.filesSetOptions(
      widget.sessionId,
      _activePane,
      sortKey: _sortKey,
      sortAsc: _sortAsc,
      showHidden: _showHidden,
      filter: _filter.text,
    );
    _poll();
  }

  Future<void> _navigate(String pane, String path) async {
    await _controller.bridge.filesNavigate(widget.sessionId, pane, path);
    _poll();
  }

  Future<void> _navigateUp([String? pane]) async {
    final frame = _frame;
    if (frame == null) return;
    final p =
        pane ??
        _panes(frame)
            .firstWhere(
              (p) => p.pane == _activePane,
              orElse: () => _panes(frame).first,
            )
            .pane;
    final data = _panes(frame).firstWhere((x) => x.pane == p);
    final parent = _parentPath(data);
    if (parent != null) await _navigate(p, parent);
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
    if (idx <= 0) return path == '/' ? null : '/';
    return path.substring(0, idx);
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
    final res = await _controller.bridge.filesPaste(
      widget.sessionId,
      _activePane,
    );
    if (!res.ok) _error(res.message);
    _poll();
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
    if (!res.ok) _error(res.message);
    _selected[pane]?.clear();
    _poll();
  }

  Future<void> _createFolder() async {
    final l10n = _controller.l10n;
    final name = await _textPrompt(
      title: l10n.t('create'),
      label: l10n.t('name'),
    );
    if (name == null || name.trim().isEmpty) return;
    final res = await _controller.bridge.filesCreateDir(
      widget.sessionId,
      _activePane,
      name.trim(),
    );
    if (!res.ok) _error(res.message);
    _poll();
  }

  Future<void> _rename(String pane, String oldName) async {
    final l10n = _controller.l10n;
    final name = await _textPrompt(
      title: l10n.t('rename'),
      label: l10n.t('new_name'),
      initial: oldName,
    );
    if (name == null || name.trim().isEmpty || name == oldName) return;
    final res = await _controller.bridge.filesRename(
      widget.sessionId,
      pane,
      oldName,
      name.trim(),
    );
    if (!res.ok) _error(res.message);
    _poll();
  }

  Future<void> _showInfo(String pane, String name) async {
    final info = await _controller.bridge.filesInfo(
      widget.sessionId,
      pane,
      name,
    );
    if (!mounted || info == null) return;
    final l10n = _controller.l10n;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.t('file_info')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _infoRow(l10n.t('name'), info.name),
            _infoRow(l10n.t('dialog_type'), info.kind),
            _infoRow(l10n.t('fm_col_size'), formatBytes(info.size)),
            _infoRow('Permissions', info.permissions),
            _infoRow(l10n.t('fm_col_modified'), info.modified),
            _infoRow('Path', info.path),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.t('ok')),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String key, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 92,
          child: Text(
            key,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(
          child: SelectableText(value, style: const TextStyle(fontSize: 11.5)),
        ),
      ],
    ),
  );

  Future<void> _contextMenu(FilePaneData pane, FileEntryData entry) async {
    final l10n = _controller.l10n;
    final selected = _selected[pane.pane] ?? <String>{};
    final names = selected.contains(entry.name)
        ? selected.toList()
        : [entry.name];
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(l10n.t('file_info')),
              onTap: () => Navigator.pop(context, 'info'),
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: Text(l10n.t('rename')),
              onTap: () => Navigator.pop(context, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: Text(l10n.t('copy')),
              onTap: () => Navigator.pop(context, 'copy'),
            ),
            ListTile(
              leading: const Icon(Icons.content_cut),
              title: Text(l10n.t('cut')),
              onTap: () => Navigator.pop(context, 'cut'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(l10n.t('delete')),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'info':
        await _showInfo(pane.pane, entry.name);
      case 'rename':
        await _rename(pane.pane, entry.name);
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
    final t = frame.transfer;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.t('fm_transfer_queue'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              if (t.active) ...[
                Text(t.label),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: t.progress.clamp(0, 1)),
                const SizedBox(height: 6),
                Text('${(t.progress * 100).toStringAsFixed(0)}%'),
              ] else
                Text(l10n.t('clipboard_empty')),
              if (t.statusMessage != null) ...[
                const SizedBox(height: 8),
                Text(t.statusMessage!, style: const TextStyle(fontSize: 12)),
              ],
              if (t.queued > 0) ...[
                const SizedBox(height: 8),
                Text('${l10n.t('fm_queued')}: ${t.queued}'),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (t.active)
                    OutlinedButton.icon(
                      onPressed: () async {
                        await _controller.bridge.filesTransferCancel(
                          widget.sessionId,
                        );
                        if (context.mounted) Navigator.pop(context);
                      },
                      icon: const Icon(Icons.stop_circle_outlined, size: 16),
                      label: Text(l10n.t('stop')),
                    ),
                  if (t.failed)
                    FilledButton.icon(
                      onPressed: () async {
                        await _controller.bridge.filesTransferRetry(
                          widget.sessionId,
                        );
                        if (context.mounted) Navigator.pop(context);
                      },
                      icon: const Icon(Icons.replay, size: 16),
                      label: Text(l10n.t('fm_retry')),
                    ),
                  if (t.queued > 0)
                    TextButton.icon(
                      onPressed: () async {
                        await _controller.bridge.filesTransferClear(
                          widget.sessionId,
                        );
                        if (context.mounted) Navigator.pop(context);
                      },
                      icon: const Icon(Icons.clear_all, size: 16),
                      label: Text(l10n.t('fm_clear_queue')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _error(String? message) {
    if (message == null) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _FileToolbarButton extends StatelessWidget {
  const _FileToolbarButton({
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
      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
      style: IconButton.styleFrom(
        minimumSize: const Size(34, 34),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      ),
    );
  }
}

bool _sameFileManagerFrame(FileManagerFrame a, FileManagerFrame b) {
  if (a.sessionId != b.sessionId ||
      a.title != b.title ||
      a.mode != b.mode ||
      a.activePane != b.activePane ||
      a.clipboardCount != b.clipboardCount ||
      a.clipboardCut != b.clipboardCut ||
      a.clipboardFromRemote != b.clipboardFromRemote ||
      a.status != b.status ||
      a.transfer != b.transfer ||
      a.panes.length != b.panes.length) {
    return false;
  }
  for (var i = 0; i < a.panes.length; i++) {
    if (!_sameFilePane(a.panes[i], b.panes[i])) return false;
  }
  return true;
}

bool _sameFilePane(FilePaneData a, FilePaneData b) {
  if (a.pane != b.pane ||
      a.cwd != b.cwd ||
      a.error != b.error ||
      a.loading != b.loading ||
      a.sortKey != b.sortKey ||
      a.sortAsc != b.sortAsc ||
      a.filter != b.filter ||
      a.showHidden != b.showHidden ||
      a.exists != b.exists ||
      a.entries.length != b.entries.length) {
    return false;
  }
  for (var i = 0; i < a.entries.length; i++) {
    if (a.entries[i] != b.entries[i]) return false;
  }
  return true;
}
