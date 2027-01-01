part of 'text_editor_dialog.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Editor body and status bar layout builders.
extension _TextEditorLayout on _TextEditorDocumentState {
  Widget _buildEditorArea(
    BuildContext context,
    AppController controller,
    ColorScheme scheme,
  ) {
    final fontSize = controller.prefs.editorFontSize.clamp(8.0, 32.0);
    final lineHeight = fontSize * 1.4;
    final wrap = controller.prefs.editorWordWrap;
    final touchSelection =
        NativePlatform.instance.isAndroid ||
        controller.prefs.inputMode == 'touch';
    final selectionControls = touchSelection
        ? appTouchTextSelectionControls
        : null;
    _wrapEnabled = wrap;
    final textStyle = TextStyle(
      fontFamily: 'RsTerminalMono',
      fontFamilyFallback: appFontFamilyFallback,
      fontSize: fontSize,
      height: 1.4,
      color: scheme.onSurface,
    );
    final strutStyle = StrutStyle(
      fontFamily: 'RsTerminalMono',
      fontFamilyFallback: appFontFamilyFallback,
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
        final numberedLineCount = editorNumberedLineCount(
          lineCount: lineCount,
          hasNextPage: _pageIndex + 1 < _pageCount,
          endsWithNewline: _fullTextEndsWithNewline,
        );
        final maxLineNumber = math.max(lineCount, _totalLines);
        final gutterWidth =
            ((maxLineNumber.toString().length * fontSize * 0.62) + 18).clamp(
              38.0,
              78.0,
            );
        const verticalPadding = _TextEditorDocumentState._editorVerticalPadding;
        const horizontalPadding = 10.0 + 16.0;
        final charWidth = fontSize * 0.605;
        final desiredWidth = _maxLineColumns * charWidth + 56;
        final availableWidth = math.max(
          0.0,
          constraints.maxWidth - gutterWidth,
        );
        final effectiveWrap = wrap;
        late final double editorWidth;
        var visualLines = lineCount;
        List<double>? lineTops;
        if (effectiveWrap) {
          editorWidth = math.max(1.0, availableWidth);
          final textWidth = math.max(1.0, editorWidth - horizontalPadding);
          final metrics = _computeWrapMetrics(
            _fullText,
            textWidth,
            fontSize,
            textStyle,
            strutStyle,
            lineHeight,
          );
          lineTops = metrics.lineTops;
          visualLines = metrics.visualLines;
        } else {
          editorWidth = math.max(availableWidth, desiredWidth);
        }
        _layoutLineHeight = lineHeight;
        _layoutViewportHeight = viewportHeight;
        _layoutWrapEnabled = effectiveWrap;
        _layoutWrapTops = lineTops;
        _layoutVisualLines = visualLines;
        _controller.externalHighlight = false;
        if (!_virtualMode) _scheduleSyntaxWindowUpdate();
        final hasHorizontalOverflow =
            !effectiveWrap && desiredWidth > availableWidth + 0.5;
        final contentHeight = visualLines * lineHeight + verticalPadding * 2;
        final hasVerticalOverflow = contentHeight > viewportHeight + 0.5;
        final textFieldDecoration = const InputDecoration(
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
        );
        final hiddenScrollbarTheme = const ScrollbarThemeData(
          thumbVisibility: WidgetStatePropertyAll(false),
          thickness: WidgetStatePropertyAll(0),
          trackVisibility: WidgetStatePropertyAll(false),
          interactive: false,
        );

        if (_virtualMode) {
          final windowStart = _windowStartLine
              .clamp(0, math.max(0, lineCount - 1))
              .toInt();
          final windowEnd = _windowEndLine
              .clamp(windowStart + 1, math.max(windowStart + 1, lineCount))
              .toInt();
          final windowLines = math.max(1, windowEnd - windowStart);
          final double windowTop;
          final double windowHeight;
          if (wrap &&
              lineTops != null &&
              lineTops.length == lineCount &&
              lineTops.isNotEmpty) {
            final top = lineTops[windowStart.clamp(0, lineTops.length - 1)];
            final endTop = windowEnd < lineTops.length
                ? lineTops[windowEnd]
                : visualLines * lineHeight;
            windowTop = verticalPadding + top;
            windowHeight = math.max(lineHeight, endTop - top);
          } else {
            windowTop = verticalPadding + windowStart * lineHeight;
            windowHeight = windowLines * lineHeight;
          }
          final virtualField = TextField(
            controller: _controller,
            undoController: _undoHistory,
            focusNode: _editorFocus,
            scrollPhysics: const NeverScrollableScrollPhysics(),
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
            selectionControls: selectionControls,
            cursorColor: scheme.primary,
            cursorWidth: 1.5,
            style: textStyle,
            strutStyle: strutStyle,
            decoration: textFieldDecoration,
          );
          final virtualViewport = SizedBox(
            width: editorWidth,
            height: viewportHeight,
            child: SingleChildScrollView(
              controller: _virtualVerticalScroll,
              child: SizedBox(
                width: editorWidth,
                height: math.max(contentHeight, viewportHeight),
                child: Stack(
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      top: windowTop,
                      height: windowHeight,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 0, 16, 0),
                        child: ScrollbarTheme(
                          data: hiddenScrollbarTheme,
                          child: virtualField,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          return ClipRect(
            child: Scrollbar(
              key: const ValueKey('editor-virtual-vertical-scrollbar'),
              controller: _virtualVerticalScroll,
              thumbVisibility: hasVerticalOverflow,
              interactive: true,
              // The virtual TextField has its own nested vertical Scrollable.
              // Only accept notifications from the outer vertical viewport
              // (which bubbles through the horizontal viewport, depth 1) so its
              // zero/short scroll extent cannot resize the scrollbar thumb.
              notificationPredicate: (notification) =>
                  notification.metrics.axis == Axis.vertical &&
                  notification.depth == 1,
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
                    scrollController: _virtualVerticalScroll,
                    scheme: scheme,
                    lineTops: wrap ? lineTops : null,
                    startLine: _pageStartLine,
                    numberedLineCount: numberedLineCount,
                  ),
                  Expanded(
                    child: Scrollbar(
                      controller: _virtualHorizontalScroll,
                      thumbVisibility: hasHorizontalOverflow,
                      child: SingleChildScrollView(
                        controller: _virtualHorizontalScroll,
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.zero,
                        child: virtualViewport,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        final textField = TextField(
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
          selectionControls: selectionControls,
          cursorColor: scheme.primary,
          cursorWidth: 1.5,
          style: textStyle,
          strutStyle: strutStyle,
          decoration: textFieldDecoration,
        );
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
            // EditableText always enables its internal vertical scrollbar for
            // multiline fields; when lines do not wrap that bar sits at the far
            // right edge of the wide content instead of the viewport. Hide it
            // and show the outer viewport scrollbar below instead.
            child: ScrollbarTheme(data: hiddenScrollbarTheme, child: textField),
          ),
        );
        final scrolledEditor = Scrollbar(
          controller: _horizontalScroll,
          thumbVisibility: hasHorizontalOverflow,
          child: SingleChildScrollView(
            controller: _horizontalScroll,
            scrollDirection: Axis.horizontal,
            physics: effectiveWrap
                ? const NeverScrollableScrollPhysics()
                : null,
            padding: EdgeInsets.zero,
            child: editor,
          ),
        );
        return ClipRect(
          child: Scrollbar(
            key: const ValueKey('editor-vertical-scrollbar'),
            controller: _verticalScroll,
            thumbVisibility: hasVerticalOverflow,
            interactive: true,
            // The vertical scrollable lives inside the horizontal one when
            // wrapping is disabled; accept its notifications regardless of
            // nesting depth so the track stays at the viewport edge.
            notificationPredicate: (notification) =>
                notification.metrics.axis == Axis.vertical,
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
                  lineTops: wrap ? lineTops : null,
                  startLine: _pageStartLine,
                  numberedLineCount: numberedLineCount,
                ),
                Expanded(child: scrolledEditor),
              ],
            ),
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
          if (_highlightTruncated) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: l10n.t('text_editor_highlight_truncated_hint'),
              child: Text(
                l10n.t('text_editor_highlight_truncated'),
                style: TextStyle(
                  fontSize: 10,
                  color: scheme.tertiary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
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
                      decoration: BoxDecoration(
                        color: AppColors.of(context).warning,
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
}
