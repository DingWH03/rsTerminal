part of 'text_editor_dialog.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Editing, paging, saving, reloading and close lifecycle actions.
extension _TextEditorActions on _TextEditorDocumentState {
  void _recalculatePageLineOffsets() {
    if (_pageNewlines.isEmpty || _pageNewlines.length != _pageCount) {
      _pageStartLine = 0;
      _totalLines = math.max(1, _lineCount);
      return;
    }
    var start = 0;
    for (var i = 0; i < _pageIndex && i < _pageNewlines.length; i++) {
      start += _pageNewlines[i];
    }
    _pageStartLine = start;
    var totalNewlines = 0;
    for (final n in _pageNewlines) {
      totalNewlines += n;
    }
    _totalLines = math.max(1, totalNewlines + 1);
  }

  Future<void> _refreshPageLayout() async {
    if (!mounted) return;
    try {
      final newlines = await AppScope.of(context).bridge
          .filesTextLayout(widget.sessionId, _data.editId);
      if (!mounted || newlines.length != _pageCount) return;
      final next = List<int>.of(newlines);
      if (_pageIndex >= 0 && _pageIndex < next.length) {
        next[_pageIndex] = math.max(0, _lineCount - 1);
      }
      _pageLayoutLoaded = true;
      _pageNewlines = next;
      _recalculatePageLineOffsets();
      _updateCursorInfo(_virtualMode ? '' : _fullText);
      if (mounted) setState(() {});
    } catch (_) {
      // Fallback: keep page-local line metadata when layout is unavailable.
    }
  }

  void _syncCurrentPageNewlines() {
    if (_pageIndex < 0 || _pageNewlines.isEmpty) return;
    final newlines = math.max(0, _lineCount - 1);
    if (_pageIndex < _pageNewlines.length &&
        _pageNewlines[_pageIndex] != newlines) {
      final next = List<int>.of(_pageNewlines);
      next[_pageIndex] = newlines;
      _pageNewlines = next;
      _recalculatePageLineOffsets();
    }
  }

  void _onTextChanged() {
    final value = _controller.value;
    if (_suppressTextSync) {
      _lastObservedValue = value;
      return;
    }
    // Syntax/search highlight updates notify the controller without changing
    // the editing value. Do not treat them as selection or text edits: doing
    // so re-centered virtual windows during scrollbar drags whenever search
    // highlights refreshed for a new window.
    final previous = _lastObservedValue;
    if (previous != null &&
        previous.text == value.text &&
        previous.selection == value.selection &&
        previous.composing == value.composing) {
      return;
    }
    _lastObservedValue = value;
    if (_virtualMode) {
      _onVirtualTextChanged();
      return;
    }
    final text = _controller.text;
    final textChanged = !identical(text, _metricsSource);
    var metricsChanged = false;
    if (textChanged) {
      final oldText = _metricsSource;
      var prefix = 0;
      while (prefix < oldText.length &&
          prefix < text.length &&
          oldText.codeUnitAt(prefix) == text.codeUnitAt(prefix)) {
        prefix++;
      }
      var suffix = 0;
      while (suffix < oldText.length - prefix &&
          suffix < text.length - prefix &&
          oldText.codeUnitAt(oldText.length - 1 - suffix) ==
              text.codeUnitAt(text.length - 1 - suffix)) {
        suffix++;
      }
      final oldEnd = oldText.length - suffix;
      final replacement = text.substring(prefix, text.length - suffix);
      _applyLocalEditToHighlightSpans(prefix, oldEnd, replacement.length);
      final oldLines = _lineCount;
      final oldMax = _maxLineColumns;
      _updatePageMetricsForEdit(oldText, text, prefix, oldEnd, replacement);
      _metricsSource = text;
      metricsChanged = oldLines != _lineCount || oldMax != _maxLineColumns;
    }
    // Re-evaluate line/column only when text or selection actually changed;
    // syntax-window notifications reuse the same text and selection.
    _updateCursorInfo(text);
    if (mounted && _searchActive && textChanged) {
      _scheduleSearchHighlightSync();
    }
    if (mounted && (metricsChanged || (textChanged && _wrapEnabled))) {
      setState(() {});
    }
    if (textChanged) _scheduleSyntaxWindowUpdate();
  }

  void _updatePageMetricsForEdit(
    String oldText,
    String newText,
    int start,
    int end,
    String replacement,
  ) {
    final oldStartLine = _pageMetrics.lineIndexForOffset(start);
    final oldEndLine = _pageMetrics.lineIndexForOffset(end);
    final oldAffected = oldEndLine - oldStartLine + 1;
    final newAffected = _pageMetrics.applyEdit(
      oldText,
      start,
      end,
      replacement,
    );
    if (_wrapEnabled &&
        _wrapMetrics.isConfigured &&
        _wrapTextStyle != null &&
        _wrapStrutStyle != null) {
      final rows = <int>[];
      for (var i = 0; i < newAffected; i++) {
        final lineText = _lineTextAt(newText, oldStartLine + i);
        rows.add(
          _wrapRowsForLine(
            lineText,
            _wrapMetrics.width,
            _wrapMetrics.fontSize,
            _wrapMetrics.lineHeight,
            _wrapTextStyle!,
            _wrapStrutStyle!,
          ),
        );
      }
      _wrapMetrics.updateLines(oldStartLine, oldAffected, rows);
    } else {
      _wrapMetrics.invalidate();
    }
    _pendingPageEdits.add((start: start, end: end, replacement: replacement));
    _pageHasUnsyncedEdits = true;
    _scheduleHighlightPageSync();
    _updateDirty();
  }

  String _lineTextAt(String text, int line) {
    final clampedLine = line.clamp(0, _lineCount - 1);
    final start = _pageMetrics.lineStart(clampedLine);
    final end = _pageMetrics.lineEnd(clampedLine, text.length);
    if (end <= start) return '';
    return text.substring(start, end);
  }

  void _resetPageMetrics(String text) {
    _pageMetrics.reset(text);
    _wrapMetrics.invalidate();
    _metricsSource = text;
  }

  int _wrapRowsForLine(
    String line,
    double maxWidth,
    double fontSize,
    double lineHeight,
    TextStyle style,
    StrutStyle strut,
  ) {
    var rows = 1;
    if (line.isEmpty) return rows;
    // Cheap conservative estimate first: only long or wide-glyph lines need a
    // real TextPainter pass. Counting tabs/wide glyphs keeps the estimate on
    // the safe side of actual paragraph width.
    var columns = 0;
    var wide = false;
    for (final unit in line.codeUnits) {
      if (unit == 9) {
        columns += 8 - (columns % 8);
      } else if (unit > 0x7f) {
        columns += 2;
        wide = true;
      } else {
        columns++;
      }
    }
    final approxCharWidth = fontSize * 0.605;
    final estimated = columns * approxCharWidth;
    if (estimated > maxWidth || (wide && estimated > maxWidth * 0.85)) {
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
    return rows;
  }

  void _onEditorScroll() {
    if (_virtualMode) {
      _syncVirtualWindowForScroll();
      return;
    }
    _scheduleSyntaxWindowUpdate();
  }

  void _scheduleSyntaxWindowUpdate() {
    if (_syntaxSyncScheduled) return;
    _syntaxSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syntaxSyncScheduled = false;
      if (mounted) _updateSyntaxWindow();
    });
  }

  void _updateSyntaxWindow({double? scrollOffset}) {
    if (_virtualMode) return;
    final text = _controller.text;
    if (text.isEmpty) return;
    final starts = _lineStarts;
    if (starts.isEmpty) return;
    final lineHeight = _layoutLineHeight > 0 ? _layoutLineHeight : 14.0;
    final offset =
        scrollOffset ??
        (_verticalScroll.hasClients ? _verticalScroll.offset : 0.0);
    final viewport = _layoutViewportHeight > 0 ? _layoutViewportHeight : 600.0;
    final overscan = lineHeight * 40;
    final tops = _layoutWrapEnabled ? _layoutWrapTops : null;
    var first = 0;
    var last = starts.length - 1;
    if (tops != null && tops.length == starts.length && tops.isNotEmpty) {
      final viewTop = offset - overscan;
      final viewBottom = offset + viewport + overscan;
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
      first = lo.clamp(0, tops.length - 1);
      lo = first;
      hi = tops.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (tops[mid] <= viewBottom) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      last = (lo - 1).clamp(first, tops.length - 1);
    } else {
      first = ((offset - overscan) / lineHeight).floor().clamp(
        0,
        starts.length - 1,
      );
      last = ((offset + viewport + overscan) / lineHeight).ceil().clamp(
        first,
        starts.length - 1,
      );
    }
    final start = starts[first].clamp(0, text.length);
    final endLine = last + 1;
    final end = (endLine < starts.length ? starts[endLine] : text.length).clamp(
      start,
      text.length,
    );
    _controller.setSyntaxWindow(start, end);
  }

  ({List<double> lineTops, int visualLines}) _computeWrapMetrics(
    String text,
    double maxWidth,
    double fontSize,
    TextStyle style,
    StrutStyle strut,
    double lineHeight,
  ) {
    final cacheValid =
        _wrapMetrics.matchesConfig(maxWidth, fontSize, lineHeight) &&
        _wrapMetrics.lineCount == _lineCount;
    if (!cacheValid) {
      final lines = text.split('\n');
      final rows = <int>[
        for (final line in lines)
          _wrapRowsForLine(line, maxWidth, fontSize, lineHeight, style, strut),
      ];
      _wrapMetrics.rebuild(
        rows,
        width: maxWidth,
        fontSize: fontSize,
        lineHeight: lineHeight,
      );
    }
    _wrapTextStyle = style;
    _wrapStrutStyle = strut;
    return (
      lineTops: _wrapMetrics.lineTops,
      visualLines: _wrapMetrics.visualLines,
    );
  }

  void _updateCursorInfo(String text) {
    final virtual = _virtualMode;
    final fullLength = virtual ? _virtualText.length : text.length;
    final selection = _effectiveSelection;
    final offset = selection.isValid
        ? selection.extentOffset.clamp(0, fullLength)
        : 0;
    final lineIndex = _lineIndexForOffset(offset);
    final localLine = lineIndex + 1;
    final line = _pageStartLine + localLine;
    final lineCount = _totalLines;
    final lineStart = _lineStarts.isNotEmpty
        ? _lineStarts[lineIndex.clamp(0, _lineStarts.length - 1)]
        : 0;
    var column = 1;
    for (var i = lineStart; i < offset; i++) {
      final code = virtual ? _virtualText.codeUnitAt(i) : text.codeUnitAt(i);
      if (code == 9) {
        column += 4 - ((column - 1) % 4);
      } else if (code != 13) {
        column++;
      }
    }
    final current = widget.handle.cursor.value;
    final sameSource = virtual
        ? _cursorVirtualVersion == _virtualText.version
        : identical(text, _cursorTextRef);
    if (current.line == line &&
        current.column == column &&
        current.lineCount == lineCount &&
        offset == _lastCursorExtent &&
        sameSource) {
      return;
    }
    _lastCursorExtent = offset;
    if (virtual) {
      _cursorVirtualVersion = _virtualText.version;
    } else {
      _cursorTextRef = text;
    }
    if (current.line != line ||
        current.column != column ||
        current.lineCount != lineCount) {
      widget.handle.cursor.value = EditorCursorInfo(
        line: line,
        column: column,
        lineCount: lineCount,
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

  void _onPageFocusChanged() {
    if (!_pageFocus.hasFocus && mounted) _syncPageInput();
  }

  void _resetScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final controller in [
        _verticalScroll,
        _horizontalScroll,
        _virtualVerticalScroll,
        _virtualHorizontalScroll,
      ]) {
        if (controller.hasClients) controller.jumpTo(0);
      }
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

  void _focusEditor() {
    if (mounted) _editorFocus.requestFocus();
  }

  void _cut() {
    _copy();
    _replaceSelection('');
  }

  void _copy() {
    final selection = _effectiveSelection;
    if (!selection.isValid || selection.isCollapsed) return;
    unawaited(
      Clipboard.setData(ClipboardData(text: selection.textInside(_fullText))),
    );
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || !mounted) return;
    _replaceSelection(text);
  }

  void _replaceSelection(String replacement) {
    if (_virtualMode && _virtualSelectionOverride != null) {
      final selection = _effectiveSelection;
      _replaceVirtualGlobalRange(
        selection.start,
        selection.end,
        replacement,
        cursor: selection.start + replacement.length,
      );
      _editorFocus.requestFocus();
      return;
    }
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
    if (_virtualMode) {
      _virtualSelectionOverride = TextSelection(
        baseOffset: 0,
        extentOffset: _virtualText.length,
      );
      final previousSuppress = _suppressTextSync;
      _suppressTextSync = true;
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
      _suppressTextSync = previousSuppress;
      _updateCursorInfo('');
      _editorFocus.requestFocus();
      return;
    }
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
    _editorFocus.requestFocus();
  }

  String get _baseName => _data.name.split(RegExp(r'[/\\]')).last;

  Future<bool> _flushCurrentPage() async {
    _highlightSyncTimer?.cancel();
    _highlightSyncTimer = null;
    return _flushPageEdits();
  }

  Future<bool> _flushPageEdits() async {
    while (true) {
      final inflight = _pageSyncFuture;
      if (inflight != null) {
        final ok = await inflight;
        if (!ok) return false;
        if (_pendingPageEdits.isEmpty) return true;
        continue;
      }
      if (_pageSyncUnknown) return false;
      final queued = List.of(_pendingPageEdits);
      if (queued.isEmpty) {
        if (!_pageHasUnsyncedEdits) return true;
        if (!_virtualMode && _fullText == _syncedPageText) {
          _pageHasUnsyncedEdits = false;
          _syncedPageText = _fullText;
          _updateDirty();
          return true;
        }
        return false;
      }
      final completer = Completer<bool>();
      _pageSyncFuture = completer.future;
      var ok = true;
      try {
        if (!mounted) {
          ok = false;
        } else {
          final res = await AppScope.of(context).bridge
              .filesTextApplyEdits(widget.sessionId, _data.editId, _pageIndex, [
                for (final edit in queued)
                  TextEditOperationData(
                    start: edit.start,
                    end: edit.end,
                    replacement: edit.replacement,
                  ),
              ], expectedRevision: _pageRevision);
          if (!res.ok) {
            if (res.error?.contains('revision') == true) {
              _pageSyncUnknown = true;
            }
            if (mounted) {
              setState(() => _error = res.error ?? 'edit sync failed');
            }
            ok = false;
          } else {
            _pageRevision = res.revision;
          }
        }
      } catch (e) {
        _pageSyncUnknown = true;
        if (mounted) {
          setState(() => _error = 'edit sync status unknown: $e');
        }
        ok = false;
      } finally {
        if (ok) {
          final remove = math.min(queued.length, _pendingPageEdits.length);
          _pendingPageEdits.removeRange(0, remove);
        }
        if (ok && _pendingPageEdits.isEmpty) {
          _pageHasUnsyncedEdits = false;
          if (!_virtualMode) _syncedPageText = _controller.text;
          if (mounted) _updateDirty();
        }
        _pageSyncFuture = null;
        if (!completer.isCompleted) completer.complete(ok);
      }
      if (!ok) return false;
      if (_pendingPageEdits.isEmpty) return true;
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
        _pageRevision = page.revision;
        _recalculatePageLineOffsets();
        _syncedPageText = page.content;
        _pageHasUnsyncedEdits = false;
        _pageSyncUnknown = false;
        _pendingPageEdits.clear();
        _loadPageText(page.content);
        _loadingPage = false;
        _error = null;
      });
      if (!_pageLayoutLoaded) unawaited(_refreshPageLayout());
      _updateSyntaxWindow(scrollOffset: 0);
      // Highlight the freshly loaded page before the next frame so the
      // editor does not have to lay out the page twice while searching.
      if (_searchActive) _applySearchHighlights();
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
      _pageHasUnsyncedEdits = false;
      if (!_virtualMode) _syncedPageText = _controller.text;
      _updateDirty();
      showAppToast(
        context,
        l10n.t(remote ? 'saved_to_remote' : 'saved'),
        kind: AppToastKind.success,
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
      await _flushPageEdits();
      if (!mounted) return false;
      _pendingPageEdits.clear();
      _pageSyncUnknown = false;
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
        _pageRevision = data.pageRevision > BigInt.zero
            ? data.pageRevision
            : BigInt.one;
        _size = data.size;
        _modified = data.modified;
        _syncedPageText = data.content;
        _pageHasUnsyncedEdits = false;
        _loadPageText(data.content);
        _dirtyNotifier.value = false;
        _loadingPage = false;
        _matches = const [];
        _matchIndex = -1;
        _searchTotal = 0;
        _searchOffset = 0;
        _searchActive = false;
        _error = null;
      });
      _updateSyntaxWindow(scrollOffset: 0);
      _undoHistory.value = UndoHistoryValue.empty;
      _syncPageInput();
      _resetScroll();
      unawaited(_refreshPageLayout());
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
}
