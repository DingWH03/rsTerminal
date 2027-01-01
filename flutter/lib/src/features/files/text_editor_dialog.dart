import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_tokens.dart';
import '../../app/l10n.dart';
import '../../app/platform_services.dart';
import '../../app/theme.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart' show formatBytes;
import '../../shared/app_toast.dart';
import '../../shared/text_selection_controls.dart';
import 'editor_search_utils.dart';
import 'editor_page_metrics.dart';
import 'editor_virtual_text.dart';
import 'editor_state.dart';
import 'editor_wrap_metrics.dart';
import 'syntax/highlighting_text_controller.dart';
import 'syntax/syntax_highlighter.dart';

part 'text_editor_search.dart';
part 'text_editor_search_sidebar.dart';
part 'text_editor_actions.dart';
part 'text_editor_layout.dart';
part 'text_editor_line_numbers.dart';
part 'text_editor_virtual.dart';
part 'text_editor_highlight.dart';

class TextEditorDocument extends StatefulWidget {
  const TextEditorDocument({
    super.key,
    required this.sessionId,
    required this.handle,
    required this.onClosed,
  });

  final String sessionId;
  final EditorDocumentHandle handle;
  final VoidCallback onClosed;

  @override
  State<TextEditorDocument> createState() => _TextEditorDocumentState();
}

class _TextEditorDocumentState extends State<TextEditorDocument> {
  late final HighlightingTextEditingController _controller;
  late final TextEditingController _searchController;
  late final FocusNode _editorFocus;
  late final FocusNode _searchFocus;
  late final FocusNode _pageFocus;
  late final ScrollController _verticalScroll;
  late final ScrollController _horizontalScroll;
  late final ScrollController _virtualVerticalScroll;
  late final ScrollController _virtualHorizontalScroll;
  late final UndoHistoryController _undoHistory;
  late final TextEditingController _pageInputController;
  late final TextEditingController _searchPageController;
  late final FocusNode _searchPageFocus;
  late String _syncedPageText;
  late BigInt _size;
  late String _modified;
  int _pageIndex = 0;
  late int _pageCount;
  bool _saving = false;
  bool _loadingPage = false;
  bool _closeDialogOpen = false;
  bool _searching = false;
  bool _searchAll = false;
  bool _searchWholeWord = false;
  bool _searchCaseSensitive = false;
  bool _searchRegex = false;
  bool _advancedSearchOpen = false;
  bool _searchActive = false;
  static const int _searchPageSize = 100;
  static const int _virtualHighlightThreshold = 64 * 1024;
  static const double _editorVerticalPadding = 8.0;
  List<TextSearchMatchData> _matches = const [];
  int _matchIndex = -1;
  int _searchTotal = 0;
  int _searchOffset = 0;
  double? _searchSidebarWidth;
  String? _error;
  String _metricsSource = '';
  final EditorPageMetrics _pageMetrics = EditorPageMetrics();
  int get _lineCount => _pageMetrics.lineCount;
  int get _maxLineColumns => _pageMetrics.maxColumns;
  List<int> get _lineStarts => _pageMetrics.lineStarts;
  List<int> _pageNewlines = const [];
  int _pageStartLine = 0;
  int _totalLines = 1;
  bool _pageLayoutLoaded = false;
  int _layoutVisualLines = 1;
  bool _wrapEnabled = false;
  final EditorWrapMetrics _wrapMetrics = EditorWrapMetrics();
  TextStyle? _wrapTextStyle;
  StrutStyle? _wrapStrutStyle;
  double _layoutLineHeight = 14;
  double _layoutViewportHeight = 600;
  bool _layoutWrapEnabled = false;
  List<double>? _layoutWrapTops;
  bool _syntaxSyncScheduled = false;
  bool _virtualMode = false;
  bool _virtualModeInitialized = false;
  bool _suppressTextSync = false;
  TextEditingValue? _lastObservedValue;
  TextSelection? _virtualSelectionOverride;
  final EditorVirtualText _virtualText = EditorVirtualText();
  String _windowText = '';
  int _windowStartLine = 0;
  int _windowEndLine = 0;
  int _windowStartOffset = 0;
  bool _highlightSyncScheduled = false;
  int _lastCursorExtent = -1;
  String? _cursorTextRef;
  int _cursorVirtualVersion = -1;
  List<TextHighlightSpanData> _highlightSpans = const [];
  BigInt? _highlightRevision;
  bool _highlightComplete = false;
  bool _highlightTruncated = false;
  bool _highlightRequestInFlight = false;
  bool _highlightRequestQueued = false;
  int _highlightPollFailures = 0;
  bool _highlightInitialized = false;
  int _highlightEpoch = 0;
  Timer? _highlightRequestTimer;
  Timer? _highlightPollTimer;
  Timer? _highlightSyncTimer;
  Timer? _searchHighlightSyncTimer;
  final List<({int start, int end, String replacement})> _pendingPageEdits = [];
  Future<bool>? _pageSyncFuture;
  bool _pageHasUnsyncedEdits = false;
  bool _pageSyncUnknown = false;
  BigInt _pageRevision = BigInt.one;
  int _searchHighlightRequest = 0;
  String? _searchHighlightBaseKey;
  String? _searchHighlightTextRef;
  String? _searchHighlightRequestedKey;
  String? _searchHighlightRequestedTextRef;
  List<(int, int)> _searchHighlightRanges = const [];

  ValueNotifier<bool> get _dirtyNotifier => widget.handle.dirty;
  FileOpenData get _data => widget.handle.data;
  bool get _dirty => _dirtyNotifier.value;

  @override
  void initState() {
    super.initState();
    _controller = HighlightingTextEditingController(
      text: _data.content,
      fileName: _data.name,
    );
    _controller.selection = const TextSelection.collapsed(offset: 0);
    _lastObservedValue = _controller.value;
    _searchController = TextEditingController();
    _pageInputController = TextEditingController();
    _searchPageController = TextEditingController();
    _searchPageFocus = FocusNode(debugLabel: 'text-editor-search-page');
    _editorFocus = FocusNode(debugLabel: 'text-editor');
    _searchFocus = FocusNode(debugLabel: 'text-editor-search');
    _pageFocus = FocusNode(debugLabel: 'text-editor-page');
    _verticalScroll = ScrollController();
    _horizontalScroll = ScrollController();
    _virtualVerticalScroll = ScrollController();
    _virtualHorizontalScroll = ScrollController();
    _undoHistory = UndoHistoryController();
    _verticalScroll.addListener(_onEditorScroll);
    _virtualVerticalScroll.addListener(_onEditorScroll);
    _pageFocus.addListener(_onPageFocusChanged);
    _syncedPageText = _data.content;
    _virtualText.setText(_data.content);
    _size = _data.size;
    _modified = _data.modified;
    _pageRevision = _data.pageRevision > BigInt.zero
        ? _data.pageRevision
        : BigInt.one;
    _pageCount = _data.pageCount <= 0 ? 1 : _data.pageCount;
    _syncPageInput();
    _syncSearchPageInput();
    _pageMetrics.reset(_data.content);
    _metricsSource = _data.content;
    _pageNewlines = [math.max(0, _lineCount - 1)];
    _totalLines = _lineCount;
    _updateSyntaxWindow(scrollOffset: 0);
    _controller.addListener(_onTextChanged);
    _updateCursorInfo(_data.content);
    widget.handle.requestClose = _requestClose;
    widget.handle.reloadFromDisk = _reloadFromDisk;
    widget.handle.save = _save;
    widget.handle.flushForClose = () async {
      await _flushCurrentPage();
    };
    widget.handle.undo = _undoHistory.undo;
    widget.handle.redo = _undoHistory.redo;
    widget.handle.cut = _cut;
    widget.handle.copy = _copy;
    widget.handle.paste = _paste;
    widget.handle.selectAll = _selectAll;
    widget.handle.focusEditor = _focusEditor;
    widget.handle.focusSearch = _focusSearch;
    widget.handle.findNext = _findNext;
    widget.handle.findPrev = _findPrev;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    _controller.setSyntaxPalettes(
      light: app.syntaxPaletteLight,
      dark: app.syntaxPaletteDark,
    );
    _syncVirtualModeForWrap(app.prefs.editorWordWrap, notify: false);
    if (!_highlightInitialized) {
      _highlightInitialized = true;
      _scheduleHighlightRequest(delay: Duration.zero);
      unawaited(_refreshPageLayout());
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _searchController.dispose();
    _pageInputController.dispose();
    _searchPageController.dispose();
    _editorFocus.dispose();
    _searchFocus.dispose();
    _pageFocus.dispose();
    _searchPageFocus.dispose();
    _highlightRequestTimer?.cancel();
    _highlightPollTimer?.cancel();
    _highlightSyncTimer?.cancel();
    _searchHighlightSyncTimer?.cancel();
    _verticalScroll.removeListener(_onEditorScroll);
    _virtualVerticalScroll.removeListener(_onEditorScroll);
    _verticalScroll.dispose();
    _horizontalScroll.dispose();
    _virtualVerticalScroll.dispose();
    _virtualHorizontalScroll.dispose();
    _undoHistory.dispose();
    widget.handle.requestClose = null;
    widget.handle.reloadFromDisk = null;
    widget.handle.save = null;
    widget.handle.undo = null;
    widget.handle.redo = null;
    widget.handle.cut = null;
    widget.handle.copy = null;
    widget.handle.paste = null;
    widget.handle.selectAll = null;
    widget.handle.focusEditor = null;
    widget.handle.focusSearch = null;
    widget.handle.findNext = null;
    widget.handle.findPrev = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final showSearch = controller.prefs.editorShowSearch;
    _scheduleSearchHighlightSync();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_loadingPage) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final maxWidth = math.max(
                180.0,
                math.min(600.0, constraints.maxWidth * 0.62),
              );
              final width =
                  (_searchSidebarWidth ?? controller.prefs.editorSearchWidth)
                      .clamp(180.0, maxWidth);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _buildEditorArea(context, controller, scheme),
                  ),
                  if (showSearch) ...[
                    MouseRegion(
                      cursor: SystemMouseCursors.resizeColumn,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragStart: (_) {
                          _searchSidebarWidth = width;
                        },
                        onHorizontalDragUpdate: (details) {
                          final delta = details.primaryDelta ?? 0;
                          final next = ((_searchSidebarWidth ?? width) - delta)
                              .clamp(180.0, maxWidth);
                          setState(() => _searchSidebarWidth = next);
                        },
                        onHorizontalDragEnd: (_) {
                          final next = _searchSidebarWidth ?? width;
                          unawaited(controller.setEditorSearchWidth(next));
                        },
                        child: SizedBox(
                          width: 5,
                          child: Center(
                            child: Container(
                              width: 1,
                              color: scheme.outlineVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _buildSearchSidebar(context, controller, l10n),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
        _buildStatusBar(context, controller, l10n, scheme),
      ],
    );
  }
}
