import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/app/app.dart';
import 'package:rsterm/src/app/bridge.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/features/files/editor_state.dart';
import 'package:rsterm/src/features/files/syntax/highlighting_text_controller.dart';
import 'package:rsterm/src/features/files/text_editor_dialog.dart';
import 'package:rsterm/src/rust/api/types.dart';
import 'package:rsterm/src/shared/text_selection_controls.dart';

import 'test_support.dart';

class _EditorBridge extends Bridge {
  _EditorBridge(
    this._source, {
    this.pageContents = const [],
    this.pageNewlines = const [],
    int initialRevision = 1,
  }) : _revision = initialRevision;

  final String _source;
  final List<String> pageContents;
  final List<int> pageNewlines;
  String? updatedPage;
  int _revision;
  BigInt? lastExpectedRevision;
  int applyEditCalls = 0;
  int maxApplyReplacementLength = 0;
  int searchHighlightCalls = 0;
  bool failApplyEdits = false;
  FileSaveResultData? saved;
  final List<PrefsData> savedPrefs = [];

  Future<TextEditApplyResultData> _applyOperations(
    List<TextEditOperationData> edits, {
    BigInt? expectedRevision,
  }) async {
    applyEditCalls++;
    lastExpectedRevision = expectedRevision;
    if (failApplyEdits) {
      return TextEditApplyResultData(
        ok: false,
        revision: BigInt.from(_revision),
        lineCount: 0,
        newlines: 0,
        maxColumns: 0,
        error: 'simulated sync failure',
      );
    }
    if (expectedRevision != null &&
        expectedRevision != BigInt.from(_revision)) {
      return TextEditApplyResultData(
        ok: false,
        revision: BigInt.from(_revision),
        lineCount: 0,
        newlines: 0,
        maxColumns: 0,
        error: 'edit conflict: page revision changed',
      );
    }
    var current = updatedPage ?? _source;
    for (final edit in edits) {
      if (edit.replacement.length > maxApplyReplacementLength) {
        maxApplyReplacementLength = edit.replacement.length;
      }
      final clampedStart = edit.start.clamp(0, current.length);
      final clampedEnd = edit.end.clamp(clampedStart, current.length);
      current = current.replaceRange(
        clampedStart,
        clampedEnd,
        edit.replacement,
      );
    }
    updatedPage = current;
    _revision++;
    final lines = current.split('\n');
    var maxColumns = 0;
    for (final line in lines) {
      var columns = 0;
      for (final unit in line.codeUnits) {
        if (unit == 9) {
          columns += 4 - (columns % 4);
        } else if (unit != 13) {
          columns += unit > 0x7f ? 2 : 1;
        }
      }
      if (columns > maxColumns) maxColumns = columns;
    }
    return TextEditApplyResultData(
      ok: true,
      revision: BigInt.from(_revision),
      lineCount: lines.length,
      newlines: lines.length - 1,
      maxColumns: maxColumns,
      error: null,
    );
  }

  @override
  Future<TextEditApplyResultData> filesTextApplyEdit(
    String id,
    String editId,
    int pageIndex,
    int start,
    int end,
    String replacement, {
    BigInt? expectedRevision,
  }) => _applyOperations([
    TextEditOperationData(start: start, end: end, replacement: replacement),
  ], expectedRevision: expectedRevision);

  @override
  Future<TextEditApplyResultData> filesTextApplyEdits(
    String id,
    String editId,
    int pageIndex,
    List<TextEditOperationData> edits, {
    BigInt? expectedRevision,
  }) => _applyOperations(edits, expectedRevision: expectedRevision);

  @override
  Future<List<TextHighlightSpanData>> filesTextSearchHighlights(
    String id,
    String editId,
    int pageIndex,
    String query, {
    required bool caseSensitive,
    required bool wholeWord,
    required bool useRegex,
    required int rangeStart,
    required int rangeEnd,
    int limit = 4000,
  }) async {
    searchHighlightCalls++;
    if (query.isEmpty) return const [];
    final source = updatedPage ?? _source;
    final pattern = useRegex ? query : RegExp.escape(query);
    final expression = RegExp(
      pattern,
      caseSensitive: caseSensitive,
      unicode: true,
      multiLine: true,
    );
    final spans = <TextHighlightSpanData>[];
    for (final match in expression.allMatches(source)) {
      if (match.end <= rangeStart || match.start >= rangeEnd) continue;
      final start = match.start.clamp(rangeStart, rangeEnd);
      final end = match.end.clamp(start, rangeEnd);
      if (end > start) {
        spans.add(
          TextHighlightSpanData(start: start, end: end, kind: 'search'),
        );
      }
      if (spans.length >= limit) break;
    }
    return spans;
  }

  @override
  Future<List<int>> filesTextLayout(String id, String editId) async =>
      pageNewlines;

  @override
  Future<TextPageData> filesTextPage(
    String id,
    String editId,
    int pageIndex,
  ) async {
    final content = pageIndex < pageContents.length
        ? pageContents[pageIndex]
        : _source;
    return TextPageData(
      index: pageIndex,
      pageCount: pageContents.isEmpty ? 1 : pageContents.length,
      content: content,
      revision: BigInt.from(_revision),
      size: BigInt.from(content.length),
      modified: 'm1',
    );
  }

  @override
  Future<OpResult> savePrefs(PrefsData prefs) async {
    savedPrefs.add(prefs);
    return const OpResult(ok: true);
  }

  @override
  Future<FileSaveResultData> filesTextSave(
    String id,
    String editId, {
    required BigInt expectedSize,
    required String expectedModified,
    bool force = false,
  }) async {
    saved = FileSaveResultData(
      ok: true,
      conflict: false,
      size: BigInt.from(updatedPage?.length ?? 0),
      modified: 'now',
    );
    return saved!;
  }

  @override
  Future<TextHighlightData> filesTextHighlight(
    String id,
    String editId,
    int pageIndex,
    int rangeStart,
    int rangeEnd,
  ) async {
    final source = updatedPage ?? _source;
    final spans = <TextHighlightSpanData>[];
    if (rangeStart < source.length) {
      final end = rangeEnd.clamp(rangeStart, source.length);
      for (final match in RegExp(r'\bline\b').allMatches(source)) {
        if (match.end <= rangeStart) continue;
        if (match.start >= end) break;
        spans.add(
          TextHighlightSpanData(
            start: match.start,
            end: match.end,
            kind: 'keyword',
          ),
        );
        if (spans.length >= 64) break;
      }
    }
    return TextHighlightData(
      pageIndex: pageIndex,
      revision: BigInt.one,
      spans: spans,
      complete: true,
      truncated: false,
    );
  }

  @override
  Future<OpResult> filesTextClose(String id, String editId) async {
    return const OpResult(ok: true);
  }

  @override
  Future<TextSearchResultData> filesTextSearch(
    String id,
    String editId, {
    required String query,
    required bool caseSensitive,
    bool wholeWord = false,
    bool useRegex = false,
    required bool allPages,
    required int pageIndex,
    int offset = 0,
    int limit = 100,
  }) async {
    final source = updatedPage ?? _source;
    final index = source.indexOf(query);
    final matches = index < 0 || offset > 0
        ? const <TextSearchMatchData>[]
        : [
            TextSearchMatchData(
              pageIndex: pageIndex,
              offset: index,
              length: query.length,
              preview: query,
            ),
          ];
    return TextSearchResultData(
      matches: matches,
      total: matches.length,
      offset: offset,
      limit: limit,
      truncated: false,
      error: null,
    );
  }
}

BootstrapData _bootstrap({
  bool editorWordWrap = false,
  bool editorShowSearch = false,
  String inputMode = 'pointer',
}) {
  final profile = newProfile().copyWith(isDefault: true);
  return BootstrapData(
    appVersion: 'test',
    configDir: '/tmp',
    homeDir: '/tmp',
    defaultShell: '/bin/sh',
    capabilities: const AppCapabilities(
      localTerminal: true,
      ssh: true,
      serial: false,
      ble: false,
      platform: 'linux',
    ),
    prefs: PrefsData(
      language: 'en',
      uiTheme: 'dark',
      inputMode: inputMode,
      monitorRemoteFiles: false,
      checkUpdates: true,
      updateCheckPrompted: true,
      textOpenMode: 'internal',
      editorFontSize: 12,
      editorShowSearch: editorShowSearch,
      editorWordWrap: editorWordWrap,
      editorSearchWidth: 246,
      fileViewMode: 'details',
      filePaneLayout: 'dual',
      fileShowHidden: false,
      terminalStatusBar: true,
      terminalAutoHighlight: true,
      terminalConfirmCopy: true,
      terminalConfirmPaste: true,
      fileDragMode: 'copy',
      paneAccentColors: Uint32List(0),
      functionPaneWidth: null,
      configDir: '/tmp',
      shortcuts: [],
    ),
    profiles: [profile],
    connections: const [],
    commands: const [],
    users: const [],
    sshKeys: const [],
    syntaxPaletteDark: testSyntaxPalette(),
    syntaxPaletteLight: testSyntaxPalette(),
    dbEncrypted: false,
  );
}

Future<
  ({
    _EditorBridge bridge,
    EditorDocumentHandle handle,
    AppController controller,
  })
>
_mountEditor(
  WidgetTester tester, {
  required L10n l10n,
  required String content,
  bool wrap = false,
  bool search = false,
  int initialRevision = 1,
  String inputMode = 'pointer',
}) async {
  final bridge = _EditorBridge(content, initialRevision: initialRevision);
  final controller = AppController(
    bridge: bridge,
    bootstrap: _bootstrap(
      editorWordWrap: wrap,
      editorShowSearch: search,
      inputMode: inputMode,
    ),
    l10n: l10n,
    runtimeTicker: false,
  );
  addTearDown(controller.dispose);
  final handle = EditorDocumentHandle(
    FileOpenData(
      kind: 'text',
      sessionId: 's1',
      pane: 'terminal',
      name: 'editable.txt',
      localPath: '/tmp/editable.txt',
      content: content,
      size: BigInt.from(content.length),
      modified: 'm1',
      remote: false,
      openId: '',
      editId: 'edit1',
      pageCount: 1,
      pageSize: 512 * 1024,
      pageRevision: BigInt.from(initialRevision),
    ),
  );
  addTearDown(handle.disposeNotifiers);
  await tester.pumpWidget(
    MaterialApp(
      home: AppScope(
        controller: controller,
        child: Scaffold(
          body: TextEditorDocument(
            sessionId: 's1',
            handle: handle,
            onClosed: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return (bridge: bridge, handle: handle, controller: controller);
}

Future<void> _searchInEditor(WidgetTester tester, String query) async {
  final searchField = find.byWidgetPredicate(
    (widget) =>
        widget is TextField && widget.textInputAction == TextInputAction.search,
  );
  expect(searchField, findsOneWidget);
  await tester.enterText(searchField, query);
  await tester.pump();
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _dragVerticalScrollbar(
  WidgetTester tester, {
  required Key scrollbarKey,
  required ScrollController controller,
  required double dragY,
}) async {
  final position = controller.position;
  final rect = tester.getRect(find.byKey(scrollbarKey));
  final track = rect.height;
  final thumb = math.max(
    18.0,
    track *
        position.viewportDimension /
        (position.maxScrollExtent + position.viewportDimension),
  );
  final fraction = (position.pixels / position.maxScrollExtent).clamp(0.0, 1.0);
  final thumbY = rect.top + thumb / 2 + fraction * (track - thumb);
  final gesture = await tester.startGesture(Offset(rect.right - 4, thumbY));
  await tester.pump();
  await gesture.moveBy(Offset(0, dragY));
  await tester.pump(const Duration(milliseconds: 30));
  await gesture.up();
  await tester.pump(const Duration(milliseconds: 30));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('page boundary trailing newline does not duplicate line number', () {
    expect(
      editorNumberedLineCount(
        lineCount: 6741,
        hasNextPage: true,
        endsWithNewline: true,
      ),
      6740,
    );
    expect(
      editorNumberedLineCount(
        lineCount: 6741,
        hasNextPage: false,
        endsWithNewline: true,
      ),
      6741,
    );
    expect(
      editorNumberedLineCount(
        lineCount: 6740,
        hasNextPage: true,
        endsWithNewline: false,
      ),
      6740,
    );
  });

  late L10n l10n;
  setUpAll(() async {
    l10n = await L10n.load('en');
  });

  testWidgets(
    'large file uses a virtual window for edit, scroll, select-all and save',
    (tester) async {
      final content = List.generate(
        5000,
        (i) => 'line $i ${'x' * 24}',
      ).join('\n');
      expect(content.length, greaterThan(64 * 1024));

      final bridge = _EditorBridge(content);
      final controller = AppController(
        bridge: bridge,
        bootstrap: _bootstrap(),
        l10n: l10n,
        runtimeTicker: false,
      );
      addTearDown(controller.dispose);

      final handle = EditorDocumentHandle(
        FileOpenData(
          kind: 'text',
          sessionId: 's1',
          pane: 'terminal',
          name: 'large.txt',
          localPath: '/tmp/large.txt',
          content: content,
          size: BigInt.from(content.length),
          modified: 'm1',
          remote: false,
          openId: '',
          editId: 'edit1',
          pageCount: 1,
          pageSize: 512 * 1024,
          pageRevision: BigInt.one,
        ),
      );
      addTearDown(handle.disposeNotifiers);

      String? clipboardText;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: AppScope(
            controller: controller,
            child: Scaffold(
              body: TextEditorDocument(
                sessionId: 's1',
                handle: handle,
                onClosed: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final editorFinder = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.maxLines == null,
      );
      expect(editorFinder, findsOneWidget);
      final editorField = tester.widget<TextField>(editorFinder);
      final textController = editorField.controller!;

      expect(textController.text.length, lessThan(content.length));
      expect(textController.text.startsWith('line 0 '), isTrue);
      expect(textController.text.contains('line 4999'), isFalse);
      expect(handle.cursor.value.lineCount, 5000);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump();
      final highlightController =
          textController as HighlightingTextEditingController;
      final rendered = highlightController.buildTextSpan(
        context: tester.element(editorFinder),
        style: const TextStyle(),
        withComposing: false,
      );
      final spans = rendered.children!.cast<TextSpan>().toList();
      expect(
        spans.any(
          (span) =>
              span.text == 'line' &&
              span.style?.color == controller.syntaxPaletteLight.keyword,
        ),
        isTrue,
      );

      // Insert into the visible window and verify the backing page updates.
      textController.value = TextEditingValue(
        text: 'X${textController.text}',
        selection: const TextSelection.collapsed(offset: 1),
      );
      await tester.pump();
      expect(handle.dirty.value, isTrue);
      expect(handle.cursor.value.line, 1);
      expect(handle.cursor.value.column, 2);

      // Saving flushes queued incremental edits through the bridge.
      expect(await handle.save!(), isTrue);
      expect(bridge.applyEditCalls, greaterThan(0));
      expect(bridge.maxApplyReplacementLength, lessThan(100));
      expect(bridge.updatedPage, startsWith('Xline 0 '));
      expect(bridge.updatedPage, endsWith('line 4999 ${'x' * 24}'));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Scroll to the end: only a different small window is materialized.
      final verticalFinder = find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.vertical,
      );
      final vertical = tester.widget<SingleChildScrollView>(verticalFinder);
      vertical.controller!.jumpTo(
        vertical.controller!.position.maxScrollExtent,
      );
      await tester.pump();
      await tester.pump();

      final scrolledText = textController.text;
      expect(scrolledText.length, lessThan(content.length));
      expect(scrolledText.contains('line 4999'), isTrue);
      expect(scrolledText.startsWith('Xline 0 '), isFalse);

      textController.selection = TextSelection.collapsed(
        offset: textController.text.length,
      );
      await tester.pump();
      expect(handle.cursor.value.line, 5000);

      // Select-all copy uses the logical full-page selection.
      handle.selectAll!();
      await tester.pump();
      handle.copy!();
      await tester.pump();
      expect(clipboardText, bridge.updatedPage);
      expect(handle.cursor.value.line, 5000);

      // Types made while everything is selected replace the whole virtual page.
      textController.value = const TextEditingValue(
        text: 'replaced',
        selection: TextSelection.collapsed(offset: 8),
      );
      await tester.pump();
      expect(handle.cursor.value.lineCount, 1);
      expect(handle.cursor.value.line, 1);
      expect(handle.cursor.value.column, 9);

      // Turning word wrap on exits virtual mode and exposes the full page.
      await controller.setEditorWordWrap(true);
      await tester.pump();
      expect(textController.text, 'replaced');
      expect(bridge.savedPrefs.last.editorWordWrap, isTrue);

      // Turning word wrap off re-enters virtual mode.
      await controller.setEditorWordWrap(false);
      await tester.pump();
      await tester.pump();
      expect(textController.text.length, lessThanOrEqualTo('replaced'.length));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'wrapped large page stays virtualized and uses global line numbers across pages',
    (tester) async {
      final page0Lines = List.generate(
        3000,
        (i) => 'line $i ${'x' * 24}',
      ).join('\n');
      final page0 = '$page0Lines\n';
      final page1 = List.generate(
        100,
        (i) => 'page two line $i ${'y' * 24}',
      ).join('\n');
      expect(page0.length, greaterThan(64 * 1024));

      final bridge = _EditorBridge(
        page0,
        pageContents: [page0, page1],
        pageNewlines: [3000, 99],
      );
      final controller = AppController(
        bridge: bridge,
        bootstrap: _bootstrap(editorWordWrap: true),
        l10n: l10n,
        runtimeTicker: false,
      );
      addTearDown(controller.dispose);

      final handle = EditorDocumentHandle(
        FileOpenData(
          kind: 'text',
          sessionId: 's1',
          pane: 'terminal',
          name: 'large.log',
          localPath: '/tmp/large.log',
          content: page0,
          size: BigInt.from(page0.length + page1.length),
          modified: 'm1',
          remote: false,
          openId: '',
          editId: 'edit1',
          pageCount: 2,
          pageSize: 512 * 1024,
          pageRevision: BigInt.one,
        ),
      );
      addTearDown(handle.disposeNotifiers);

      await tester.pumpWidget(
        MaterialApp(
          home: AppScope(
            controller: controller,
            child: Scaffold(
              body: TextEditorDocument(
                sessionId: 's1',
                handle: handle,
                onClosed: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final editorFinder = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.maxLines == null,
      );
      expect(editorFinder, findsOneWidget);
      final editorField = tester.widget<TextField>(editorFinder);
      final textController = editorField.controller!;
      final verticalScrollbarFinder = find.byWidgetPredicate(
        (widget) =>
            widget is RawScrollbar &&
            widget.interactive == true &&
            widget.thumbVisibility == true,
      );
      expect(verticalScrollbarFinder, findsOneWidget);
      final verticalScrollbar = tester.widget<RawScrollbar>(
        verticalScrollbarFinder,
      );
      expect(textController.text.length, lessThan(page0.length));
      expect(textController.text.contains('line 2999'), isFalse);
      expect(handle.cursor.value.lineCount, 3100);
      expect(handle.cursor.value.line, 1);

      final verticalFinder = find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.vertical,
      );
      final vertical = tester.widget<SingleChildScrollView>(verticalFinder);
      final metrics = vertical.controller!.position;
      final notificationContext = tester.element(editorFinder);
      expect(
        verticalScrollbar.notificationPredicate(
          ScrollUpdateNotification(
            metrics: metrics,
            context: notificationContext,
            depth: 1,
          ),
        ),
        isTrue,
      );
      expect(
        verticalScrollbar.notificationPredicate(
          ScrollUpdateNotification(
            metrics: metrics,
            context: notificationContext,
            depth: 2,
          ),
        ),
        isFalse,
      );
      vertical.controller!.jumpTo(
        vertical.controller!.position.maxScrollExtent,
      );
      await tester.pump();
      await tester.pump();
      expect(textController.text.contains('line 2999'), isTrue);

      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump();
      await tester.pump();
      expect(textController.text.contains('page two line 0'), isTrue);
      textController.selection = TextSelection.collapsed(
        offset: textController.text.length,
      );
      await tester.pump();
      expect(handle.cursor.value.lineCount, 3100);
      expect(handle.cursor.value.line, 3100);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets('virtual editor scrollbar drag still moves after search', (
    tester,
  ) async {
    final content = List.generate(
      5000,
      (i) => 'line $i ${'x' * 24}',
    ).join('\n');
    final bridge = _EditorBridge(content);
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(editorShowSearch: true),
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    final handle = EditorDocumentHandle(
      FileOpenData(
        kind: 'text',
        sessionId: 's1',
        pane: 'terminal',
        name: 'large.txt',
        localPath: '/tmp/large.txt',
        content: content,
        size: BigInt.from(content.length),
        modified: 'm1',
        remote: false,
        openId: '',
        editId: 'edit1',
        pageCount: 1,
        pageSize: 512 * 1024,
        pageRevision: BigInt.one,
      ),
    );
    addTearDown(handle.disposeNotifiers);

    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          controller: controller,
          child: Scaffold(
            body: TextEditorDocument(
              sessionId: 's1',
              handle: handle,
              onClosed: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final searchField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.textInputAction == TextInputAction.search,
    );
    expect(searchField, findsOneWidget);
    await tester.enterText(searchField, 'line 4000 ');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    final vertical = tester
        .widgetList<SingleChildScrollView>(
          find.byWidgetPredicate(
            (widget) =>
                widget is SingleChildScrollView &&
                widget.scrollDirection == Axis.vertical,
          ),
        )
        .first;
    final position = vertical.controller!.position;
    final before = position.pixels;
    expect(before, greaterThan(0));

    final scrollbarRect = tester.getRect(
      find.byKey(const ValueKey('editor-virtual-vertical-scrollbar')),
    );
    final track = scrollbarRect.height;
    final thumb = math.max(
      18.0,
      track *
          position.viewportDimension /
          (position.maxScrollExtent + position.viewportDimension),
    );
    final fraction = (position.pixels / position.maxScrollExtent).clamp(0, 1);
    final thumbY = scrollbarRect.top + thumb / 2 + fraction * (track - thumb);
    final start = Offset(scrollbarRect.right - 4, thumbY);
    final gesture = await tester.startGesture(start);
    await tester.pump();
    await gesture.moveBy(const Offset(0, -100));
    await tester.pump(const Duration(milliseconds: 30));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 30));
    final after = vertical.controller!.position.pixels;
    expect(after, lessThan(before));
    expect(
      vertical.controller!.position.pixels,
      closeTo(after, 1),
      reason: 'dragging the scrollbar must not snap back to the search match',
    );
    expect(bridge.searchHighlightCalls, greaterThan(0));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('non-virtual editor scrollbar drags after search', (
    tester,
  ) async {
    final content = List.generate(200, (i) => 'line $i ${'x' * 20}').join('\n');
    await _mountEditor(tester, l10n: l10n, content: content, search: true);
    await _searchInEditor(tester, 'line 150 ');
    final editorField = tester.widget<TextField>(
      find.byWidgetPredicate(
        (widget) => widget is TextField && widget.maxLines == null,
      ),
    );
    final scrollController = editorField.scrollController!;
    final position = scrollController.position;
    expect(position.maxScrollExtent, greaterThan(0));
    final before = position.pixels;
    final fraction = (before / position.maxScrollExtent).clamp(0.0, 1.0);
    final dragY = fraction < 0.5 ? 80.0 : -80.0;
    await _dragVerticalScrollbar(
      tester,
      scrollbarKey: const ValueKey('editor-vertical-scrollbar'),
      controller: scrollController,
      dragY: dragY,
    );
    final after = position.pixels;
    if (dragY > 0) {
      expect(after, greaterThan(before));
    } else {
      expect(after, lessThan(before));
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('wrapped large-file scrollbar drags after search', (
    tester,
  ) async {
    final content = List.generate(
      3000,
      (i) => 'line $i ${'x' * 24}',
    ).join('\n');
    expect(content.length, greaterThan(64 * 1024));
    await _mountEditor(
      tester,
      l10n: l10n,
      content: content,
      wrap: true,
      search: true,
    );
    await _searchInEditor(tester, 'line 2000 ');
    final vertical = tester.widget<SingleChildScrollView>(
      find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.vertical,
      ),
    );
    final scrollController = vertical.controller!;
    final position = scrollController.position;
    expect(position.maxScrollExtent, greaterThan(0));
    final before = position.pixels;
    await _dragVerticalScrollbar(
      tester,
      scrollbarKey: const ValueKey('editor-virtual-vertical-scrollbar'),
      controller: scrollController,
      dragY: -100,
    );
    expect(position.pixels, lessThan(before));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  testWidgets('failed edit sync keeps queue dirty and blocks save', (
    tester,
  ) async {
    final content = List.generate(2000, (i) => 'line $i').join('\n');
    final mounted = await _mountEditor(tester, l10n: l10n, content: content);
    mounted.bridge.failApplyEdits = true;
    final editor = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.maxLines == null,
    );
    await tester.enterText(editor, 'hello!');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(mounted.bridge.applyEditCalls, greaterThan(0));
    expect(mounted.handle.dirty.value, isTrue);
    expect(await mounted.handle.save!.call(), isFalse);
    expect(mounted.bridge.saved, isNull);

    mounted.bridge.failApplyEdits = false;
    expect(await mounted.handle.save!.call(), isTrue);
    expect(mounted.bridge.saved, isNotNull);
    expect(mounted.bridge.updatedPage, 'hello!');
    expect(mounted.handle.dirty.value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  testWidgets('first batched edit uses the revision from FileOpenData', (
    tester,
  ) async {
    final mounted = await _mountEditor(
      tester,
      l10n: l10n,
      content: 'hello',
      initialRevision: 5,
    );
    final editor = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.maxLines == null,
    );
    await tester.enterText(editor, 'hello!');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(mounted.bridge.applyEditCalls, greaterThan(0));
    expect(mounted.bridge.lastExpectedRevision, BigInt.from(5));
    expect(await mounted.handle.save!.call(), isTrue);
    expect(mounted.bridge.saved, isNotNull);
    expect(mounted.bridge.updatedPage, 'hello!');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('touch mode editor uses the larger selection handles', (
    tester,
  ) async {
    await _mountEditor(
      tester,
      l10n: l10n,
      content: 'hello world',
      inputMode: 'touch',
    );
    final editorFinder = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.maxLines == null,
    );
    expect(editorFinder, findsOneWidget);
    final field = tester.widget<TextField>(editorFinder);
    expect(field.selectionControls, same(appTouchTextSelectionControls));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
