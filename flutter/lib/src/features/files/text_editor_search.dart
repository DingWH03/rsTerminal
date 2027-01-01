part of 'text_editor_dialog.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Search paging, query execution and match navigation.
extension _TextEditorSearch on _TextEditorDocumentState {
  void _scheduleSearchHighlightSync() {
    if (_highlightSyncScheduled) return;
    _highlightSyncScheduled = true;
    _searchHighlightSyncTimer?.cancel();
    _searchHighlightSyncTimer = Timer(const Duration(milliseconds: 140), () {
      _searchHighlightSyncTimer = null;
      _highlightSyncScheduled = false;
      if (mounted) _applySearchHighlights();
    });
  }

  (int, int)? _currentSearchLocalRange(int windowStart, int textLength) {
    if (!_searchActive ||
        _matchIndex < 0 ||
        _matchIndex >= _matches.length ||
        textLength <= 0) {
      return null;
    }
    final match = _matches[_matchIndex];
    if (match.pageIndex != _pageIndex) return null;
    final localStart = match.offset - windowStart;
    final localEnd = localStart + match.length;
    final start = localStart.clamp(0, textLength);
    final end = localEnd.clamp(start, textLength);
    return end > start ? (start, end) : null;
  }

  void _presentSearchHighlights(
    List<(int, int)> ranges, {
    required Color normalColor,
    required Color currentColor,
  }) {
    final textLength = _controller.text.length;
    final windowStart = _virtualMode ? _windowStartOffset : 0;
    final current = _currentSearchLocalRange(windowStart, textLength);
    _controller.setSearchHighlights(
      ranges: ranges,
      current: current,
      highlightColor: normalColor,
      currentColor: currentColor,
    );
  }

  void _applySearchHighlights() {
    if (!mounted) return;
    final text = _controller.text;
    final windowStart = _virtualMode ? _windowStartOffset : 0;
    final query = _searchController.text;
    final active = _searchActive && query.isNotEmpty;
    final useRegex = _advancedSearchOpen && _searchRegex;
    final scheme = Theme.of(context).colorScheme;
    final normalColor = scheme.primary.withValues(alpha: .28);
    final currentColor = scheme.primary.withValues(alpha: .52);
    if (!active || text.isEmpty) {
      _searchHighlightRequest++;
      _searchHighlightBaseKey = null;
      _searchHighlightTextRef = null;
      _searchHighlightRequestedKey = null;
      _searchHighlightRequestedTextRef = null;
      _searchHighlightRanges = const [];
      final current = _currentSearchLocalRange(windowStart, text.length);
      _controller.setSearchHighlights(
        ranges: const [],
        current: current,
        highlightColor: normalColor,
        currentColor: currentColor,
      );
      return;
    }
    final baseKey =
        '$query|$useRegex|$_searchCaseSensitive|$_searchWholeWord|'
        '$_pageIndex|$windowStart';
    if (_searchHighlightBaseKey == baseKey &&
        identical(_searchHighlightTextRef, text)) {
      _presentSearchHighlights(
        _searchHighlightRanges,
        normalColor: normalColor,
        currentColor: currentColor,
      );
      return;
    }
    if (_searchHighlightRequestedKey == baseKey &&
        identical(_searchHighlightRequestedTextRef, text)) {
      return;
    }
    _searchHighlightRequestedKey = baseKey;
    _searchHighlightRequestedTextRef = text;
    final request = ++_searchHighlightRequest;
    final pageIndex = _pageIndex;
    final epoch = _highlightEpoch;
    final windowEnd = windowStart + text.length;
    unawaited(
      _requestSearchHighlights(
        request: request,
        baseKey: baseKey,
        textRef: text,
        pageIndex: pageIndex,
        epoch: epoch,
        windowStart: windowStart,
        windowEnd: windowEnd,
        query: query,
        caseSensitive: _searchCaseSensitive,
        wholeWord: _searchWholeWord,
        useRegex: useRegex,
      ),
    );
  }

  Future<void> _requestSearchHighlights({
    required int request,
    required String baseKey,
    required String textRef,
    required int pageIndex,
    required int epoch,
    required int windowStart,
    required int windowEnd,
    required String query,
    required bool caseSensitive,
    required bool wholeWord,
    required bool useRegex,
  }) async {
    if (!await _flushPageEdits()) return;
    if (!mounted ||
        request != _searchHighlightRequest ||
        epoch != _highlightEpoch ||
        pageIndex != _pageIndex ||
        !identical(_controller.text, textRef)) {
      return;
    }
    List<TextHighlightSpanData> spans;
    try {
      spans = await AppScope.of(context).bridge.filesTextSearchHighlights(
        widget.sessionId,
        _data.editId,
        pageIndex,
        query,
        caseSensitive: caseSensitive,
        wholeWord: wholeWord,
        useRegex: useRegex,
        rangeStart: windowStart,
        rangeEnd: windowEnd,
        limit: 4000,
      );
    } catch (_) {
      if (mounted && request == _searchHighlightRequest) {
        _searchHighlightRequestedKey = null;
        _searchHighlightRequestedTextRef = null;
      }
      return;
    }
    if (!mounted ||
        request != _searchHighlightRequest ||
        epoch != _highlightEpoch ||
        pageIndex != _pageIndex ||
        !identical(_controller.text, textRef)) {
      return;
    }
    final textLength = textRef.length;
    final ranges = <(int, int)>[];
    for (final span in spans) {
      final start = (span.start - windowStart).clamp(0, textLength);
      final end = (span.end - windowStart).clamp(0, textLength);
      if (end > start) ranges.add((start, end));
    }
    _searchHighlightRanges = ranges;
    _searchHighlightBaseKey = baseKey;
    _searchHighlightTextRef = textRef;
    _searchHighlightRequestedKey = null;
    _searchHighlightRequestedTextRef = null;
    final scheme = Theme.of(context).colorScheme;
    _presentSearchHighlights(
      ranges,
      normalColor: scheme.primary.withValues(alpha: .28),
      currentColor: scheme.primary.withValues(alpha: .52),
    );
  }

  int get _searchPageCount => math.max(
    1,
    (_searchTotal + _TextEditorDocumentState._searchPageSize - 1) ~/
        _TextEditorDocumentState._searchPageSize,
  );

  int get _searchCurrentPage =>
      (_searchOffset ~/ _TextEditorDocumentState._searchPageSize) + 1;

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
    final offset = (desired - 1) * _TextEditorDocumentState._searchPageSize;
    if (offset == _searchOffset) {
      _syncSearchPageInput();
      return;
    }
    unawaited(_loadSearchPage(offset));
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
      await _loadSearchPage(
        _searchOffset + _TextEditorDocumentState._searchPageSize,
      );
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
        math.max(0, _searchOffset - _TextEditorDocumentState._searchPageSize),
        selectLast: true,
      );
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
        limit: _TextEditorDocumentState._searchPageSize,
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
    final length = _fullTextLength;
    final start = match.offset.clamp(0, length);
    final end = (match.offset + match.length).clamp(start, length);
    setState(() => _matchIndex = index);
    if (_virtualMode) {
      _revealVirtualRange(start, end);
    } else {
      _controller.selection = TextSelection(
        baseOffset: start,
        extentOffset: end,
      );
    }
    _editorFocus.requestFocus();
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

  void _focusSearch() {
    final selected = searchQueryFromSelection(_fullText, _effectiveSelection);
    if (selected != null && selected != _searchController.text) {
      _searchController.text = selected;
      _clearSearchResults();
    }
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
}
