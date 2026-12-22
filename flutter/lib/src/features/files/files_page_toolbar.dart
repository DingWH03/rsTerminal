part of 'files_page.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Toolbar, search field, view menu and selection bar builders.
extension _FilesPageToolbar on _FilesPageState {
  Widget _toolbar(
    BuildContext context,
    FileManagerFrame frame,
    FilePaneData active,
    dynamic l10n,
    double width,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final ui = _paneUi(active.pane);
    final transfer = frame.transfer;
    final activeCount = transfer.tasks
        .where((t) => t.state == 'running' || t.state == 'queued')
        .length;
    final navButtons = <Widget>[
      _ToolbarButton(
        icon: Icon(Icons.arrow_back_rounded, size: AppSizes.toolbarIcon),
        tooltip: l10n.t('fm_history_back'),
        onPressed: _canGoBack(ui) ? () => _goHistory(active, ui, -1) : null,
      ),
      _ToolbarButton(
        icon: Icon(Icons.arrow_forward_rounded, size: AppSizes.toolbarIcon),
        tooltip: l10n.t('fm_history_forward'),
        onPressed: _canGoForward(ui) ? () => _goHistory(active, ui, 1) : null,
      ),
      _ToolbarButton(
        icon: Icon(Icons.arrow_upward_rounded, size: AppSizes.toolbarIcon),
        tooltip: l10n.t('parent_folder'),
        onPressed: () => _navigateUp(active.pane),
      ),
      _ToolbarButton(
        icon: Icon(Icons.refresh_rounded, size: AppSizes.toolbarIcon),
        tooltip: l10n.t('refresh'),
        onPressed: () => _refresh(),
      ),
    ];
    final actionButtons = <Widget>[
      _ToolbarButton(
        icon: Icon(Icons.create_new_folder_rounded, size: AppSizes.toolbarIcon),
        tooltip: l10n.t('fm_create_folder'),
        onPressed: () => _createFolder(),
      ),
      _ToolbarButton(
        icon: Badge(
          isLabelVisible: frame.clipboardCount > 0,
          label: Text('${frame.clipboardCount}'),
          child: const Icon(
            Icons.content_paste_rounded,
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
          child: const Icon(
            Icons.swap_vert_rounded,
            size: AppSizes.toolbarIcon,
          ),
        ),
        tooltip: l10n.t('fm_transfer_tasks'),
        onPressed: () => _showTransferQueue(frame),
      ),
      _viewMenu(context, active, l10n),
    ];
    final searchField = _searchField(context, active, l10n, ui);
    final toolbar = width < 720
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [...navButtons, const Spacer(), ...actionButtons]),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
                child: searchField,
              ),
            ],
          )
        : Row(
            children: [
              ...navButtons,
              ...actionButtons,
              const SizedBox(width: 2),
              Expanded(child: searchField),
            ],
          );
    return Container(
      padding: const EdgeInsets.fromLTRB(2, 2, 2, 2),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: toolbar,
    );
  }

  Widget _searchField(
    BuildContext context,
    FilePaneData pane,
    dynamic l10n,
    _PaneUi ui,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: AppSizes.inputHeight,
      child: TextField(
        key: ValueKey('search-${pane.pane}'),
        controller: ui.search,
        focusNode: ui.searchFocus,
        style: const TextStyle(fontSize: 12),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          isDense: true,
          hintText: l10n.t('fm_search_hint'),
          hintStyle: const TextStyle(fontSize: 11.5),
          prefixIcon: const Icon(Icons.search_rounded, size: 17),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 28,
            minHeight: 30,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 6,
            vertical: 6,
          ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 30,
            minHeight: 30,
          ),
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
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
                _iconTap(
                  Icons.close_rounded,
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
                    onSelected: () =>
                        setState(() => ui.recursive = !ui.recursive),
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
                  width: 30,
                  height: 30,
                  child: Icon(
                    Icons.tune_rounded,
                    size: 17,
                    color: ui.recursive || ui.regex || ui.caseSensitive
                        ? scheme.primary
                        : null,
                  ),
                ),
              ),
            ],
          ),
        ),
        onChanged: (value) => _onSearchChanged(pane, ui, value),
        onSubmitted: (_) => _runSearch(pane, ui),
      ),
    );
  }

  Widget _iconTap(IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.small),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(icon, size: 17),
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
        ? Icons.arrow_upward_rounded
        : Icons.arrow_downward_rounded;
    AnchoredMenuItem sortEntry(String key, String label) => AnchoredMenuItem(
      label: label,
      leading: ui.sortKey == key
          ? Icon(sortArrow, size: 15, color: scheme.primary)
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
          onSelected: () => unawaited(_handleViewAction('hidden', active)),
        ),
        const AnchoredMenuDivider(),
        AnchoredMenuItem(
          label: l10n.t('fm_view_list'),
          checked: list,
          onSelected: () => unawaited(_handleViewAction('view_list', active)),
        ),
        AnchoredMenuItem(
          label: l10n.t('fm_view_grid'),
          checked: grid,
          onSelected: () => unawaited(_handleViewAction('view_grid', active)),
        ),
        AnchoredMenuItem(
          label: l10n.t('fm_view_details'),
          checked: details,
          onSelected: () =>
              unawaited(_handleViewAction('view_details', active)),
        ),
        const AnchoredMenuDivider(),
        AnchoredMenuItem(
          label: l10n.t('fm_layout_single'),
          checked: single,
          onSelected: () =>
              unawaited(_handleViewAction('layout_single', active)),
        ),
        AnchoredMenuItem(
          label: l10n.t('fm_layout_dual'),
          checked: !single,
          onSelected: () => unawaited(_handleViewAction('layout_dual', active)),
        ),
      ],
      child: SizedBox(
        width: AppSizes.toolbarButton,
        height: AppSizes.toolbarButton,
        child: Center(
          child: Icon(Icons.tune_rounded, size: AppSizes.iconLarge),
        ),
      ),
    );
  }

  Widget _selectionBar(
    BuildContext context,
    FilePaneData pane,
    Set<String> selected,
    dynamic l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final single = selected.length == 1 ? selected.first : null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          Text(
            '${selected.length}',
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 6),
          _ToolbarButton(
            icon: Icon(Icons.copy_rounded, size: AppSizes.toolbarIcon),
            tooltip: l10n.t('copy'),
            onPressed: () => _setClipboard(pane.pane, selected, false),
          ),
          _ToolbarButton(
            icon: Icon(Icons.content_cut_rounded, size: AppSizes.toolbarIcon),
            tooltip: l10n.t('cut'),
            onPressed: () => _setClipboard(pane.pane, selected, true),
          ),
          if (single != null)
            _ToolbarButton(
              icon: Icon(
                Icons.drive_file_rename_outline_rounded,
                size: AppSizes.toolbarIcon,
              ),
              tooltip: l10n.t('rename'),
              onPressed: () => _rename(pane.pane, single),
            ),
          _ToolbarButton(
            icon: Icon(
              Icons.delete_outline_rounded,
              size: AppSizes.toolbarIcon,
              color: AppColors.of(context).danger,
            ),
            tooltip: l10n.t('delete'),
            onPressed: () => _delete(pane.pane, selected.toList()),
          ),
          const Spacer(),
          _ToolbarButton(
            icon: Icon(Icons.close_rounded, size: AppSizes.toolbarIcon),
            tooltip: l10n.t('clear_selection'),
            onPressed: () => setState(() => selected.clear()),
          ),
        ],
      ),
    );
  }
}
