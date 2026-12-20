import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/l10n.dart';
import '../../rust/api/types.dart';

Future<void> showTextEditorDialog(
  BuildContext context, {
  required String sessionId,
  required FileOpenData data,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) =>
        TextFileEditorDialog(sessionId: sessionId, data: data),
  );
}

class TextFileEditorDialog extends StatefulWidget {
  const TextFileEditorDialog({
    super.key,
    required this.sessionId,
    required this.data,
  });

  final String sessionId;
  final FileOpenData data;

  @override
  State<TextFileEditorDialog> createState() => _TextFileEditorDialogState();
}

class _TextFileEditorDialogState extends State<TextFileEditorDialog> {
  late final TextEditingController _controller;
  late final TextEditingController _searchController;
  late final FocusNode _editorFocus;
  late final ValueNotifier<bool> _dirtyNotifier;
  late String _syncedPageText;
  late BigInt _size;
  late String _modified;
  int _pageIndex = 0;
  late int _pageCount;
  bool _saving = false;
  bool _loadingPage = false;
  bool _allowPop = false;
  bool _closeDialogOpen = false;
  bool _searching = false;
  bool _searchAll = false;
  bool _searchActive = false;
  bool _searchTruncated = false;
  List<TextSearchMatchData> _matches = const [];
  int _matchIndex = -1;
  int _searchTotal = 0;
  String? _error;

  bool get _dirty => _dirtyNotifier.value;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.data.content);
    _searchController = TextEditingController();
    _editorFocus = FocusNode(debugLabel: 'text-editor');
    _dirtyNotifier = ValueNotifier(false);
    _syncedPageText = widget.data.content;
    _size = widget.data.size;
    _modified = widget.data.modified;
    _pageCount = widget.data.pageCount <= 0 ? 1 : widget.data.pageCount;
    _controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _searchController.dispose();
    _editorFocus.dispose();
    _dirtyNotifier.dispose();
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

  String get _baseName => widget.data.name.split(RegExp(r'[/\\]')).last;

  Future<bool> _flushCurrentPage() async {
    final text = _controller.text;
    if (text == _syncedPageText) return true;
    try {
      final res = await AppScope.of(context).bridge.filesTextUpdatePage(
        widget.sessionId,
        widget.data.editId,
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
          .filesTextPage(widget.sessionId, widget.data.editId, target);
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
        widget.data.editId,
        query: query,
        caseSensitive: false,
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
    final remote = widget.data.remote;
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
          widget.data.editId,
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
            widget.data.editId,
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

  void _releaseSession() {
    try {
      AppScope.of(context).bridge
          .filesTextClose(widget.sessionId, widget.data.editId);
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
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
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

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final screen = MediaQuery.sizeOf(context);
    final width = math.min(960.0, math.max(320.0, screen.width - 40));
    final height = math.min(740.0, math.max(340.0, screen.height - 40));
    final subtitle = widget.data.remote
        ? '${l10n.t('text_editor_remote')} · ${widget.data.name}'
        : widget.data.localPath;
    final matchLabel = _searchLabel(l10n);
    final canPrevMatch = !_loadingPage && _matchIndex > 0;
    final canNextMatch =
        !_loadingPage && _matchIndex >= 0 && _matchIndex + 1 < _matches.length;
    final searchField = TextField(
      controller: _searchController,
      enabled: !_searching && !_loadingPage,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => unawaited(_runSearch()),
      onChanged: (_) {
        if (_matches.isNotEmpty || _searchActive) {
          setState(() {
            _matches = const [];
            _matchIndex = -1;
            _searchTotal = 0;
            _searchActive = false;
            _searchTruncated = false;
          });
        }
      },
      style: const TextStyle(fontSize: 12),
      decoration: InputDecoration(
        isDense: true,
        hintText: l10n.t('text_editor_search_hint'),
        prefixIcon: const Icon(Icons.search, size: 16),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 28,
          minHeight: 28,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        suffixIcon: _searching
            ? const Padding(
                padding: EdgeInsets.all(8),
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
        SegmentedButton<bool>(
          showSelectedIcon: false,
          style: const ButtonStyle(
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 11)),
          ),
          segments: [
            ButtonSegment(
              value: false,
              label: Text(l10n.t('search_this_page')),
            ),
            ButtonSegment(value: true, label: Text(l10n.t('search_all_pages'))),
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
        const SizedBox(width: 2),
        IconButton(
          tooltip: l10n.t('search'),
          onPressed: _searching || _loadingPage
              ? null
              : () => unawaited(_runSearch()),
          icon: const Icon(Icons.search, size: 17),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 28, height: 28),
          style: IconButton.styleFrom(
            minimumSize: const Size(28, 28),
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

    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_requestClose());
      },
      child: Dialog(
        insetPadding: const EdgeInsets.all(20),
        child: SizedBox(
          width: width,
          height: height,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(
                LogicalKeyboardKey.keyS,
                control: true,
              ): () =>
                  unawaited(_save()),
              const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () =>
                  unawaited(_save()),
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  unawaited(_requestClose()),
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.edit_document,
                        size: 18,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _baseName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => unawaited(_requestClose()),
                        icon: const Icon(Icons.close, size: 18),
                        tooltip: l10n.t('close'),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 30,
                          height: 30,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      if (constraints.maxWidth < 620) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            searchField,
                            const SizedBox(height: 4),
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
                          const SizedBox(width: 6),
                          searchControls,
                        ],
                      );
                    },
                  ),
                ),
                if (_loadingPage) const LinearProgressIndicator(minHeight: 2),
                const Divider(height: 1),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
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
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                      decoration: const InputDecoration(
                        contentPadding: EdgeInsets.all(10),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 10, 8),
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
                        padding: const EdgeInsets.symmetric(horizontal: 4),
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
                      const SizedBox(width: 8),
                      Expanded(
                        child: ValueListenableBuilder<bool>(
                          valueListenable: _dirtyNotifier,
                          builder: (context, dirty, _) => Row(
                            children: [
                              if (dirty) ...[
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFD99A2B),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Expanded(
                                child: Text(
                                  _error ??
                                      (dirty
                                          ? l10n.t('text_editor_modified')
                                          : ''),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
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
                        onPressed: () => unawaited(_requestClose()),
                        child: Text(l10n.t('close')),
                      ),
                      const SizedBox(width: 4),
                      FilledButton.icon(
                        onPressed: _saving || _loadingPage
                            ? null
                            : () => unawaited(_save()),
                        icon: _saving
                            ? const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.6,
                                ),
                              )
                            : const Icon(Icons.save_outlined, size: 16),
                        label: Text(l10n.t('save')),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
