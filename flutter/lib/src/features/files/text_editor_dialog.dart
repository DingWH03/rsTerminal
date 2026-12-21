import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/l10n.dart';
import '../../rust/api/types.dart';
import 'editor_state.dart';

class TextEditorDocument extends StatefulWidget {
  const TextEditorDocument({
    super.key,
    required this.sessionId,
    required this.handle,
    required this.onClosed,
  });

  final String sessionId;
  final EditorDocumentHandle handle;
  final VoidCallback onClosed;

  @override
  State<TextEditorDocument> createState() => _TextEditorDocumentState();
}

class _TextEditorDocumentState extends State<TextEditorDocument> {
  late final TextEditingController _controller;
  late final TextEditingController _searchController;
  late final FocusNode _editorFocus;
  late final FocusNode _searchFocus;
  late String _syncedPageText;
  late BigInt _size;
  late String _modified;
  int _pageIndex = 0;
  late int _pageCount;
  bool _saving = false;
  bool _loadingPage = false;
  bool _closeDialogOpen = false;
  bool _searching = false;
  bool _searchAll = false;
  bool _searchWholeWord = false;
  bool _searchCaseSensitive = false;
  bool _searchRegex = false;
  bool _advancedSearchOpen = false;
  bool _searchActive = false;
  bool _searchTruncated = false;
  List<TextSearchMatchData> _matches = const [];
  int _matchIndex = -1;
  int _searchTotal = 0;
  String? _error;

  ValueNotifier<bool> get _dirtyNotifier => widget.handle.dirty;
  FileOpenData get _data => widget.handle.data;
  bool get _dirty => _dirtyNotifier.value;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _data.content);
    _searchController = TextEditingController();
    _editorFocus = FocusNode(debugLabel: 'text-editor');
    _searchFocus = FocusNode(debugLabel: 'text-editor-search');
    _syncedPageText = _data.content;
    _size = _data.size;
    _modified = _data.modified;
    _pageCount = _data.pageCount <= 0 ? 1 : _data.pageCount;
    _controller.addListener(_onTextChanged);
    widget.handle.requestClose = _requestClose;
    widget.handle.reloadFromDisk = _reloadFromDisk;
  }

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _searchController.dispose();
    _editorFocus.dispose();
    _searchFocus.dispose();
    widget.handle.requestClose = null;
    widget.handle.reloadFromDisk = null;
    super.dispose();
  }

  void _onTextChanged() {
    final changed = _controller.text != _syncedPageText;
    if (changed) {
      if (!_dirtyNotifier.value) _dirtyNotifier.value = true;
    } else if (_pageCount == 1 && _dirtyNotifier.value) {
      _dirtyNotifier.value = false;
    }
  }

  String get _baseName => _data.name.split(RegExp(r'[/\\]')).last;

  Future<bool> _flushCurrentPage() async {
    final text = _controller.text;
    if (text == _syncedPageText) return true;
    try {
      final res = await AppScope.of(context).bridge.filesTextUpdatePage(
        widget.sessionId,
        _data.editId,
        _pageIndex,
        text,
      );
      if (!res.ok) {
        if (mounted) setState(() => _error = res.message ?? 'update failed');
        return false;
      }
      _syncedPageText = text;
      return true;
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      return false;
    }
  }

  Future<void> _goToPage(int target) async {
    if (_loadingPage ||
        target < 0 ||
        target >= _pageCount ||
        target == _pageIndex) {
      return;
    }
    setState(() {
      _loadingPage = true;
      _error = null;
    });
    try {
      if (!await _flushCurrentPage()) {
        if (mounted) setState(() => _loadingPage = false);
        return;
      }
      if (!mounted) return;
      final page = await AppScope.of(context).bridge
          .filesTextPage(widget.sessionId, _data.editId, target);
      if (!mounted) return;
      if (page.error != null) {
        setState(() {
          _loadingPage = false;
          _error = page.error;
        });
        return;
      }
      setState(() {
        _pageIndex = target;
        _pageCount = page.pageCount;
        _syncedPageText = page.content;
        _controller.text = page.content;
        _controller.selection = const TextSelection.collapsed(offset: 0);
        _loadingPage = false;
        _error = null;
      });
      _editorFocus.requestFocus();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingPage = false;
          _error = '$e';
        });
      }
    }
  }

  Future<void> _runSearch() async {
    if (_searching || _loadingPage) return;
    final query = _searchController.text;
    if (query.isEmpty) {
      setState(() {
        _matches = const [];
        _searchTotal = 0;
        _matchIndex = -1;
        _searchActive = false;
        _searchTruncated = false;
      });
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
      _searchActive = false;
      _matches = const [];
      _matchIndex = -1;
    });
    try {
      if (!await _flushCurrentPage()) {
        if (mounted) setState(() => _searching = false);
        return;
      }
      if (!mounted) return;
      final result = await AppScope.of(context).bridge.filesTextSearch(
        widget.sessionId,
        _data.editId,
        query: query,
        caseSensitive: _searchCaseSensitive,
        wholeWord: _searchWholeWord,
        useRegex: _advancedSearchOpen && _searchRegex,
        allPages: _searchAll,
        pageIndex: _pageIndex,
      );
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searchActive = true;
        if (result.error != null) {
          _error = result.error;
          _matches = const [];
          _searchTotal = 0;
          _matchIndex = -1;
          _searchTruncated = false;
        } else {
          _matches = result.matches;
          _searchTotal = result.total;
          _searchTruncated = result.truncated;
          _matchIndex = result.matches.isEmpty ? -1 : 0;
        }
      });
      if (_matches.isNotEmpty) await _selectMatch(0);
    } catch (e) {
      if (mounted) {
        setState(() {
          _searching = false;
          _error = '$e';
        });
      }
    }
  }

  Future<void> _selectMatch(int index) async {
    if (index < 0 || index >= _matches.length || _loadingPage) return;
    final match = _matches[index];
    if (match.pageIndex != _pageIndex) {
      await _goToPage(match.pageIndex);
      if (!mounted) return;
    }
    final length = _controller.text.length;
    final start = match.offset.clamp(0, length);
    final end = (match.offset + match.length).clamp(start, length);
    setState(() => _matchIndex = index);
    _controller.selection = TextSelection(baseOffset: start, extentOffset: end);
    _editorFocus.requestFocus();
  }

  Future<bool> _save() async {
    if (_saving) return false;
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final remote = _data.remote;
    if (remote) {
      final write = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.t('save_to_remote_title')),
          content: Text(l10n.t('save_to_remote_message', {'name': _baseName})),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.t('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(l10n.t('write_remote')),
            ),
          ],
        ),
      );
      if (!mounted || write != true) return false;
    } else if (!mounted) {
      return false;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (!await _flushCurrentPage()) {
        if (mounted) setState(() => _saving = false);
        return false;
      }
      FileSaveResultData res;
      try {
        res = await controller.bridge.filesTextSave(
          widget.sessionId,
          _data.editId,
          expectedSize: _size,
          expectedModified: _modified,
        );
      } catch (e) {
        if (mounted) {
          setState(() {
            _saving = false;
            _error = l10n.t('save_failed');
          });
        }
        return false;
      }
      if (!mounted) return false;
      if (res.conflict) {
        final title = remote
            ? l10n.t('remote_conflict_title')
            : l10n.t('save_conflict_title');
        final message = remote
            ? l10n.t('remote_conflict_message')
            : l10n.t('save_conflict_message');
        final overwrite = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: Text(message),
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
        if (!mounted || overwrite != true) {
          setState(() => _saving = false);
          return false;
        }
        try {
          res = await controller.bridge.filesTextSave(
            widget.sessionId,
            _data.editId,
            expectedSize: _size,
            expectedModified: _modified,
            force: true,
          );
        } catch (e) {
          if (mounted) {
            setState(() {
              _saving = false;
              _error = l10n.t('save_failed');
            });
          }
          return false;
        }
        if (!mounted) return false;
      }
      if (!res.ok) {
        setState(() {
          _saving = false;
          _error = res.message ?? l10n.t('save_failed');
        });
        return false;
      }
      setState(() {
        _saving = false;
        _size = res.size;
        _modified = res.modified;
        _error = null;
      });
      _dirtyNotifier.value = _controller.text != _syncedPageText;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.t(remote ? 'saved_to_remote' : 'saved'))),
      );
      return true;
    } finally {
      if (mounted && _saving) {
        setState(() => _saving = false);
      }
    }
  }

  Future<bool> _reloadFromDisk() async {
    if (_saving || _loadingPage || _searching) return false;
    setState(() {
      _loadingPage = true;
      _error = null;
    });
    try {
      final data = await AppScope.of(context).bridge
          .filesTextReload(widget.sessionId, _data.editId);
      if (!mounted) return false;
      if (data.kind != 'text') {
        setState(() {
          _loadingPage = false;
          _error = data.message ?? 'reload failed';
        });
        return false;
      }
      setState(() {
        _pageIndex = 0;
        _pageCount = data.pageCount <= 0 ? 1 : data.pageCount;
        _size = data.size;
        _modified = data.modified;
        _syncedPageText = data.content;
        _controller.text = data.content;
        _controller.selection = const TextSelection.collapsed(offset: 0);
        _dirtyNotifier.value = false;
        _loadingPage = false;
        _matches = const [];
        _matchIndex = -1;
        _searchTotal = 0;
        _searchActive = false;
        _searchTruncated = false;
        _error = null;
      });
      return true;
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingPage = false;
          _error = '$e';
        });
      }
      return false;
    }
  }

  void _releaseSession() {
    try {
      AppScope.of(context).bridge
          .filesTextClose(widget.sessionId, _data.editId);
    } catch (_) {}
  }

  Future<void> _requestClose() async {
    if (_closeDialogOpen) return;
    if (!_dirty) {
      _releaseSession();
      _closeNow();
      return;
    }
    _closeDialogOpen = true;
    final l10n = AppScope.of(context).l10n;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.t('unsaved_changes_title')),
        content: Text(l10n.t('unsaved_changes_message', {'name': _baseName})),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('discard'),
            child: Text(l10n.t('dont_save')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('save'),
            child: Text(l10n.t('save')),
          ),
        ],
      ),
    );
    _closeDialogOpen = false;
    if (!mounted || choice == null) return;
    if (choice == 'discard') {
      _releaseSession();
      _closeNow();
      return;
    }
    if (choice == 'save') {
      final saved = await _save();
      if (saved && mounted) {
        _releaseSession();
        _closeNow();
      }
    }
  }

  void _closeNow() {
    if (!mounted) return;
    widget.onClosed();
  }

  Widget _pageButton(IconData icon, String tooltip, VoidCallback? onPressed) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 26, height: 26),
      style: IconButton.styleFrom(
        minimumSize: const Size(26, 26),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }

  String _searchLabel(L10n l10n) {
    if (_searching) return l10n.t('search_searching');
    if (!_searchActive) return '';
    if (_searchTotal == 0) return l10n.t('fm_search_no_results');
    final suffix = _searchTruncated ? '+' : '';
    return '${_matchIndex + 1}/$_searchTotal$suffix';
  }

  void _clearSearchResults() {
    if (_matches.isEmpty && !_searchActive && !_searching) return;
    setState(() {
      _matches = const [];
      _matchIndex = -1;
      _searchTotal = 0;
      _searchActive = false;
      _searchTruncated = false;
    });
  }

  Widget _searchToggle({
    required IconData icon,
    required String tooltip,
    required bool active,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? scheme.secondaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: active
                ? Border.all(color: scheme.primary.withValues(alpha: .45))
                : null,
          ),
          child: Icon(
            icon,
            size: 15,
            color: active
                ? scheme.onSecondaryContainer
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _buildAdvancedPanel(
    BuildContext context,
    AppController controller,
    L10n l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 34,
            padding: const EdgeInsets.only(left: 10, right: 2),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Row(
              children: [
                Icon(Icons.manage_search, size: 16, color: scheme.primary),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    l10n.t('search_advanced_title'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l10n.t('close'),
                  onPressed: () => setState(() => _advancedSearchOpen = false),
                  icon: const Icon(Icons.close, size: 15),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 26,
                    height: 26,
                  ),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(26, 26),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _advancedCheck(
                  l10n.t('search_whole_word'),
                  _searchWholeWord,
                  (v) => setState(() {
                    _searchWholeWord = v;
                    _matches = const [];
                    _searchActive = false;
                  }),
                  enabled: !_searchRegex,
                ),
                _advancedCheck(
                  l10n.t('search_case_sensitive'),
                  _searchCaseSensitive,
                  (v) => setState(() {
                    _searchCaseSensitive = v;
                    _matches = const [];
                    _searchActive = false;
                  }),
                ),
                _advancedCheck(
                  l10n.t('search_regex'),
                  _searchRegex,
                  (v) => setState(() {
                    _searchRegex = v;
                    _matches = const [];
                    _searchActive = false;
                  }),
                ),
                const SizedBox(height: 4),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: WidgetStatePropertyAll(
                      TextStyle(fontSize: 10.5),
                    ),
                  ),
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(l10n.t('search_this_page')),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text(l10n.t('search_all_pages')),
                    ),
                  ],
                  selected: {_searchAll},
                  onSelectionChanged: _searching || _loadingPage
                      ? null
                      : (selection) {
                          setState(() {
                            _searchAll = selection.first;
                            _matches = const [];
                            _searchActive = false;
                          });
                        },
                ),
                const SizedBox(height: 6),
                FilledButton.icon(
                  onPressed: _searching || _loadingPage
                      ? null
                      : () => unawaited(_runSearch()),
                  icon: _searching
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.5),
                        )
                      : const Icon(Icons.search, size: 15),
                  label: Text(l10n.t('search')),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    textStyle: const TextStyle(fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: scheme.outlineVariant),
          Padding(
            padding: const EdgeInsets.fromLTRB(9, 5, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.t('search_results'),
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (_searchActive)
                  Text(
                    _searchTotal == 0
                        ? l10n.t('fm_search_no_results')
                        : '$_searchTotal${_searchTruncated ? '+' : ''}',
                    style: TextStyle(
                      fontSize: 10,
                      color: scheme.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _matches.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        l10n.t('search_results_empty'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                    itemCount: _matches.length,
                    itemBuilder: (context, index) {
                      final match = _matches[index];
                      final selected = index == _matchIndex;
                      return Material(
                        color: selected
                            ? scheme.secondaryContainer.withValues(alpha: .65)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(5),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(5),
                          onTap: () => unawaited(_selectMatch(index)),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  match.preview.isEmpty ? ' ' : match.preview,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontFamily: 'RsTerminalMono',
                                  ),
                                ),
                                Text(
                                  l10n.t('search_result_page', {
                                    'page': '${match.pageIndex + 1}',
                                  }),
                                  style: TextStyle(
                                    fontSize: 9,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _advancedCheck(
    String label,
    bool value,
    ValueChanged<bool> onChanged, {
    bool enabled = true,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 26,
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: enabled ? () => onChanged(!value) : null,
        child: Row(
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: Checkbox(
                value: value,
                onChanged: enabled ? (v) => onChanged(v ?? false) : null,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  color: enabled ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _focusSearch() {
    _searchFocus.requestFocus();
    final length = _searchController.text.length;
    _searchController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: length,
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final matchLabel = _searchLabel(l10n);
    final canPrevMatch = !_loadingPage && _matchIndex > 0;
    final canNextMatch =
        !_loadingPage && _matchIndex >= 0 && _matchIndex + 1 < _matches.length;
    final searchField = TextField(
      controller: _searchController,
      focusNode: _searchFocus,
      enabled: !_searching && !_loadingPage,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => unawaited(_runSearch()),
      onChanged: (_) => _clearSearchResults(),
      style: const TextStyle(fontSize: 11.5),
      decoration: InputDecoration(
        isDense: true,
        hintText: l10n.t('text_editor_search_hint'),
        hintStyle: const TextStyle(fontSize: 11.5),
        prefixIcon: const Icon(Icons.search, size: 15),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 26,
          minHeight: 26,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        suffixIcon: _searching
            ? const Padding(
                padding: EdgeInsets.all(7),
                child: SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                ),
              )
            : null,
      ),
    );
    final searchControls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!_advancedSearchOpen) ...[
          _searchToggle(
            icon: Icons.text_fields,
            tooltip: l10n.t('search_whole_word'),
            active: _searchWholeWord,
            onTap: () {
              setState(() => _searchWholeWord = !_searchWholeWord);
              _clearSearchResults();
            },
          ),
          _searchToggle(
            icon: Icons.format_size,
            tooltip: l10n.t('search_case_sensitive'),
            active: _searchCaseSensitive,
            onTap: () {
              setState(() => _searchCaseSensitive = !_searchCaseSensitive);
              _clearSearchResults();
            },
          ),
          const SizedBox(width: 2),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 10.5)),
            ),
            segments: [
              ButtonSegment(
                value: false,
                label: Text(l10n.t('search_this_page')),
              ),
              ButtonSegment(
                value: true,
                label: Text(l10n.t('search_all_pages')),
              ),
            ],
            selected: {_searchAll},
            onSelectionChanged: _searching || _loadingPage
                ? null
                : (selection) {
                    setState(() {
                      _searchAll = selection.first;
                      _matches = const [];
                      _matchIndex = -1;
                      _searchTotal = 0;
                      _searchActive = false;
                      _searchTruncated = false;
                    });
                  },
          ),
        ],
        const SizedBox(width: 2),
        IconButton(
          tooltip: l10n.t('search'),
          onPressed: _searching || _loadingPage
              ? null
              : () => unawaited(_runSearch()),
          icon: const Icon(Icons.search, size: 16),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 26, height: 26),
          style: IconButton.styleFrom(
            minimumSize: const Size(26, 26),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        _pageButton(
          Icons.keyboard_arrow_up,
          l10n.t('search_prev'),
          canPrevMatch ? () => unawaited(_selectMatch(_matchIndex - 1)) : null,
        ),
        _pageButton(
          Icons.keyboard_arrow_down,
          l10n.t('search_next'),
          canNextMatch ? () => unawaited(_selectMatch(_matchIndex + 1)) : null,
        ),
        _searchToggle(
          icon: Icons.manage_search,
          tooltip: l10n.t('search_advanced'),
          active: _advancedSearchOpen,
          onTap: () =>
              setState(() => _advancedSearchOpen = !_advancedSearchOpen),
        ),
        if (matchLabel.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 2),
            child: Text(
              matchLabel,
              style: TextStyle(
                fontSize: 10.5,
                color: _searchTotal == 0
                    ? scheme.onSurfaceVariant
                    : scheme.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
            unawaited(_save()),
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () =>
            unawaited(_save()),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _focusSearch,
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
            _focusSearch,
        const SingleActivator(LogicalKeyboardKey.f3): () {
          if (canNextMatch) unawaited(_selectMatch(_matchIndex + 1));
        },
        const SingleActivator(LogicalKeyboardKey.f3, shift: true): () {
          if (canPrevMatch) unawaited(_selectMatch(_matchIndex - 1));
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_advancedSearchOpen) {
            setState(() => _advancedSearchOpen = false);
          } else {
            unawaited(_requestClose());
          }
        },
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 5),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth < 560) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      searchField,
                      const SizedBox(height: 3),
                      Align(
                        alignment: Alignment.centerRight,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: searchControls,
                        ),
                      ),
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: searchField),
                    const SizedBox(width: 4),
                    searchControls,
                  ],
                );
              },
            ),
          ),
          if (_loadingPage) const LinearProgressIndicator(minHeight: 2),
          const Divider(height: 1),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 7, 8, 6),
                    child: TextField(
                      controller: _controller,
                      focusNode: _editorFocus,
                      autofocus: true,
                      expands: true,
                      maxLines: null,
                      minLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      keyboardType: TextInputType.multiline,
                      autocorrect: false,
                      enableSuggestions: false,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      style: const TextStyle(
                        fontFamily: 'RsTerminalMono',
                        fontSize: 12,
                        height: 1.4,
                      ),
                      decoration: const InputDecoration(
                        contentPadding: EdgeInsets.all(8),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ),
                if (_advancedSearchOpen) ...[
                  VerticalDivider(width: 1, color: scheme.outlineVariant),
                  SizedBox(
                    width: 230,
                    child: _buildAdvancedPanel(context, controller, l10n),
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 6, 5),
            child: Row(
              children: [
                _pageButton(
                  Icons.first_page,
                  l10n.t('page_first'),
                  _pageIndex > 0 && !_loadingPage
                      ? () => unawaited(_goToPage(0))
                      : null,
                ),
                _pageButton(
                  Icons.chevron_left,
                  l10n.t('page_prev'),
                  _pageIndex > 0 && !_loadingPage
                      ? () => unawaited(_goToPage(_pageIndex - 1))
                      : null,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Text(
                    l10n.t('text_editor_page_info', {
                      'page': '${_pageIndex + 1}',
                      'pages': '$_pageCount',
                    }),
                    style: TextStyle(
                      fontSize: 10.5,
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                _pageButton(
                  Icons.chevron_right,
                  l10n.t('page_next'),
                  _pageIndex + 1 < _pageCount && !_loadingPage
                      ? () => unawaited(_goToPage(_pageIndex + 1))
                      : null,
                ),
                _pageButton(
                  Icons.last_page,
                  l10n.t('page_last'),
                  _pageIndex + 1 < _pageCount && !_loadingPage
                      ? () => unawaited(_goToPage(_pageCount - 1))
                      : null,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _dirtyNotifier,
                    builder: (context, dirty, _) => Row(
                      children: [
                        if (dirty) ...[
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: Color(0xFFD99A2B),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                        ],
                        Expanded(
                          child: Text(
                            _error ??
                                (dirty ? l10n.t('text_editor_modified') : ''),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: _error != null
                                  ? scheme.error
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                    textStyle: const TextStyle(fontSize: 11.5),
                  ),
                  onPressed: () => unawaited(_requestClose()),
                  child: Text(l10n.t('close')),
                ),
                const SizedBox(width: 2),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 28),
                    textStyle: const TextStyle(fontSize: 11.5),
                  ),
                  onPressed: _saving || _loadingPage
                      ? null
                      : () => unawaited(_save()),
                  icon: _saving
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.6),
                        )
                      : const Icon(Icons.save_outlined, size: 15),
                  label: Text(l10n.t('save')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
