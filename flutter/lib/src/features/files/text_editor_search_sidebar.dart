part of 'text_editor_dialog.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Advanced search sidebar layout and controls.
extension _TextEditorSearchSidebar on _TextEditorDocumentState {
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
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          _closeSearchSidebar(controller);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Material(
        color: scheme.surfaceContainerLow,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 34,
              padding: const EdgeInsets.only(left: 10, right: 2),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: scheme.outlineVariant),
                ),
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
                    onPressed: () => _closeSearchSidebar(controller),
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
                                padding: const EdgeInsets.symmetric(
                                  vertical: 1,
                                ),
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
                  if (_searchActive &&
                      _searchTotal >
                          _TextEditorDocumentState._searchPageSize) ...[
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
                                        _searchOffset -
                                            _TextEditorDocumentState
                                                ._searchPageSize,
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
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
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
                                      _searchOffset +
                                          _TextEditorDocumentState
                                              ._searchPageSize,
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
                                      ((_searchTotal - 1) ~/
                                              _TextEditorDocumentState
                                                  ._searchPageSize) *
                                          _TextEditorDocumentState
                                              ._searchPageSize,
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
      ),
    );
  }

  void _closeSearchSidebar(AppController controller) {
    _editorFocus.requestFocus();
    unawaited(controller.setEditorShowSearch(false));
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
}
