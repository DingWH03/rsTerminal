part of 'text_editor_dialog.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Virtualized large-file viewport state and helpers.
extension _TextEditorVirtual on _TextEditorDocumentState {
  String get _fullText => _virtualMode ? _virtualText : _controller.text;

  TextSelection get _effectiveSelection {
    final override = _virtualSelectionOverride;
    if (_virtualMode && override != null) return override;
    final selection = _controller.selection;
    if (!_virtualMode || !selection.isValid) return selection;
    int global(int local) =>
        (_windowStartOffset + local).clamp(0, _virtualText.length);
    return TextSelection(
      baseOffset: global(selection.baseOffset),
      extentOffset: global(selection.extentOffset),
      affinity: selection.affinity,
      isDirectional: selection.isDirectional,
    );
  }

  int _lineIndexForOffset(int offset) {
    if (_lineStarts.isEmpty) return 0;
    var lo = 0;
    var hi = _lineStarts.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_lineStarts[mid] <= offset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return (lo - 1).clamp(0, _lineStarts.length - 1);
  }

  void _syncVirtualModeForWrap(bool wrap, {bool notify = true}) {
    if (!_virtualModeInitialized) _virtualModeInitialized = true;
    final full = _fullText;
    final desired =
        full.length > _TextEditorDocumentState._virtualHighlightThreshold;
    if (desired == _virtualMode) return;

    if (desired) {
      _virtualText = full;
      _virtualMode = true;
      _virtualSelectionOverride = null;
      _controller.externalHighlight = false;
      final selection = _controller.selection.isValid
          ? _controller.selection
          : const TextSelection.collapsed(offset: 0);
      var anchorLine = _lineIndexForOffset(selection.extentOffset);
      final wrapTops = _layoutWrapTops;
      if (_layoutWrapEnabled &&
          wrapTops != null &&
          wrapTops.length == _lineStarts.length &&
          wrapTops.isNotEmpty &&
          _verticalScroll.hasClients) {
        final offset = _verticalScroll.offset;
        var lo = 0;
        var hi = wrapTops.length;
        while (lo < hi) {
          final mid = (lo + hi) >> 1;
          if (wrapTops[mid] + _layoutLineHeight < offset) {
            lo = mid + 1;
          } else {
            hi = mid;
          }
        }
        if (lo < wrapTops.length) anchorLine = lo;
      }
      const windowLines = 240;
      final startLine = math.max(
        0,
        math.min(anchorLine - 10, math.max(0, _lineCount - windowLines)),
      );
      _setVirtualWindow(
        startLine,
        math.min(_lineCount, startLine + windowLines),
        globalSelection: selection,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_virtualMode || !_virtualVerticalScroll.hasClients) {
          return;
        }
        final target = _visualLineTop(anchorLine)
            .clamp(0.0, _virtualVerticalScroll.position.maxScrollExtent);
        _virtualVerticalScroll.jumpTo(target);
      });
    } else {
      final full = _virtualText;
      final selection = _effectiveSelection;
      final anchorLine = _lineIndexForOffset(
        selection.isValid ? selection.extentOffset : 0,
      );
      _virtualMode = false;
      _virtualSelectionOverride = null;
      _windowText = '';
      _windowStartLine = 0;
      _windowEndLine = 0;
      _windowStartOffset = 0;
      final previousSuppress = _suppressTextSync;
      _suppressTextSync = true;
      _controller.value = TextEditingValue(
        text: full,
        selection: TextSelection.collapsed(
          offset: selection.isValid
              ? selection.extentOffset.clamp(0, full.length)
              : 0,
        ),
      );
      _controller.externalHighlight = false;
      _suppressTextSync = previousSuppress;
      _undoHistory.value = UndoHistoryValue.empty;
      _updateSyntaxWindow(scrollOffset: 0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _virtualMode || !_verticalScroll.hasClients) return;
        final target = _visualLineTop(anchorLine);
        _verticalScroll.jumpTo(
          target.clamp(0.0, _verticalScroll.position.maxScrollExtent),
        );
      });
    }
    _metricsSource = full;
    _applySyntaxTokensToController();
    _scheduleHighlightRequest();
    if (notify && mounted) setState(() {});
  }

  /// Replace the whole page text, either directly or through a virtual window.
  void _loadPageText(String content) {
    _virtualText = content;
    _resetPageMetrics(content);
    _pendingPageEdits.clear();
    _pageHasUnsyncedEdits = false;
    _syncCurrentPageNewlines();
    _virtualSelectionOverride = null;
    final previousSuppress = _suppressTextSync;
    _suppressTextSync = true;
    final desired =
        content.length > _TextEditorDocumentState._virtualHighlightThreshold;
    _virtualMode = desired;
    _controller.externalHighlight = false;
    if (desired) {
      _windowStartLine = 0;
      _windowEndLine = 0;
      _windowStartOffset = 0;
      _windowText = '';
      _setVirtualWindow(
        0,
        math.min(_lineCount, 240),
        globalSelection: const TextSelection.collapsed(offset: 0),
      );
    } else {
      _windowStartLine = 0;
      _windowEndLine = 0;
      _windowStartOffset = 0;
      _windowText = '';
      _controller.value = TextEditingValue(
        text: content,
        selection: const TextSelection.collapsed(offset: 0),
      );
      _undoHistory.value = UndoHistoryValue.empty;
      _updateSyntaxWindow(scrollOffset: 0);
    }
    _suppressTextSync = previousSuppress;
    _resetHighlightState();
    _updateCursorInfo(content);
    _scheduleHighlightRequest(delay: Duration.zero);
  }

  void _setVirtualWindow(
    int startLine,
    int endLine, {
    TextSelection? globalSelection,
  }) {
    final count = _lineStarts.length;
    if (count == 0 || _virtualText.isEmpty) return;
    var start = startLine.clamp(0, count - 1);
    var end = endLine.clamp(start + 1, count);
    if (end <= start) end = math.min(count, start + 1);
    final startOffset = _lineStarts[start];
    final endOffset = end < count
        ? math.max(startOffset, _lineStarts[end] - 1)
        : _virtualText.length;
    final newText = _virtualText.substring(startOffset, endOffset);
    final selection =
        globalSelection ??
        (_controller.selection.isValid ? _effectiveSelection : null);

    TextSelection mapSelection(TextSelection? value) {
      if (value == null || !value.isValid) {
        return const TextSelection.collapsed(offset: 0);
      }
      int local(int globalOffset) {
        if (globalOffset <= startOffset) return 0;
        if (globalOffset >= endOffset) return newText.length;
        return globalOffset - startOffset;
      }

      return TextSelection(
        baseOffset: local(value.baseOffset),
        extentOffset: local(value.extentOffset),
        affinity: value.affinity,
        isDirectional: value.isDirectional,
      );
    }

    final windowChanged =
        newText != _windowText ||
        start != _windowStartLine ||
        end != _windowEndLine;
    _windowStartLine = start;
    _windowEndLine = end;
    _windowStartOffset = startOffset;
    _windowText = newText;
    final previousSuppress = _suppressTextSync;
    _suppressTextSync = true;
    _controller.value = TextEditingValue(
      text: newText,
      selection: mapSelection(selection),
    );
    _controller.setSyntaxWindow(0, newText.length);
    _applySyntaxTokensToController();
    _suppressTextSync = previousSuppress;
    // Undo values from a previous window would be applied at this window's
    // offsets, corrupting the backing page text. Reset on every window swap.
    if (windowChanged) _undoHistory.value = UndoHistoryValue.empty;
  }

  /// Replace a global range of the virtual page and recenter around [cursor].
  void _replaceVirtualGlobalRange(
    int start,
    int end,
    String replacement, {
    int? cursor,
  }) {
    final full = _virtualText;
    final clampedStart = start.clamp(0, full.length);
    final clampedEnd = end.clamp(clampedStart, full.length);
    final next = full.replaceRange(clampedStart, clampedEnd, replacement);
    _virtualText = next;
    _virtualSelectionOverride = null;
    _updatePageMetricsForEdit(
      full,
      next,
      clampedStart,
      clampedEnd,
      replacement,
    );
    _metricsSource = next;
    _syncCurrentPageNewlines();
    final target = (cursor ?? clampedStart + replacement.length).clamp(
      0,
      next.length,
    );
    final line = _lineIndexForOffset(target);
    final windowLines = math.max(80, _windowEndLine - _windowStartLine);
    var newStart = (line - windowLines ~/ 2)
        .clamp(0, math.max(0, _lineCount - windowLines))
        .toInt();
    if (newStart + windowLines > _lineCount) {
      newStart = math.max(0, _lineCount - windowLines);
    }
    _setVirtualWindow(
      newStart,
      math.min(_lineCount, newStart + windowLines),
      globalSelection: TextSelection.collapsed(offset: target),
    );
    _applyLocalEditToHighlightSpans(
      clampedStart,
      clampedEnd,
      replacement.length,
    );
    _updateCursorInfo(next);
    if (_searchActive) _scheduleSearchHighlightSync();
    if (mounted) setState(() {});
    _scrollLineIntoView(line);
  }

  void _onVirtualTextChanged() {
    final newWindowText = _controller.text;
    if (newWindowText == _windowText) {
      // A real user selection change cancels the logical select-all override.
      _virtualSelectionOverride = null;
      _maybeRecenterVirtualForCursor();
      _updateCursorInfo(_virtualText);
      return;
    }
    if (_virtualSelectionOverride != null) {
      // The whole page was logically selected; the field replaced its visible
      // window with the inserted text, which is the new page content.
      _replaceVirtualGlobalRange(
        0,
        _virtualText.length,
        newWindowText,
        cursor: newWindowText.length,
      );
      return;
    }
    final old = _windowText;
    var prefix = 0;
    while (prefix < old.length &&
        prefix < newWindowText.length &&
        old.codeUnitAt(prefix) == newWindowText.codeUnitAt(prefix)) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < old.length - prefix &&
        suffix < newWindowText.length - prefix &&
        old.codeUnitAt(old.length - 1 - suffix) ==
            newWindowText.codeUnitAt(newWindowText.length - 1 - suffix)) {
      suffix++;
    }
    final inserted = newWindowText.substring(
      prefix,
      newWindowText.length - suffix,
    );
    final globalStart = _windowStartOffset + prefix;
    final globalEnd = _windowStartOffset + old.length - suffix;
    final oldFull = _virtualText;
    final nextFull = oldFull.replaceRange(globalStart, globalEnd, inserted);
    _virtualText = nextFull;
    _windowText = newWindowText;
    _updatePageMetricsForEdit(
      oldFull,
      nextFull,
      globalStart,
      globalEnd,
      inserted,
    );
    _windowStartLine = _windowStartLine.clamp(0, math.max(0, _lineCount - 1));
    _windowEndLine =
        _windowStartLine + '\n'.allMatches(newWindowText).length + 1;
    _metricsSource = nextFull;
    _syncCurrentPageNewlines();
    _applyLocalEditToHighlightSpans(globalStart, globalEnd, inserted.length);
    _updateCursorInfo(nextFull);
    _controller.setSyntaxWindow(0, newWindowText.length);
    if (_searchActive) _scheduleSearchHighlightSync();
    if (mounted) setState(() {});
    _maybeRecenterVirtualForCursor();
  }

  void _updateDirty() {
    final changed =
        _pageHasUnsyncedEdits || !identical(_fullText, _syncedPageText);
    if (changed) {
      if (!_dirtyNotifier.value) _dirtyNotifier.value = true;
    } else if (_pageCount == 1 && _dirtyNotifier.value) {
      _dirtyNotifier.value = false;
    }
  }

  double _visualLineTop(int line) {
    final tops = _layoutWrapEnabled ? _layoutWrapTops : null;
    final lineHeight = _layoutLineHeight > 0 ? _layoutLineHeight : 14.0;
    if (tops != null && tops.isNotEmpty && tops.length == _lineStarts.length) {
      if (line <= 0) return tops.first;
      if (line < tops.length) return tops[line];
      return _layoutVisualLines * lineHeight;
    }
    return line * lineHeight;
  }

  double _visualLineHeight(int line) {
    final tops = _layoutWrapEnabled ? _layoutWrapTops : null;
    final lineHeight = _layoutLineHeight > 0 ? _layoutLineHeight : 14.0;
    if (tops != null &&
        tops.isNotEmpty &&
        tops.length == _lineStarts.length &&
        line >= 0 &&
        line < tops.length) {
      final next = line + 1 < tops.length
          ? tops[line + 1]
          : _layoutVisualLines * lineHeight;
      return math.max(lineHeight, next - tops[line]);
    }
    return lineHeight;
  }

  int _lineAtVisualOffset(double y) {
    if (_lineCount <= 0) return 0;
    final tops = _layoutWrapEnabled ? _layoutWrapTops : null;
    final lineHeight = _layoutLineHeight > 0 ? _layoutLineHeight : 14.0;
    if (tops == null || tops.isEmpty || tops.length != _lineStarts.length) {
      return (y / lineHeight).floor().clamp(0, _lineCount - 1);
    }
    if (_wrapMetrics.lineCount == _lineCount) {
      return _wrapMetrics.lineForVisualOffset(y);
    }
    var lo = 0;
    var hi = tops.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (tops[mid] <= y) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return (lo - 1).clamp(0, tops.length - 1);
  }

  void _scrollLineIntoView(int line) {
    if (!_virtualVerticalScroll.hasClients) return;
    final viewport = _layoutViewportHeight > 0 ? _layoutViewportHeight : 600.0;
    final top =
        _TextEditorDocumentState._editorVerticalPadding + _visualLineTop(line);
    final bottom = top + _visualLineHeight(line);
    final offset = _virtualVerticalScroll.offset;
    if (top < offset) {
      _virtualVerticalScroll.jumpTo(
        top.clamp(0.0, _virtualVerticalScroll.position.maxScrollExtent),
      );
    } else if (bottom > offset + viewport) {
      _virtualVerticalScroll.jumpTo(
        (bottom - viewport).clamp(
          0.0,
          _virtualVerticalScroll.position.maxScrollExtent,
        ),
      );
    }
  }

  void _maybeRecenterVirtualForCursor() {
    if (!_virtualMode || _suppressTextSync) return;
    if (_virtualSelectionOverride != null) return;
    final text = _controller.text;
    if (text.isEmpty) return;
    final selection = _controller.selection;
    if (!selection.isValid) return;
    final localExtent = selection.extentOffset.clamp(0, text.length);
    final globalExtent = _windowStartOffset + localExtent;
    final line = _lineIndexForOffset(globalExtent);
    final windowLines = _windowEndLine - _windowStartLine;
    final margin = math.min(4, math.max(1, windowLines ~/ 6));
    final needsRecentering =
        line < _windowStartLine + margin && _windowStartLine > 0 ||
        line >= _windowEndLine - margin && _windowEndLine < _lineCount;
    if (needsRecentering) {
      final targetLines = math.max(windowLines, 80);
      var newStart = (line - targetLines ~/ 2)
          .clamp(0, math.max(0, _lineCount - targetLines))
          .toInt();
      if (newStart + targetLines > _lineCount) {
        newStart = math.max(0, _lineCount - targetLines);
      }
      final globalSelection = _effectiveSelection;
      _setVirtualWindow(
        newStart,
        math.min(_lineCount, newStart + targetLines),
        globalSelection: globalSelection,
      );
      _scheduleHighlightRequest();
      if (_searchActive) _scheduleSearchHighlightSync();
      if (mounted) setState(() {});
    }
    _scrollLineIntoView(line);
  }

  void _syncVirtualWindowForScroll() {
    if (!_virtualMode || _suppressTextSync) return;
    if (!_virtualVerticalScroll.hasClients) return;
    final viewport = _layoutViewportHeight > 0 ? _layoutViewportHeight : 600.0;
    final offset = _virtualVerticalScroll.offset;
    final viewTop = math.max(
      0.0,
      offset - _TextEditorDocumentState._editorVerticalPadding,
    );
    final viewBottom = math.max(
      viewTop,
      offset + viewport - _TextEditorDocumentState._editorVerticalPadding,
    );
    final first = _lineAtVisualOffset(viewTop).clamp(0, _lineCount - 1);
    final last = _lineAtVisualOffset(viewBottom).clamp(first, _lineCount - 1);
    if (first >= _windowStartLine + 2 && last < _windowEndLine - 2) return;
    const buffer = 32;
    final newStart = math.max(0, first - buffer).clamp(0, _lineCount - 1);
    final newEnd = math.min(_lineCount, last + 1 + buffer);
    if (newStart == _windowStartLine && newEnd == _windowEndLine) return;
    final globalSelection = _controller.selection.isValid
        ? _effectiveSelection
        : null;
    _setVirtualWindow(newStart, newEnd, globalSelection: globalSelection);
    _scheduleHighlightRequest();
    if (_searchActive) _scheduleSearchHighlightSync();
    if (mounted) setState(() {});
  }

  void _revealVirtualRange(int start, int end) {
    if (!_virtualMode) return;
    _virtualSelectionOverride = null;
    final lineStart = _lineIndexForOffset(start);
    final lineEnd = _lineIndexForOffset(end);
    final newStart = math.max(0, lineStart - 10);
    final newEnd = math.min(_lineCount, math.max(lineEnd + 11, newStart + 80));
    _setVirtualWindow(
      newStart,
      newEnd,
      globalSelection: TextSelection(baseOffset: start, extentOffset: end),
    );
    _scheduleHighlightRequest();
    if (_virtualVerticalScroll.hasClients) {
      final viewport = _layoutViewportHeight > 0
          ? _layoutViewportHeight
          : 600.0;
      final target =
          (_TextEditorDocumentState._editorVerticalPadding +
                  _visualLineTop(lineStart) -
                  viewport * 0.33)
              .clamp(0.0, _virtualVerticalScroll.position.maxScrollExtent);
      _virtualVerticalScroll.jumpTo(target);
    }
    if (mounted) setState(() {});
    if (_searchActive) _scheduleSearchHighlightSync();
  }
}
