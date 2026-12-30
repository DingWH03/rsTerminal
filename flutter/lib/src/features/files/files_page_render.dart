part of 'files_page.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Pane headers, breadcrumbs and file entry list/detail/grid rendering.
extension _FilesPageRender on _FilesPageState {
  Widget _paneView(BuildContext context, FilePaneData pane, dynamic l10n) {
    final ui = _paneUi(pane.pane);
    final selected = _selectedFor(pane.pane);
    final scheme = Theme.of(context).colorScheme;
    final active = pane.pane == _activePane;
    final touch = _touchInput;
    return Listener(
      onPointerDown: (_) {
        _setActivePane(pane.pane);
        if (!ui.editingPath && !ui.searchFocus.hasFocus) {
          _pageFocus.requestFocus();
        }
      },
      child: Container(
        decoration: BoxDecoration(
          // Keep the border width constant (transparent when inactive) so
          // switching focus between left/right panes never changes layout size.
          border: Border.all(
            color: scheme.primary.withValues(alpha: active ? .32 : 0),
          ),
        ),
        child: Column(
          children: [
            _paneHeader(context, pane, ui, l10n),
            if (ui.suggestions.isNotEmpty) _suggestionsView(pane, ui),
            if (pane.error != null)
              Container(
                width: double.infinity,
                color: scheme.errorContainer,
                padding: const EdgeInsets.all(8),
                child: Text(
                  pane.error!,
                  style: TextStyle(
                    color: scheme.onErrorContainer,
                    fontSize: 11.5,
                  ),
                ),
              ),
            const Divider(height: 1),
            Expanded(
              child: _paneBody(context, pane, ui, selected, l10n, touch),
            ),
            Container(
              height: 23,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              color: scheme.surfaceContainerLow,
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: Text(
                      '${pane.entries.length} · ${pane.cwd}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurfaceVariant,
                        fontFamily: 'RsTerminalMono',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _paneHeader(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
    dynamic l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    if (ui.editingPath) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 3),
        child: TextField(
          controller: ui.path,
          focusNode: ui.pathFocus,
          autofocus: true,
          style: const TextStyle(fontFamily: 'RsTerminalMono', fontSize: 12),
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 7,
            ),
            prefixIcon: const Icon(Icons.folder_outlined, size: 15),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 28,
              minHeight: 28,
            ),
            suffixIcon: _iconTap(Icons.close, l10n.t('cancel'), () {
              setState(() {
                ui.editingPath = false;
                ui.path.text = pane.cwd;
                ui.suggestions = [];
              });
              _pageFocus.requestFocus();
            }),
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
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(3, 4, 4, 3),
      child: Row(
        children: [
          if (pane.pane == 'remote')
            Padding(
              padding: const EdgeInsets.only(right: 5),
              child: Icon(
                Icons.cloud_outlined,
                size: 15,
                color: scheme.primary,
              ),
            ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => ui.editingPath = true),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: _breadcrumbs(context, pane, ui)),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            l10n.t('fm_items', {'count': pane.entries.length}),
            style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  List<Widget> _breadcrumbs(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final cwd = pane.cwd;
    final remote = pane.pane == 'remote';
    final sep = remote
        ? '/'
        : (cwd.contains('\\') && !cwd.contains('/') ? '\\' : '/');
    final parts = <(String, String)>[];
    if (remote) {
      var acc = '';
      for (final part in cwd.split('/').where((p) => p.isNotEmpty)) {
        acc = '$acc/$part';
        parts.add((part, acc));
      }
      if (parts.isEmpty) parts.add(('/', '/'));
    } else if (RegExp(r'^[A-Za-z]:').hasMatch(cwd)) {
      final drive = cwd.substring(0, 2);
      var acc = '$drive$sep';
      parts.add((drive, acc));
      for (final part
          in cwd
              .substring(2)
              .split(RegExp(r'[/\\]'))
              .where((p) => p.isNotEmpty)) {
        acc = acc.endsWith(sep) ? '$acc$part' : '$acc$sep$part';
        parts.add((part, acc));
      }
    } else {
      var acc = '';
      for (final part in cwd.split('/').where((p) => p.isNotEmpty)) {
        acc = '$acc/$part';
        parts.add((part, acc));
      }
      if (parts.isEmpty) parts.add(('/', '/'));
    }
    final children = <Widget>[];
    for (var i = 0; i < parts.length; i++) {
      if (i > 0) {
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Icon(
              Icons.chevron_right,
              size: 14,
              color: scheme.onSurfaceVariant.withValues(alpha: .65),
            ),
          ),
        );
      }
      final part = parts[i];
      children.add(
        InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => unawaited(_navigate(pane.pane, part.$2)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            child: Text(
              part.$1,
              maxLines: 1,
              style: TextStyle(
                fontSize: 11.5,
                fontFamily: 'RsTerminalMono',
                color: i == parts.length - 1
                    ? scheme.onSurface
                    : scheme.onSurfaceVariant,
                fontWeight: i == parts.length - 1
                    ? FontWeight.w600
                    : FontWeight.w400,
              ),
            ),
          ),
        ),
      );
    }
    return children;
  }

  Widget _paneBody(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
    Set<String> selected,
    dynamic l10n,
    bool touch,
  ) {
    if (ui.searchResults != null) {
      return _searchResultsView(pane, ui, selected, l10n, touch);
    }
    if (ui.searching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (pane.loading && pane.entries.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final content = pane.entries.isEmpty
        ? EmptyState(icon: Icons.folder_open, title: l10n.t('empty_folder'))
        : _isGrid(_controller.prefs.fileViewMode)
        ? _entriesGrid(context, pane, ui, selected, l10n, touch)
        : _isDetails(_controller.prefs.fileViewMode)
        ? _entriesDetails(context, pane, ui, selected, l10n, touch)
        : _entriesList(context, pane, ui, selected, l10n, touch);
    return _paneDropRegion(pane, ui, content);
  }

  List<_VisibleRow> _visibleRows(FilePaneData pane, _PaneUi ui) {
    final rows = <_VisibleRow>[];
    void addEntries(List<FileEntryData> entries, String prefix, int depth) {
      for (final e in entries) {
        final rel = prefix.isEmpty ? e.name : '$prefix/${e.name}';
        final expanded = e.isDir && ui.expanded.contains(rel);
        rows.add(
          _VisibleRow.entry(
            entry: e,
            relativePath: rel,
            depth: depth,
            expanded: expanded,
          ),
        );
        if (!expanded) continue;
        if (ui.loadingChildren.contains(rel) && !ui.children.containsKey(rel)) {
          rows.add(_VisibleRow.loading(relativePath: rel, depth: depth + 1));
        } else if (ui.childErrors[rel] != null &&
            !ui.children.containsKey(rel)) {
          rows.add(
            _VisibleRow.error(
              relativePath: rel,
              depth: depth + 1,
              error: ui.childErrors[rel]!,
            ),
          );
        } else {
          final children = ui.children[rel];
          if (children != null) addEntries(children, rel, depth + 1);
        }
      }
    }

    addEntries(pane.entries, '', 0);
    return rows;
  }

  Widget _entriesList(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
    Set<String> selected,
    dynamic l10n,
    bool touch,
  ) {
    final rows = _visibleRows(pane, ui);
    final l10nZh = l10n.isZh == true;
    return ListView.builder(
      physics: _fileScrollPhysics,
      padding: const EdgeInsets.symmetric(vertical: 2),
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        if (row.loading) {
          return KeyedSubtree(
            key: ValueKey('${pane.pane}:list:loading:$index'),
            child: FileLoadingRow(depth: row.depth),
          );
        }
        if (row.error != null) {
          return KeyedSubtree(
            key: ValueKey('${pane.pane}:list:error:$index'),
            child: Padding(
              padding: EdgeInsets.only(
                left: 30 + row.depth * 16.0,
                top: 4,
                bottom: 4,
              ),
              child: Text(
                '${l10n.t('fm_children_load_failed')}: ${row.error}',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          );
        }
        final e = row.entry!;
        final rel = row.relativePath;
        final isSelected = selected.contains(rel);
        final tile = FileEntryTile(
          name: e.name,
          isDir: e.isDir,
          isSymlink: e.isSymlink,
          modifiedLabel: formatFileTime(e.modified, l10nZh),
          modifiedTooltip: formatFileFullTime(e.modified),
          sizeLabel: _metaRight(l10n, ui, rel, e),
          permissions: e.permissions,
          ownerGroup: formatOwnerGroup(e.owner, e.group),
          depth: row.depth,
          expanded: row.expanded,
          showChevron: e.isDir,
          loadingChildren: ui.loadingChildren.contains(rel),
          selected: isSelected,
          dropHover: _dropHover.containsKey('${pane.pane}|$rel'),
          dragging: _isDraggingSelected(pane.pane, rel, selected),
          onTap: () => _tapEntry(
            pane,
            rel,
            e.isDir,
            selected,
            rows,
            onDoubleTap: touch ? null : () => _openEntry(pane, rel, e.isDir),
          ),
          onLongPress: touch
              ? () => _showEntryMenu(pane, rel, e.isDir, e.name, selected, null)
              : () {},
          onSecondaryTapDown: touch
              ? null
              : (details) => _showEntryMenu(
                  pane,
                  rel,
                  e.isDir,
                  e.name,
                  selected,
                  details.globalPosition,
                ),
          onToggleExpand: e.isDir ? () => _toggleFolder(pane, rel) : null,
        );
        final draggable = _wrapDraggable(tile, pane, _dragNames(rel, selected));
        return KeyedSubtree(
          key: ValueKey('${pane.pane}:list:$rel'),
          child: e.isDir
              ? _folderDropRegion(
                  pane,
                  ui,
                  rel,
                  _folderRowWithDropHighlight(tile, pane, rel, ui),
                )
              : draggable,
        );
      },
    );
  }

  Widget _folderRowWithDropHighlight(
    Widget tile,
    FilePaneData pane,
    String rel,
    _PaneUi ui,
  ) {
    // FileEntryTile already renders drop hover through its property; this
    // wrapper keeps the drop target lifecycle simple.
    return tile;
  }

  Widget _entriesDetails(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
    Set<String> selected,
    dynamic l10n,
    bool touch,
  ) {
    final rows = _visibleRows(pane, ui);
    final l10nZh = l10n.isZh == true;
    final scheme = Theme.of(context).colorScheme;
    final showPermissions = pane.entries.any(
      (e) => e.permissions != null && e.permissions!.isNotEmpty,
    );
    Widget headerCell(
      String label,
      String key, {
      required Alignment alignment,
    }) {
      final active = ui.sortKey == key;
      final arrow = ui.sortAsc ? Icons.arrow_upward : Icons.arrow_downward;
      return InkWell(
        onTap: () => unawaited(_sortBy(pane, ui, key)),
        child: Align(
          alignment: alignment,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (active) ...[
                Icon(arrow, size: 12, color: scheme.primary),
                const SizedBox(width: 2),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  color: active ? scheme.primary : scheme.onSurfaceVariant,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Container(
          height: 26,
          padding: const EdgeInsets.only(left: 2, right: 6),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
          ),
          child: Row(
            children: [
              const SizedBox(width: 15),
              const SizedBox(width: 16),
              const SizedBox(width: 5),
              Expanded(
                child: headerCell(
                  l10n.t('fm_col_name'),
                  'name',
                  alignment: Alignment.centerLeft,
                ),
              ),
              if (showPermissions) ...[
                const SizedBox(width: 8),
                SizedBox(
                  width: 140,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      l10n.t('fm_col_permissions_owner'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              SizedBox(
                width: 108,
                child: headerCell(
                  l10n.t('fm_col_modified'),
                  'modified',
                  alignment: Alignment.centerRight,
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 64,
                child: headerCell(
                  l10n.t('fm_col_size'),
                  'size',
                  alignment: Alignment.centerRight,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            physics: _fileScrollPhysics,
            padding: const EdgeInsets.symmetric(vertical: 2),
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              if (row.loading) {
                return KeyedSubtree(
                  key: ValueKey('${pane.pane}:details:loading:$index'),
                  child: FileLoadingRow(depth: row.depth),
                );
              }
              if (row.error != null) {
                return KeyedSubtree(
                  key: ValueKey('${pane.pane}:details:error:$index'),
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: 30 + row.depth * 16.0,
                      top: 4,
                      bottom: 4,
                    ),
                    child: Text(
                      '${l10n.t('fm_children_load_failed')}: ${row.error}',
                      style: TextStyle(fontSize: 11, color: scheme.error),
                    ),
                  ),
                );
              }
              final e = row.entry!;
              final rel = row.relativePath;
              final isSelected = selected.contains(rel);
              final rowWidget = FileDetailRow(
                name: e.name,
                isDir: e.isDir,
                isSymlink: e.isSymlink,
                modifiedLabel: formatFileTime(e.modified, l10nZh),
                modifiedTooltip: formatFileFullTime(e.modified),
                sizeLabel: _metaRight(l10n, ui, rel, e),
                permissions: showPermissions ? (e.permissions ?? '—') : null,
                ownerGroup: showPermissions
                    ? formatOwnerGroup(e.owner, e.group)
                    : null,
                depth: row.depth,
                expanded: row.expanded,
                loadingChildren: ui.loadingChildren.contains(rel),
                selected: isSelected,
                dropHover: _dropHover.containsKey('${pane.pane}|$rel'),
                onTap: () => _tapEntry(
                  pane,
                  rel,
                  e.isDir,
                  selected,
                  rows,
                  onDoubleTap: touch
                      ? null
                      : () => _openEntry(pane, rel, e.isDir),
                ),
                onLongPress: touch
                    ? () => _showEntryMenu(
                        pane,
                        rel,
                        e.isDir,
                        e.name,
                        selected,
                        null,
                      )
                    : () {},
                onSecondaryTapDown: touch
                    ? null
                    : (details) => _showEntryMenu(
                        pane,
                        rel,
                        e.isDir,
                        e.name,
                        selected,
                        details.globalPosition,
                      ),
                onToggleExpand: e.isDir ? () => _toggleFolder(pane, rel) : null,
              );
              final draggable = _wrapDraggable(
                rowWidget,
                pane,
                _dragNames(rel, selected),
              );
              return KeyedSubtree(
                key: ValueKey('${pane.pane}:details:$rel'),
                child: e.isDir
                    ? _folderDropRegion(pane, ui, rel, draggable)
                    : draggable,
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _entriesGrid(
    BuildContext context,
    FilePaneData pane,
    _PaneUi ui,
    Set<String> selected,
    dynamic l10n,
    bool touch,
  ) {
    final l10nZh = l10n.isZh == true;
    final entries = pane.entries;
    final (maxExtent, mainExtent) = switch (_tileLevel.clamp(0, 2)) {
      0 => (112.0, 90.0),
      2 => (190.0, 146.0),
      _ => (144.0, 112.0),
    };
    final rows = [
      for (final entry in entries)
        _VisibleRow.entry(
          entry: entry,
          relativePath: entry.name,
          depth: 0,
          expanded: false,
        ),
    ];
    return GridView.builder(
      physics: _fileScrollPhysics,
      padding: const EdgeInsets.all(6),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: maxExtent,
        mainAxisExtent: mainExtent,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final e = entries[index];
        final rel = e.name;
        final isSelected = selected.contains(rel);
        final children = e.isDir ? ui.children[rel] : null;
        final preview =
            children?.map((c) => c.name).toList(growable: false) ??
            ui.previewNames[rel];
        if (e.isDir && children == null && preview == null) {
          _queueGridPreview(pane, ui, rel);
        }
        final tile = FileGridTile(
          name: e.name,
          isDir: e.isDir,
          isSymlink: e.isSymlink,
          modifiedLabel: formatFileTime(e.modified, l10nZh),
          modifiedTooltip: formatFileFullTime(e.modified),
          sizeLabel: _metaRight(l10n, ui, rel, e),
          childrenPreview: preview ?? const [],
          selected: isSelected,
          dropHover: _dropHover.containsKey('${pane.pane}|$rel'),
          dragging: _isDraggingSelected(pane.pane, rel, selected),
          onTap: () => _tapEntry(
            pane,
            rel,
            e.isDir,
            selected,
            rows,
            onDoubleTap: touch ? null : () => _openEntry(pane, rel, e.isDir),
          ),
          onLongPress: touch
              ? () => _showEntryMenu(pane, rel, e.isDir, e.name, selected, null)
              : () {},
          onSecondaryTapDown: touch
              ? null
              : (details) => _showEntryMenu(
                  pane,
                  rel,
                  e.isDir,
                  e.name,
                  selected,
                  details.globalPosition,
                ),
        );
        final draggable = _wrapDraggable(tile, pane, _dragNames(rel, selected));
        return KeyedSubtree(
          key: ValueKey('${pane.pane}:grid:$rel'),
          child: e.isDir
              ? _folderDropRegion(pane, ui, rel, draggable)
              : draggable,
        );
      },
    );
  }

  Widget _searchResultsView(
    FilePaneData pane,
    _PaneUi ui,
    Set<String> selected,
    dynamic l10n,
    bool touch,
  ) {
    final results = ui.searchResults ?? const <FileSearchResultData>[];
    final scheme = Theme.of(context).colorScheme;
    final l10nZh = l10n.isZh == true;
    final rows = [
      for (final res in results)
        _VisibleRow.entry(
          entry: FileEntryData(
            name: res.name,
            isDir: res.isDir,
            isSymlink: false,
            size: res.size,
            modified: res.modified,
          ),
          relativePath: res.relativePath,
          depth: 0,
          expanded: false,
        ),
    ];
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          color: scheme.secondaryContainer.withValues(alpha: .35),
          child: Row(
            children: [
              Text(
                l10n.t('fm_search_results', {'count': results.length}),
                style: const TextStyle(fontSize: 11.5),
              ),
              const Spacer(),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 26),
                ),
                onPressed: () => _clearSearch(pane, ui),
                child: Text(l10n.t('fm_search_clear')),
              ),
            ],
          ),
        ),
        Expanded(
          child: results.isEmpty
              ? EmptyState(
                  dense: true,
                  icon: Icons.search_off,
                  title: l10n.t('fm_search_no_results'),
                )
              : ListView.builder(
                  physics: _fileScrollPhysics,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  itemCount: results.length,
                  itemBuilder: (context, index) {
                    final r = results[index];
                    final rel = r.relativePath;
                    final isSelected = selected.contains(rel);
                    final tile = FileEntryTile(
                      name: r.name,
                      isDir: r.isDir,
                      modifiedLabel: formatFileTime(r.modified, l10nZh),
                      modifiedTooltip: formatFileFullTime(r.modified),
                      sizeLabel: r.isDir ? '—' : formatBytes(r.size),
                      pathHint: _relativeParent(rel),
                      selected: isSelected,
                      onTap: () => _tapEntry(
                        pane,
                        rel,
                        r.isDir,
                        selected,
                        rows,
                        onDoubleTap: touch
                            ? null
                            : () => _revealSearchResult(pane, ui, r),
                      ),
                      onLongPress: touch
                          ? () => _showEntryMenu(
                              pane,
                              rel,
                              r.isDir,
                              r.name,
                              selected,
                              null,
                            )
                          : () {},
                      onSecondaryTapDown: touch
                          ? null
                          : (details) => _showEntryMenu(
                              pane,
                              rel,
                              r.isDir,
                              r.name,
                              selected,
                              details.globalPosition,
                            ),
                    );
                    return KeyedSubtree(
                      key: ValueKey('${pane.pane}:search:$rel'),
                      child: _wrapDraggable(
                        tile,
                        pane,
                        _dragNames(rel, selected),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _resetPreviews(_PaneUi ui) {
    ui.previewEpoch++;
    ui.previewTimer?.cancel();
    ui.previewTimer = null;
    ui.previewFlushScheduled = false;
    ui.pendingPreview.clear();
    ui.previewRequested.clear();
    ui.previewNames.clear();
    ui.previewCounts.clear();
  }

  void _queueGridPreview(FilePaneData pane, _PaneUi ui, String rel) {
    if (!mounted) return;
    if (ui.children.containsKey(rel) ||
        ui.loadingChildren.contains(rel) ||
        ui.previewRequested.contains(rel) ||
        ui.pendingPreview.contains(rel) ||
        ui.childErrors.containsKey(rel)) {
      return;
    }
    final budget = directoryPreviewBudget(pane.pane);
    if (ui.previewRequested.length + ui.pendingPreview.length >= budget) return;
    ui.pendingPreview.add(rel);
    if (pane.pane == 'remote') {
      ui.previewTimer ??= Timer(remoteDirectoryPreviewDelay, () {
        ui.previewTimer = null;
        if (mounted) unawaited(_flushGridPreviews(pane, ui));
      });
    } else if (!ui.previewFlushScheduled) {
      ui.previewFlushScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ui.previewFlushScheduled = false;
        if (mounted) unawaited(_flushGridPreviews(pane, ui));
      });
    }
  }

  Future<void> _flushGridPreviews(FilePaneData pane, _PaneUi ui) async {
    if (!mounted || ui.pendingPreview.isEmpty) return;
    final budget = directoryPreviewBudget(pane.pane);
    final remainingBudget = budget - ui.previewRequested.length;
    if (remainingBudget <= 0) {
      ui.pendingPreview.clear();
      return;
    }
    final batch = ui.pendingPreview
        .take(remainingBudget)
        .toList(growable: false);
    ui.pendingPreview.removeAll(batch);
    ui.previewRequested.addAll(batch);
    final epoch = ui.previewEpoch;
    final paths = batch
        .map((rel) => _joinPath(pane.cwd, rel))
        .toList(growable: false);
    try {
      final previews = await _controller.bridge.filesPreviewChildren(
        widget.sessionId,
        pane.pane,
        paths,
        limit: directoryPreviewEntryLimit,
      );
      if (!mounted || ui.previewEpoch != epoch) return;
      setState(() {
        for (var i = 0; i < batch.length && i < previews.length; i++) {
          final preview = previews[i];
          final rel = batch[i];
          if (preview.error != null) {
            ui.childErrors[rel] = preview.error!;
          } else {
            ui.previewNames[rel] = preview.names;
            ui.previewCounts[rel] = preview.total;
            ui.childErrors.remove(rel);
          }
        }
      });
    } catch (e) {
      if (!mounted || ui.previewEpoch != epoch) return;
      setState(() {
        for (final rel in batch) {
          ui.childErrors[rel] = '$e';
        }
      });
    }
  }

  String _metaRight(dynamic l10n, _PaneUi ui, String rel, FileEntryData e) {
    if (!e.isDir) return formatBytes(e.size);
    final children = ui.children[rel];
    if (children != null) {
      return l10n.t('fm_items', {'count': children.length});
    }
    final previewCount = ui.previewCounts[rel];
    if (previewCount != null) {
      return l10n.t('fm_items', {'count': previewCount});
    }
    return '—';
  }
}
