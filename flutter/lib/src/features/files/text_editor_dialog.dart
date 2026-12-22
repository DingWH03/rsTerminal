import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/l10n.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart' show formatBytes;
import 'editor_state.dart';
import 'syntax/highlighting_text_controller.dart';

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
  late final HighlightingTextEditingController _controller;
  late final TextEditingController _searchController;
  late final FocusNode _editorFocus;
  late final FocusNode _searchFocus;
  late final FocusNode _pageFocus;
  late final ScrollController _verticalScroll;
  late final ScrollController _horizontalScroll;
  late final UndoHistoryController _undoHistory;
  late final TextEditingController _pageInputController;
  late final TextEditingController _searchPageController;
  late final FocusNode _searchPageFocus;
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
  static const int _searchPageSize = 100;
  List<TextSearchMatchData> _matches = const [];
  int _matchIndex = -1;
  int _searchTotal = 0;
  int _searchOffset = 0;
  double? _searchSidebarWidth;
  String? _error;
  String _metricsSource = '';
  int _lineCount = 1;
  int _maxLineColumns = 0;
  bool _wrapEnabled = false;
  String? _wrapCacheText;
  double _wrapCacheWidth = 0;
  double _wrapCacheFontSize = 0;
  List<double>? _wrapLineTops;
  int _wrapVisualLines = 1;

  ValueNotifier<bool> get _dirtyNotifier => widget.handle.dirty;
  FileOpenData get _data => widget.handle.data;
  bool get _dirty => _dirtyNotifier.value;

  @override
  void initState() {
    super.initState();
    _controller = HighlightingTextEditingController(
      text: _data.content,
      fileName: _data.name,
    );
    _controller.selection = const TextSelection.collapsed(offset: 0);
    _searchController = TextEditingController();
    _pageInputController = TextEditingController();
    _searchPageController = TextEditingController();
    _searchPageFocus = FocusNode(debugLabel: 'text-editor-search-page');
    _editorFocus = FocusNode(debugLabel: 'text-editor');
    _searchFocus = FocusNode(debugLabel: 'text-editor-search');
    _pageFocus = FocusNode(debugLabel: 'text-editor-page');
    _verticalScroll = ScrollController();
    _horizontalScroll = ScrollController();
    _undoHistory = UndoHistoryController();
    _pageFocus.addListener(_onPageFocusChanged);
    _syncedPageText = _data.content;
    _size = _data.size;
    _modified = _data.modified;
    _pageCount = _data.pageCount <= 0 ? 1 : _data.pageCount;
    _syncPageInput();
    _syncSearchPageInput();
    _controller.addListener(_onTextChanged);
    _measureText(_data.content);
    _updateCursorInfo(_data.content);
    widget.handle.requestClose = _requestClose;
    widget.handle.reloadFromDisk = _reloadFromDisk;
    widget.handle.save = _save;
    widget.handle.undo = _undoHistory.undo;
    widget.handle.redo = _undoHistory.redo;
    widget.handle.cut = _cut;
    widget.handle.copy = _copy;
    widget.handle.paste = _paste;
    widget.handle.selectAll = _selectAll;
    widget.handle.focusSearch = _focusSearch;
    widget.handle.findNext = _findNext;
    widget.handle.findPrev = _findPrev;
  }

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _searchController.dispose();
    _pageInputController.dispose();
    _searchPageController.dispose();
    _editorFocus.dispose();
    _searchFocus.dispose();
    _pageFocus.dispose();
    _searchPageFocus.dispose();
    _verticalScroll.dispose();
    _horizontalScroll.dispose();
    _undoHistory.dispose();
    widget.handle.requestClose = null;
    widget.handle.reloadFromDisk = null;
    widget.handle.save = null;
    widget.handle.undo = null;
    widget.handle.redo = null;
    widget.handle.cut = null;
    widget.handle.copy = null;
    widget.handle.paste = null;
    widget.handle.selectAll = null;
    widget.handle.focusSearch = null;
    widget.handle.findNext = null;
    widget.handle.findPrev = null;
    super.dispose();
  }

  void _onTextChanged() {
    final text = _controller.text;
    final changed = text != _syncedPageText;
    if (changed) {
      if (!_dirtyNotifier.value) _dirtyNotifier.value = true;
    } else if (_pageCount == 1 && _dirtyNotifier.value) {
      _dirtyNotifier.value = false;
    }
    var metricsChanged = false;
    if (!identical(text, _metricsSource)) {
      _metricsSource = text;
      final metrics = _measureMetrics(text);
      if (_lineCount != metrics.lines || _maxLineColumns != metrics.columns) {
        _lineCount = metrics.lines;
        _maxLineColumns = metrics.columns;
        metricsChanged = true;
      }
    }
    _updateCursorInfo(text);
    if (mounted && (metricsChanged || _wrapEnabled)) setState(() {});
  }

  ({int lines, int columns}) _measureMetrics(String text) {
    var lines = 1;
    var lineColumns = 0;
    var maxColumns = 0;
    for (var i = 0; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      if (code == 10) {
        if (lineColumns > maxColumns) maxColumns = lineColumns;
        lines++;
        lineColumns = 0;
      } else if (code == 9) {
        lineColumns += 4 - (lineColumns % 4);
      } else if (code != 13) {
        lineColumns += code > 0x7f ? 2 : 1;
      }
    }
    if (lineColumns > maxColumns) maxColumns = lineColumns;
    return (lines: lines, columns: maxColumns);
  }

  void _measureText(String text) {
    _metricsSource = text;
    final metrics = _measureMetrics(text);
    _lineCount = metrics.lines;
    _maxLineColumns = metrics.columns;
  }

  ({List<double> lineTops, int visualLines}) _computeWrapMetrics(
    String text,
    double maxWidth,
    double fontSize,
    TextStyle style,
    StrutStyle strut,
    double lineHeight,
  ) {
    if (identical(_wrapCacheText, text) &&
        _wrapCacheWidth == maxWidth &&
        _wrapCacheFontSize == fontSize &&
        _wrapLineTops != null) {
      return (lineTops: _wrapLineTops!, visualLines: _wrapVisualLines);
    }
    final lines = text.split('\n');
    final tops = List<double>.filled(lines.length, 0);
    final approxCharWidth = fontSize * 0.605;
    var visualRow = 0;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      tops[i] = visualRow * lineHeight;
      var rows = 1;
      if (line.isNotEmpty) {
        // Fast path: even all wide CJK glyphs fit on one visual row.
        if (line.length * approxCharWidth * 2 > maxWidth) {
          final painter = TextPainter(
            text: TextSpan(text: line, style: style),
            strutStyle: strut,
            textDirection: TextDirection.ltr,
            maxLines: null,
          )..layout(maxWidth: maxWidth);
          rows = painter.computeLineMetrics().length;
          painter.dispose();
          if (rows < 1) rows = 1;
        }
      }
      visualRow += rows;
    }
    _wrapCacheText = text;
    _wrapCacheWidth = maxWidth;
    _wrapCacheFontSize = fontSize;
    _wrapLineTops = tops;
    _wrapVisualLines = visualRow;
    return (lineTops: tops, visualLines: visualRow);
  }

  void _updateCursorInfo(String text) {
    final selection = _controller.selection;
    final offset = selection.isValid
        ? selection.extentOffset.clamp(0, text.length)
        : 0;
    var line = 1;
    var column = 1;
    for (var i = 0; i < offset; i++) {
      final code = text.codeUnitAt(i);
      if (code == 10) {
        line++;
        column = 1;
      } else if (code == 9) {
        column += 4 - ((column - 1) % 4);
      } else if (code != 13) {
        column++;
      }
    }
    final current = widget.handle.cursor.value;
    if (current.line != line ||
        current.column != column ||
        current.lineCount != _lineCount) {
      widget.handle.cursor.value = EditorCursorInfo(
        line: line,
        column: column,
        lineCount: _lineCount,
      );
    }
  }

  void _syncPageInput() {
    final text = '${_pageIndex + 1}';
    _pageInputController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  int get _searchPageCount =>
      math.max(1, (_searchTotal + _searchPageSize - 1) ~/ _searchPageSize);

  int get _searchCurrentPage => (_searchOffset ~/ _searchPageSize) + 1;

  void _syncSearchPageInput() {
    final text = '$_searchCurrentPage';
    _searchPageController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _submitSearchPageInput() {
    final raw = _searchPageController.text.trim();
    final desired = int.tryParse(raw);
    if (desired == null || desired < 1 || desired > _searchPageCount) {
      _syncSearchPageInput();
      return;
    }
    final offset = (desired - 1) * _searchPageSize;
    if (offset == _searchOffset) {
      _syncSearchPageInput();
      return;
    }
    unawaited(_loadSearchPage(offset));
  }

  void _onPageFocusChanged() {
    if (!_pageFocus.hasFocus && mounted) _syncPageInput();
  }

  void _resetScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_verticalScroll.hasClients) _verticalScroll.jumpTo(0);
      if (_horizontalScroll.hasClients) _horizontalScroll.jumpTo(0);
    });
  }

  void _submitPageInput() {
    final raw = _pageInputController.text.trim();
    final desired = int.tryParse(raw);
    if (desired == null || desired < 1 || desired > _pageCount) {
      _syncPageInput();
      if (mounted) {
        setState(
          () =>
              _error = AppScope.of(context).l10n.t('text_editor_page_invalid'),
        );
      }
      _editorFocus.requestFocus();
      return;
    }
    final target = desired - 1;
    if (target == _pageIndex) {
      _syncPageInput();
      _editorFocus.requestFocus();
      return;
    }
    unawaited(_goToPage(target));
  }

  void _cut() {
    _copy();
    _replaceSelection('');
  }

  void _copy() {
    final selection = _controller.selection;
    if (!selection.isValid || selection.isCollapsed) return;
    unawaited(
      Clipboard.setData(
        ClipboardData(text: selection.textInside(_controller.text)),
      ),
    );
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || !mounted) return;
    _replaceSelection(text);
  }

  void _replaceSelection(String replacement) {
    final value = _controller.value;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    final start = selection.start.clamp(0, value.text.length);
    final end = selection.end.clamp(start, value.text.length);
    final nextText = value.text.replaceRange(start, end, replacement);
    final cursor = start + replacement.length;
    _controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: cursor),
    );
    _editorFocus.requestFocus();
  }

  void _selectAll() {
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
    _editorFocus.requestFocus();
  }

  bool get _hasNextSearchPage => _searchOffset + _matches.length < _searchTotal;

  Future<void> _findNext() async {
    if (_loadingPage || _searching) return;
    if (_matches.isEmpty) {
      if (_searchController.text.isNotEmpty) await _runSearch();
      return;
    }
    if (_matchIndex + 1 < _matches.length) {
      await _selectMatch(_matchIndex + 1);
      return;
    }
    if (_hasNextSearchPage) {
      await _loadSearchPage(_searchOffset + _searchPageSize);
    }
  }

  Future<void> _findPrev() async {
    if (_loadingPage || _searching || _matches.isEmpty) return;
    if (_matchIndex > 0) {
      await _selectMatch(_matchIndex - 1);
      return;
    }
    if (_searchOffset > 0) {
      await _loadSearchPage(
        math.max(0, _searchOffset - _searchPageSize),
        selectLast: true,
      );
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
      _undoHistory.value = UndoHistoryValue.empty;
      _syncPageInput();
      _resetScroll();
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
    await _executeSearch(0, resetResults: true);
  }

  Future<void> _loadSearchPage(int offset, {bool selectLast = false}) async {
    await _executeSearch(offset, resetResults: false, selectLast: selectLast);
  }

  Future<void> _executeSearch(
    int offset, {
    required bool resetResults,
    bool selectLast = false,
  }) async {
    if (_searching || _loadingPage) return;
    final query = _searchController.text;
    if (query.isEmpty) {
      setState(() {
        _matches = const [];
        _searchTotal = 0;
        _searchOffset = 0;
        _matchIndex = -1;
        _searchActive = false;
      });
      _syncSearchPageInput();
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
      if (resetResults) {
        _searchActive = false;
        _matches = const [];
        _matchIndex = -1;
      }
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
        offset: offset,
        limit: _searchPageSize,
      );
      if (!mounted) return;
      var selectedIndex = -1;
      setState(() {
        _searching = false;
        _searchActive = true;
        if (result.error != null) {
          _error = result.error;
          _matches = const [];
          _searchTotal = 0;
          _searchOffset = 0;
          _matchIndex = -1;
        } else {
          _matches = result.matches;
          _searchTotal = result.total;
          _searchOffset = result.offset;
          selectedIndex = result.matches.isEmpty
              ? -1
              : selectLast
              ? result.matches.length - 1
              : 0;
          _matchIndex = selectedIndex;
        }
      });
      _syncSearchPageInput();
      if (selectedIndex >= 0) await _selectMatch(selectedIndex);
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
        _searchOffset = 0;
        _searchActive = false;
        _error = null;
      });
      _undoHistory.value = UndoHistoryValue.empty;
      _syncPageInput();
      _resetScroll();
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

  Future<void> _releaseSession() async {
    try {
      await AppScope.of(context).bridge
          .filesTextClose(widget.sessionId, _data.editId);
    } catch (_) {}
  }

  Future<void> _closeAfterRelease() async {
    await _releaseSession();
    _closeNow();
  }

  Future<void> _requestClose() async {
    if (_closeDialogOpen) return;
    if (!_dirty) {
      await _closeAfterRelease();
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
      await _closeAfterRelease();
      return;
    }
    if (choice == 'save') {
      final saved = await _save();
      if (saved && mounted) {
        await _closeAfterRelease();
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
    final current = _searchOffset + math.max(0, _matchIndex) + 1;
    return '$current/$_searchTotal';
  }

  void _clearSearchResults() {
    if (_matches.isEmpty &&
        !_searchActive &&
        !_searching &&
        _searchOffset == 0) {
      return;
    }
    setState(() {
      _matches = const [];
      _matchIndex = -1;
      _searchTotal = 0;
      _searchOffset = 0;
      _searchActive = false;
    });
    _syncSearchPageInput();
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

  Widget _buildSearchSidebar(
    BuildContext context,
    AppController controller,
    L10n l10n,
  ) {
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
                Icon(Icons.search, size: 15, color: scheme.primary),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    l10n.t('text_editor_search_sidebar'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l10n.t('close'),
                  onPressed: () =>
                      unawaited(controller.setEditorShowSearch(false)),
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
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                searchField,
                const SizedBox(height: 6),
                Row(
                  children: [
                    _searchToggle(
                      icon: Icons.text_fields,
                      tooltip: l10n.t('search_whole_word'),
                      active: _searchWholeWord,
                      onTap: () {
                        setState(() => _searchWholeWord = !_searchWholeWord);
                        _clearSearchResults();
                      },
                    ),
                    const SizedBox(width: 2),
                    _searchToggle(
                      icon: Icons.format_size,
                      tooltip: l10n.t('search_case_sensitive'),
                      active: _searchCaseSensitive,
                      onTap: () {
                        setState(
                          () => _searchCaseSensitive = !_searchCaseSensitive,
                        );
                        _clearSearchResults();
                      },
                    ),
                    const SizedBox(width: 2),
                    _searchToggle(
                      icon: Icons.manage_search,
                      tooltip: l10n.t('search_advanced'),
                      active: _advancedSearchOpen,
                      onTap: () => setState(
                        () => _advancedSearchOpen = !_advancedSearchOpen,
                      ),
                    ),
                    const Spacer(),
                    _pageButton(
                      Icons.keyboard_arrow_up,
                      l10n.t('search_prev'),
                      canPrevMatch
                          ? () => unawaited(_selectMatch(_matchIndex - 1))
                          : null,
                    ),
                    _pageButton(
                      Icons.keyboard_arrow_down,
                      l10n.t('search_next'),
                      canNextMatch
                          ? () => unawaited(_selectMatch(_matchIndex + 1))
                          : null,
                    ),
                    const SizedBox(width: 2),
                    IconButton(
                      tooltip: l10n.t('search'),
                      onPressed: _searching || _loadingPage
                          ? null
                          : () => unawaited(_runSearch()),
                      icon: const Icon(Icons.search, size: 15),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 28,
                        height: 26,
                      ),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(28, 26),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor: scheme.primary,
                        foregroundColor: scheme.onPrimary,
                        disabledBackgroundColor: scheme.onSurface.withValues(
                          alpha: .12,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_advancedSearchOpen) ...[
                  const SizedBox(height: 4),
                  _advancedCheck(
                    l10n.t('search_regex'),
                    _searchRegex,
                    (v) => setState(() {
                      _searchRegex = v;
                      _matches = const [];
                      _searchActive = false;
                    }),
                  ),
                  const SizedBox(height: 2),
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
                ],
                if (matchLabel.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerRight,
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
                        : '$_searchTotal',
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
            child: Column(
              children: [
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
                          itemExtent: 40,
                          padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                          itemCount: _matches.length,
                          itemBuilder: (context, index) {
                            final match = _matches[index];
                            final selected = index == _matchIndex;
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 1),
                              child: Material(
                                color: selected
                                    ? scheme.secondaryContainer.withValues(
                                        alpha: .65,
                                      )
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(5),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(5),
                                  onTap: () => unawaited(_selectMatch(index)),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 3,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          match.preview.isEmpty
                                              ? ' '
                                              : match.preview,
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
                              ),
                            );
                          },
                        ),
                ),
                if (_searchActive && _searchTotal > _searchPageSize) ...[
                  Divider(height: 1, color: scheme.outlineVariant),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _pageButton(
                          Icons.first_page,
                          l10n.t('page_first'),
                          _searchOffset > 0 && !_searching
                              ? () => unawaited(_loadSearchPage(0))
                              : null,
                        ),
                        _pageButton(
                          Icons.chevron_left,
                          l10n.t('page_prev'),
                          _searchOffset > 0 && !_searching
                              ? () => unawaited(
                                  _loadSearchPage(
                                    math.max(
                                      0,
                                      _searchOffset - _searchPageSize,
                                    ),
                                  ),
                                )
                              : null,
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Tooltip(
                            message: l10n.t('text_editor_page_jump'),
                            child: SizedBox(
                              width: 32,
                              height: 22,
                              child: TextField(
                                controller: _searchPageController,
                                focusNode: _searchPageFocus,
                                enabled: !_searching,
                                textAlign: TextAlign.center,
                                keyboardType: TextInputType.number,
                                textInputAction: TextInputAction.go,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly,
                                ],
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontFamily: 'RsTerminalMono',
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                                decoration: InputDecoration(
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 2,
                                    vertical: 4,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(5),
                                    borderSide: BorderSide(
                                      color: scheme.outlineVariant,
                                    ),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(5),
                                    borderSide: BorderSide(
                                      color: scheme.outlineVariant,
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(5),
                                    borderSide: BorderSide(
                                      color: scheme.primary,
                                      width: 1.2,
                                    ),
                                  ),
                                ),
                                onSubmitted: (_) => _submitSearchPageInput(),
                                onTapOutside: (_) {
                                  _searchPageFocus.unfocus();
                                  _syncSearchPageInput();
                                },
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            l10n.t('text_editor_page_of', {
                              'pages': '$_searchPageCount',
                            }),
                            style: TextStyle(
                              fontSize: 10,
                              color: scheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        _pageButton(
                          Icons.chevron_right,
                          l10n.t('page_next'),
                          _hasNextSearchPage && !_searching
                              ? () => unawaited(
                                  _loadSearchPage(
                                    _searchOffset + _searchPageSize,
                                  ),
                                )
                              : null,
                        ),
                        _pageButton(
                          Icons.last_page,
                          l10n.t('page_last'),
                          _hasNextSearchPage && !_searching
                              ? () => unawaited(
                                  _loadSearchPage(
                                    ((_searchTotal - 1) ~/ _searchPageSize) *
                                        _searchPageSize,
                                  ),
                                )
                              : null,
                        ),
                      ],
                    ),
                  ),
                ],
              ],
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _searchFocus.requestFocus();
      final length = _searchController.text.length;
      _searchController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: length,
      );
    });
  }

  Widget _buildEditorArea(
    BuildContext context,
    AppController controller,
    ColorScheme scheme,
  ) {
    final fontSize = controller.prefs.editorFontSize.clamp(8.0, 32.0);
    final lineHeight = fontSize * 1.4;
    final wrap = controller.prefs.editorWordWrap;
    _wrapEnabled = wrap;
    final textStyle = TextStyle(
      fontFamily: 'RsTerminalMono',
      fontSize: fontSize,
      height: 1.4,
      color: scheme.onSurface,
    );
    final strutStyle = StrutStyle(
      fontFamily: 'RsTerminalMono',
      fontSize: fontSize,
      height: 1.4,
      forceStrutHeight: true,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 600.0;
        final lineCount = math.max(1, _lineCount);
        final gutterWidth =
            ((lineCount.toString().length * fontSize * 0.62) + 18).clamp(
              38.0,
              78.0,
            );
        const verticalPadding = 8.0;
        const horizontalPadding = 10.0 + 16.0;
        final charWidth = fontSize * 0.605;
        final desiredWidth = _maxLineColumns * charWidth + 56;
        final availableWidth = math.max(
          0.0,
          constraints.maxWidth - gutterWidth,
        );
        late final double editorWidth;
        List<double>? lineTops;
        if (wrap) {
          editorWidth = math.max(1.0, availableWidth);
          final textWidth = math.max(1.0, editorWidth - horizontalPadding);
          final metrics = _computeWrapMetrics(
            _controller.text,
            textWidth,
            fontSize,
            textStyle,
            strutStyle,
            lineHeight,
          );
          lineTops = metrics.lineTops;
        } else {
          editorWidth = math.max(availableWidth, desiredWidth);
        }
        final hasHorizontalOverflow =
            !wrap && desiredWidth > availableWidth + 0.5;
        final editor = SizedBox(
          width: editorWidth,
          height: viewportHeight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              10,
              verticalPadding,
              16,
              verticalPadding,
            ),
            child: TextField(
              controller: _controller,
              undoController: _undoHistory,
              focusNode: _editorFocus,
              scrollController: _verticalScroll,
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
              cursorColor: scheme.primary,
              cursorWidth: 1.5,
              style: textStyle,
              strutStyle: strutStyle,
              decoration: const InputDecoration(
                isDense: true,
                filled: false,
                fillColor: Colors.transparent,
                hoverColor: Colors.transparent,
                contentPadding: EdgeInsets.zero,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                counterText: '',
              ),
            ),
          ),
        );
        Widget scrolledEditor = wrap
            ? editor
            : Scrollbar(
                controller: _horizontalScroll,
                thumbVisibility: hasHorizontalOverflow,
                child: SingleChildScrollView(
                  controller: _horizontalScroll,
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.zero,
                  child: editor,
                ),
              );
        return ClipRect(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _LineNumberGutter(
                lineCount: lineCount,
                lineHeight: lineHeight,
                topPadding: verticalPadding,
                viewportHeight: viewportHeight,
                width: gutterWidth,
                height: viewportHeight,
                scrollController: _verticalScroll,
                scheme: scheme,
                lineTops: lineTops,
              ),
              Expanded(child: scrolledEditor),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStatusBar(
    BuildContext context,
    AppController controller,
    L10n l10n,
    ColorScheme scheme,
  ) {
    final pageBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(5),
      borderSide: BorderSide(color: scheme.outlineVariant),
    );
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          ValueListenableBuilder<EditorCursorInfo>(
            valueListenable: widget.handle.cursor,
            builder: (context, cursor, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.t('text_editor_cursor', {
                    'line': '${cursor.line}',
                    'column': '${cursor.column}',
                  }),
                  style: TextStyle(
                    fontSize: 10.5,
                    fontFamily: 'RsTerminalMono',
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  l10n.t('text_editor_line_count', {
                    'count': '${cursor.lineCount}',
                  }),
                  style: TextStyle(
                    fontSize: 10.5,
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          if (_data.remote) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                l10n.t('text_editor_remote'),
                style: TextStyle(
                  fontSize: 9.5,
                  color: scheme.onSecondaryContainer,
                ),
              ),
            ),
          ],
          const SizedBox(width: 8),
          Container(width: 1, height: 14, color: scheme.outlineVariant),
          const SizedBox(width: 4),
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
          Tooltip(
            message: l10n.t('text_editor_page_jump'),
            child: SizedBox(
              width: 32,
              height: 22,
              child: TextField(
                controller: _pageInputController,
                focusNode: _pageFocus,
                enabled: !_loadingPage,
                textAlign: TextAlign.center,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.go,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: const TextStyle(
                  fontSize: 10.5,
                  fontFamily: 'RsTerminalMono',
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
                decoration: InputDecoration(
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 4,
                  ),
                  border: pageBorder,
                  enabledBorder: pageBorder,
                  disabledBorder: pageBorder,
                  focusedBorder: pageBorder.copyWith(
                    borderSide: BorderSide(color: scheme.primary, width: 1.2),
                  ),
                ),
                onSubmitted: (_) => _submitPageInput(),
                onTapOutside: (_) {
                  _pageFocus.unfocus();
                  _syncPageInput();
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              l10n.t('text_editor_page_of', {'pages': '$_pageCount'}),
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
                mainAxisAlignment: MainAxisAlignment.end,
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
                  Flexible(
                    child: Text(
                      _error ??
                          (dirty
                              ? l10n.t('text_editor_modified')
                              : formatBytes(_size)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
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
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final showSearch = controller.prefs.editorShowSearch;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_loadingPage) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final maxWidth = math.max(
                180.0,
                math.min(600.0, constraints.maxWidth * 0.62),
              );
              final width =
                  (_searchSidebarWidth ?? controller.prefs.editorSearchWidth)
                      .clamp(180.0, maxWidth);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _buildEditorArea(context, controller, scheme),
                  ),
                  if (showSearch) ...[
                    MouseRegion(
                      cursor: SystemMouseCursors.resizeColumn,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragStart: (_) {
                          _searchSidebarWidth = width;
                        },
                        onHorizontalDragUpdate: (details) {
                          final delta = details.primaryDelta ?? 0;
                          final next = ((_searchSidebarWidth ?? width) - delta)
                              .clamp(180.0, maxWidth);
                          setState(() => _searchSidebarWidth = next);
                        },
                        onHorizontalDragEnd: (_) {
                          final next = _searchSidebarWidth ?? width;
                          unawaited(controller.setEditorSearchWidth(next));
                        },
                        child: SizedBox(
                          width: 5,
                          child: Center(
                            child: Container(
                              width: 1,
                              color: scheme.outlineVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _buildSearchSidebar(context, controller, l10n),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
        _buildStatusBar(context, controller, l10n, scheme),
      ],
    );
  }
}

class _LineNumberGutter extends StatelessWidget {
  const _LineNumberGutter({
    required this.lineCount,
    required this.lineHeight,
    required this.topPadding,
    required this.viewportHeight,
    required this.width,
    required this.height,
    required this.scrollController,
    required this.scheme,
    this.lineTops,
  });

  final int lineCount;
  final double lineHeight;
  final double topPadding;
  final double viewportHeight;
  final double width;
  final double height;
  final ScrollController scrollController;
  final ColorScheme scheme;
  final List<double>? lineTops;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(right: BorderSide(color: scheme.outlineVariant)),
      ),
      child: CustomPaint(
        painter: _LineNumberPainter(
          lineCount: lineCount,
          lineHeight: lineHeight,
          topPadding: topPadding,
          viewportHeight: viewportHeight,
          scrollController: scrollController,
          color: scheme.onSurfaceVariant.withValues(alpha: .72),
          lineTops: lineTops,
        ),
      ),
    );
  }
}

class _LineNumberPainter extends CustomPainter {
  _LineNumberPainter({
    required this.lineCount,
    required this.lineHeight,
    required this.topPadding,
    required this.viewportHeight,
    required this.scrollController,
    required this.color,
    this.lineTops,
  }) : super(repaint: scrollController);

  final int lineCount;
  final double lineHeight;
  final double topPadding;
  final double viewportHeight;
  final ScrollController scrollController;
  final Color color;
  final List<double>? lineTops;

  @override
  void paint(Canvas canvas, Size size) {
    final scrollOffset = scrollController.hasClients
        ? scrollController.offset
        : 0.0;
    final tops = lineTops;
    var firstLine = 0;
    var lastLine = lineCount - 1;
    if (tops == null) {
      firstLine = ((scrollOffset - topPadding) / lineHeight).floor().clamp(
        0,
        lineCount - 1,
      );
      lastLine = ((scrollOffset + viewportHeight - topPadding) / lineHeight)
          .ceil()
          .clamp(firstLine, lineCount - 1);
    } else if (tops.isNotEmpty) {
      final viewTop = scrollOffset - topPadding - lineHeight;
      final viewBottom =
          scrollOffset + viewportHeight - topPadding + lineHeight;
      var lo = 0;
      var hi = tops.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (tops[mid] + lineHeight < viewTop) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      firstLine = lo.clamp(0, tops.length - 1);
      lo = firstLine;
      hi = tops.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (tops[mid] <= viewBottom) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      lastLine = (lo - 1).clamp(firstLine, tops.length - 1);
    }
    final style = TextStyle(
      fontFamily: 'RsTerminalMono',
      fontSize: (lineHeight / 1.4).clamp(9.0, 11.0),
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    for (var i = firstLine; i <= lastLine; i++) {
      final painter = TextPainter(
        text: TextSpan(text: '${i + 1}', style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      final lineTop = tops == null ? i * lineHeight : tops[i];
      final y =
          topPadding +
          lineTop -
          scrollOffset +
          (lineHeight - painter.height) / 2;
      painter.paint(canvas, Offset(size.width - 8 - painter.width, y));
    }
  }

  @override
  bool shouldRepaint(covariant _LineNumberPainter oldDelegate) =>
      oldDelegate.lineCount != lineCount ||
      oldDelegate.lineHeight != lineHeight ||
      oldDelegate.topPadding != topPadding ||
      oldDelegate.viewportHeight != viewportHeight ||
      oldDelegate.color != color ||
      oldDelegate.scrollController != scrollController ||
      oldDelegate.lineTops != lineTops;
}
