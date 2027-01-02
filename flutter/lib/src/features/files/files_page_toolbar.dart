part of 'files_page.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Toolbar, path/search bar, view menu and selection controls builders.
extension _FilesPageToolbar on _FilesPageState {
  Widget _toolbar(
    BuildContext context,
    FileManagerFrame frame,
    FilePaneData active,
    dynamic l10n,
    double width,
    Set<String> selected,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final ui = _paneUi(active.pane);
    final transfer = frame.transfer;
    final selectionActive = selected.isNotEmpty;
    final activeCount = transfer.tasks
        .where((t) => t.state == 'running' || t.state == 'queued')
        .length;
    final navButtons = <Widget>[
      _ToolbarButton(
        icon: AppFileGlyphIcon(AppFileGlyph.back, size: AppSizes.toolbarIcon),
        tooltip: l10n.t('fm_history_back'),
        onPressed: _canGoBack(ui) ? () => _goHistory(active, ui, -1) : null,
      ),
      _ToolbarButton(
        icon: AppFileGlyphIcon(
          AppFileGlyph.forward,
          size: AppSizes.toolbarIcon,
        ),
        tooltip: l10n.t('fm_history_forward'),
        onPressed: _canGoForward(ui) ? () => _goHistory(active, ui, 1) : null,
      ),
      _ToolbarButton(
        icon: AppFileGlyphIcon(AppFileGlyph.up, size: AppSizes.toolbarIcon),
        tooltip: l10n.t('parent_folder'),
        onPressed: () => _navigateUp(active.pane),
      ),
      _ToolbarButton(
        icon: AppFileGlyphIcon(
          AppFileGlyph.refresh,
          size: AppSizes.toolbarIcon,
        ),
        tooltip: l10n.t('refresh'),
        onPressed: () => _refresh(),
      ),
    ];
    final actionButtons = <Widget>[
      _ToolbarButton(
        icon: AppFileGlyphIcon(
          AppFileGlyph.folderPlus,
          size: AppSizes.toolbarIcon,
        ),
        tooltip: l10n.t('fm_create_folder'),
        onPressed: () => _createFolder(),
      ),
      _ToolbarButton(
        icon: Badge(
          isLabelVisible: frame.clipboardCount > 0,
          label: Text('${frame.clipboardCount}'),
          child: AppFileGlyphIcon(
            AppFileGlyph.paste,
            size: AppSizes.toolbarIcon,
          ),
        ),
        tooltip: l10n.t('paste'),
        onPressed: () => _paste(),
      ),
      _ToolbarButton(
        icon: Badge(
          isLabelVisible: activeCount > 0,
          label: Text('$activeCount'),
          child: AppFileGlyphIcon(
            AppFileGlyph.transfers,
            size: AppSizes.toolbarIcon,
          ),
        ),
        tooltip: l10n.t('fm_transfer_tasks'),
        onPressed: () => _showTransferQueue(frame),
      ),
      _viewMenu(context, active, l10n),
    ];

    final selectionBadge = Tooltip(
      message: l10n.t('fm_selected_count', {'count': selected.length}),
      child: Container(
        key: const ValueKey('files-selection-count'),
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: .14),
          borderRadius: BorderRadius.circular(AppRadii.pill),
          border: Border.all(color: scheme.primary.withValues(alpha: .25)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppFileGlyphIcon(
              AppFileGlyph.select,
              size: 14,
              color: scheme.primary,
            ),
            const SizedBox(width: 4),
            Text(
              '${selected.length}',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: scheme.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
    final clearSelectionButton = _ToolbarButton(
      icon: AppFileGlyphIcon(AppFileGlyph.close, size: AppSizes.toolbarIcon),
      tooltip: l10n.t('clear_selection'),
      onPressed: () => _clearSelection(active),
    );
    final selectionActionButtons = <Widget>[
      _ToolbarButton(
        icon: AppFileGlyphIcon(AppFileGlyph.copy, size: AppSizes.toolbarIcon),
        tooltip: l10n.t('copy'),
        onPressed: () => _setClipboard(active.pane, selected, false),
      ),
      _ToolbarButton(
        icon: AppFileGlyphIcon(AppFileGlyph.cut, size: AppSizes.toolbarIcon),
        tooltip: l10n.t('cut'),
        onPressed: () => _setClipboard(active.pane, selected, true),
      ),
      _ToolbarButton(
        icon: AppFileGlyphIcon(
          AppFileGlyph.delete,
          size: AppSizes.toolbarIcon,
          color: AppColors.of(context).danger,
        ),
        tooltip: l10n.t('delete'),
        onPressed: () => _delete(active.pane, selected.toList()),
      ),
    ];
    final selectionButtons = <Widget>[
      selectionBadge,
      const SizedBox(width: 2),
      ...selectionActionButtons,
    ];

    final Widget toolbar;
    // Keep the selection panel the same height as the normal header so
    // entering/leaving multi-select never shifts the file list.
    final double headerContentHeight = width < 720 ? 65.0 : 32.0;
    if (selectionActive) {
      if (width < 720) {
        final pathBar = _pathBar(context, active, ui, l10n);
        toolbar = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 30,
              child: Row(
                children: [
                  selectionBadge,
                  const Spacer(),
                  ...selectionActionButtons,
                  clearSelectionButton,
                ],
              ),
            ),
            const SizedBox(height: 3),
            pathBar,
          ],
        );
      } else {
        toolbar = SizedBox(
          height: headerContentHeight,
          child: Row(
            children: [
              ...selectionButtons,
              const Spacer(),
              clearSelectionButton,
            ],
          ),
        );
      }
    } else {
      final pathBar = _pathBar(context, active, ui, l10n);
      if (width < 720) {
        toolbar = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [...navButtons, const Spacer(), ...actionButtons]),
            const SizedBox(height: 3),
            pathBar,
          ],
        );
      } else {
        toolbar = Row(
          children: [
            ...navButtons,
            _toolbarDivider(scheme),
            ...actionButtons,
            const SizedBox(width: 6),
            Expanded(child: pathBar),
          ],
        );
      }
    }

    return Container(
      key: const ValueKey('files-header'),
      padding: const EdgeInsets.fromLTRB(4, 3, 4, 3),
      decoration: BoxDecoration(
        color: selectionActive
            ? Color.alphaBlend(
                scheme.secondaryContainer.withValues(alpha: .28),
                scheme.surfaceContainerLow,
              )
            : scheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          toolbar,
          if (ui.editingPath && ui.suggestions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: _suggestionsView(active, ui),
            ),
        ],
      ),
    );
  }

  Widget _toolbarDivider(ColorScheme scheme) => Container(
    width: 1,
    height: 18,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: scheme.outlineVariant.withValues(alpha: .8),
  );

  BoxDecoration _pathBarDecoration(ColorScheme scheme) => BoxDecoration(
    color: scheme.surfaceContainerHighest.withValues(alpha: .34),
    borderRadius: BorderRadius.circular(AppRadii.control),
    border: Border.all(color: scheme.outlineVariant.withValues(alpha: .72)),
  );

  Widget _pathBar(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
    dynamic l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    if (ui.editingPath) {
      return Container(
        key: const ValueKey('files-path-edit'),
        height: 32,
        decoration: _pathBarDecoration(scheme),
        child: Padding(
          padding: const EdgeInsets.only(left: 8, right: 2),
          child: Row(
            children: [
              AppFileGlyphIcon(
                AppFileGlyph.folder,
                size: 15,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  key: ValueKey('path-${pane.pane}'),
                  controller: ui.path,
                  focusNode: ui.pathFocus,
                  autofocus: true,
                  style: const TextStyle(
                    fontFamily: 'RsTerminalMono',
                    fontSize: 12,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 6),
                    hintText: l10n.t('fm_path_placeholder'),
                    hintStyle: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant.withValues(alpha: .75),
                    ),
                  ),
                  onSubmitted: (value) {
                    setState(() {
                      ui.editingPath = false;
                      ui.suggestions = [];
                    });
                    _pageFocus.requestFocus();
                    unawaited(_navigate(pane.pane, value.trim()));
                  },
                  onChanged: (value) => _requestAutocomplete(pane.pane, value),
                ),
              ),
              _glyphTap(AppFileGlyph.close, l10n.t('cancel'), () {
                setState(() {
                  ui.editingPath = false;
                  ui.path.text = pane.cwd;
                  ui.suggestions = [];
                });
                _pageFocus.requestFocus();
              }),
            ],
          ),
        ),
      );
    }
    if (ui.searchOpen) {
      return Container(
        key: const ValueKey('files-search-bar'),
        height: 32,
        decoration: _pathBarDecoration(scheme),
        child: Padding(
          padding: const EdgeInsets.only(left: 8, right: 2),
          child: Row(
            children: [
              Expanded(child: _searchField(context, pane, l10n, ui)),
              _glyphTap(
                AppFileGlyph.close,
                l10n.t('fm_search_close'),
                () => _closeSearch(pane, ui),
              ),
            ],
          ),
        ),
      );
    }
    final remote = pane.pane == 'remote';
    return SizedBox(
      key: const ValueKey('files-path-bar'),
      height: 32,
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 5),
            child: AppFileGlyphIcon(
              remote ? AppFileGlyph.cloud : AppFileGlyph.local,
              size: 16,
              color: scheme.primary,
            ),
          ),
          Expanded(
            child: Tooltip(
              message: l10n.t('shortcut_files_edit_path'),
              waitDuration: const Duration(milliseconds: 500),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onDoubleTap: () => setState(() => ui.editingPath = true),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: _breadcrumbs(context, pane, ui)),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            l10n.t('fm_items', {'count': pane.entries.length}),
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: scheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 2),
          _glyphTap(
            AppFileGlyph.search,
            l10n.t('fm_search_open'),
            () => _openSearch(pane, ui),
            iconSize: 17,
          ),
        ],
      ),
    );
  }

  void _openSearch(FilePaneData pane, _PaneUi ui) {
    setState(() {
      ui.editingPath = false;
      ui.suggestions = [];
      ui.searchOpen = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ui.searchFocus.requestFocus();
    });
  }

  void _closeSearch(FilePaneData pane, _PaneUi ui) {
    final hadQuery =
        ui.search.text.isNotEmpty || ui.searchResults != null || ui.searching;
    setState(() => ui.searchOpen = false);
    if (hadQuery) {
      _clearSearch(pane, ui);
    }
    _pageFocus.requestFocus();
  }

  void _clearSelection(FilePaneData pane) {
    final selected = _selectedFor(pane.pane);
    setState(() {
      selected.clear();
      _anchor[pane.pane] = null;
    });
    _lastTapKey = null;
    _lastTapAt = null;
  }

  Widget _searchField(
    BuildContext context,
    FilePaneData pane,
    dynamic l10n,
    _PaneUi ui,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        AppFileGlyphIcon(
          AppFileGlyph.search,
          size: 16,
          color: scheme.onSurfaceVariant,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: TextField(
            key: ValueKey('search-${pane.pane}'),
            controller: ui.search,
            focusNode: ui.searchFocus,
            style: const TextStyle(fontSize: 12),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              hintText: l10n.t('fm_search_hint'),
              hintStyle: TextStyle(
                fontSize: 11.5,
                color: scheme.onSurfaceVariant.withValues(alpha: .8),
              ),
            ),
            onChanged: (value) => _onSearchChanged(pane, ui, value),
            onSubmitted: (_) => _runSearch(pane, ui),
          ),
        ),
        if (ui.searching)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (ui.search.text.isNotEmpty || ui.searchResults != null)
          _glyphTap(
            AppFileGlyph.close,
            l10n.t('fm_search_clear'),
            () => _clearSearch(pane, ui),
          ),
        AnchoredMenuButton(
          tooltip: l10n.t('fm_search_options'),
          menuWidth: 200,
          entries: [
            AnchoredMenuItem(
              label: l10n.t('fm_search_recursive'),
              checked: ui.recursive,
              onSelected: () => setState(() => ui.recursive = !ui.recursive),
            ),
            AnchoredMenuItem(
              label: l10n.t('fm_search_regex'),
              checked: ui.regex,
              onSelected: () => setState(() => ui.regex = !ui.regex),
            ),
            AnchoredMenuItem(
              label: l10n.t('fm_search_match_case'),
              checked: ui.caseSensitive,
              onSelected: () =>
                  setState(() => ui.caseSensitive = !ui.caseSensitive),
            ),
            const AnchoredMenuDivider(),
            AnchoredMenuItem(
              label: l10n.t('fm_search_toggle'),
              onSelected: () => unawaited(_runSearch(pane, ui)),
            ),
          ],
          child: SizedBox(
            width: 28,
            height: 28,
            child: Center(
              child: AppFileGlyphIcon(
                AppFileGlyph.sliders,
                size: 16,
                color: ui.recursive || ui.regex || ui.caseSensitive
                    ? scheme.primary
                    : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _glyphTap(
    AppFileGlyph glyph,
    String tooltip,
    VoidCallback onTap, {
    double iconSize = 17,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.small),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: AppFileGlyphIcon(glyph, size: iconSize),
        ),
      ),
    );
  }

  Widget _viewMenu(BuildContext context, FilePaneData active, dynamic l10n) {
    final ui = _paneUi(active.pane);
    final prefs = _controller.prefs;
    final grid = _isGrid(prefs.fileViewMode);
    final details = _isDetails(prefs.fileViewMode);
    final list = !grid && !details;
    final single = prefs.filePaneLayout == 'single';
    final scheme = Theme.of(context).colorScheme;
    final sortArrow = ui.sortAsc
        ? AppFileGlyph.arrowUp
        : AppFileGlyph.arrowDown;
    Widget? check(bool checked) => checked
        ? AppFileGlyphIcon(AppFileGlyph.check, size: 15, color: scheme.primary)
        : null;
    AnchoredMenuItem sortEntry(String key, String label) => AnchoredMenuItem(
      label: label,
      leading: ui.sortKey == key
          ? AppFileGlyphIcon(sortArrow, size: 15, color: scheme.primary)
          : null,
      onSelected: () => unawaited(_sortBy(active, ui, key)),
    );
    return AnchoredMenuButton(
      tooltip: l10n.t('fm_view_options'),
      menuWidth: 220,
      entries: [
        sortEntry('name', l10n.t('fm_col_name')),
        sortEntry('size', l10n.t('fm_col_size')),
        sortEntry('modified', l10n.t('fm_col_modified')),
        const AnchoredMenuDivider(),
        AnchoredMenuItem(
          label: l10n.t('fm_show_hidden'),
          checked: ui.showHidden,
          leading: check(ui.showHidden),
          onSelected: () => unawaited(_handleViewAction('hidden', active)),
        ),
        const AnchoredMenuDivider(),
        AnchoredMenuItem(
          label: l10n.t('fm_view_list'),
          checked: list,
          leading: check(list),
          onSelected: () => unawaited(_handleViewAction('view_list', active)),
        ),
        AnchoredMenuItem(
          label: l10n.t('fm_view_grid'),
          checked: grid,
          leading: check(grid),
          onSelected: () => unawaited(_handleViewAction('view_grid', active)),
        ),
        AnchoredMenuItem(
          label: l10n.t('fm_view_details'),
          checked: details,
          leading: check(details),
          onSelected: () =>
              unawaited(_handleViewAction('view_details', active)),
        ),
        const AnchoredMenuDivider(),
        AnchoredMenuItem(
          label: l10n.t('fm_layout_single'),
          checked: single,
          leading: check(single),
          onSelected: () =>
              unawaited(_handleViewAction('layout_single', active)),
        ),
        AnchoredMenuItem(
          label: l10n.t('fm_layout_dual'),
          checked: !single,
          leading: check(!single),
          onSelected: () => unawaited(_handleViewAction('layout_dual', active)),
        ),
      ],
      child: SizedBox(
        width: AppSizes.toolbarButton,
        height: AppSizes.toolbarButton,
        child: Center(
          child: AppFileGlyphIcon(
            AppFileGlyph.sliders,
            size: AppSizes.iconLarge,
          ),
        ),
      ),
    );
  }
}
