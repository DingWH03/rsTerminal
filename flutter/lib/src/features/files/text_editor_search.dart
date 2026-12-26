part of 'text_editor_dialog.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Search paging, query execution and match navigation.
extension _TextEditorSearch on _TextEditorDocumentState {
  void _scheduleSearchHighlightSync() {
    if (_highlightSyncScheduled) return;
    _highlightSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _highlightSyncScheduled = false;
      if (mounted) _applySearchHighlights();
    });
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
    (int, int)? current;
    if (active && _matchIndex >= 0 && _matchIndex < _matches.length) {
      final match = _matches[_matchIndex];
      if (match.pageIndex == _pageIndex) {
        final localStart = match.offset - windowStart;
        final localEnd = localStart + match.length;
        final start = localStart.clamp(0, text.length);
        final end = localEnd.clamp(start, text.length);
        if (end > start) current = (start, end);
      }
    }
    final key =
        '$active|$query|$useRegex|$_searchCaseSensitive|$_searchWholeWord|'
        '$_matchIndex|$_pageIndex|$windowStart|${current?.$1}|${current?.$2}|'
        '${normalColor.toARGB32()}|${currentColor.toARGB32()}';
    if (_appliedHighlightKey == key && identical(_highlightTextRef, text)) {
      return;
    }
    _appliedHighlightKey = key;
    _highlightTextRef = text;
    final ranges = active
        ? findSearchHighlightRanges(
            text,
            query,
            caseSensitive: _searchCaseSensitive,
            wholeWord: _searchWholeWord,
            regex: useRegex,
          )
        : const <(int, int)>[];
    _controller.setSearchHighlights(
      ranges: ranges,
      current: current,
      highlightColor: normalColor,
      currentColor: currentColor,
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
    final length = _fullText.length;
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
