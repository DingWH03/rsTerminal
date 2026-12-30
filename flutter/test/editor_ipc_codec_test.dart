import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/editor_ipc_codec.dart';
import 'package:rsterm/src/rust/api/types.dart';

void main() {
  test('prefs round-trip keeps editor settings and colors', () {
    final prefs = PrefsData(
      language: 'en',
      uiTheme: 'dark',
      inputMode: 'pointer',
      monitorRemoteFiles: false,
      checkUpdates: true,
      updateCheckPrompted: true,
      textOpenMode: 'external',
      editorFontSize: 15,
      editorShowSearch: true,
      editorWordWrap: true,
      editorSearchWidth: 310,
      fileViewMode: 'details',
      filePaneLayout: 'dual',
      fileShowHidden: true,
      terminalStatusBar: false,
      terminalAutoHighlight: true,
      terminalConfirmCopy: false,
      terminalConfirmPaste: false,
      fileDragMode: 'move',
      paneAccentColors: Uint32List.fromList([0xff010203]),
      functionPaneWidth: 280,
      configDir: '/tmp/config',
      shortcuts: const [ShortcutData(action: 'editor.save', chord: 'Ctrl+S')],
    );
    final decoded = prefsFromJson(prefsToJson(prefs));
    expect(decoded.language, prefs.language);
    expect(decoded.textOpenMode, prefs.textOpenMode);
    expect(decoded.editorFontSize, 15);
    expect(decoded.editorWordWrap, isTrue);
    expect(decoded.editorSearchWidth, 310);
    expect(decoded.paneAccentColors.toList(), [0xff010203]);
    expect(decoded.functionPaneWidth, 280);
    expect(decoded.terminalAutoHighlight, isTrue);
    expect(decoded.terminalConfirmCopy, isFalse);
    expect(decoded.terminalConfirmPaste, isFalse);
    expect(decoded.checkUpdates, isTrue);
    expect(decoded.updateCheckPrompted, isTrue);
    expect(decoded.shortcuts.single.chord, 'Ctrl+S');
  });

  test('syntax palette codec round-trips all colors', () {
    final palette = SyntaxPaletteData(
      keyword: 1,
      typeName: 2,
      string: 3,
      comment: 4,
      number: 5,
      operatorColor: 6,
      bracket: 7,
      key: 8,
      logError: 9,
      logWarning: 10,
      logInfo: 11,
      logSuccess: 12,
      logDebug: 13,
    );
    expect(syntaxPaletteFromJson(syntaxPaletteToJson(palette)), palette);
  });

  test('file and page codecs preserve large integer sizes', () {
    final open = FileOpenData(
      kind: 'text',
      sessionId: 's1',
      pane: 'left',
      name: 'large.log',
      localPath: '/tmp/large.log',
      content: 'page-0',
      size: BigInt.parse('9876543210123'),
      modified: '1700000001',
      remote: true,
      openId: 'o1',
      editId: 'e1',
      pageCount: 9,
      pageSize: 131072,
      pageRevision: BigInt.from(7),
      message: null,
    );
    expect(fileOpenFromJson(fileOpenToJson(open)), open);
    final page = TextPageData(
      index: 3,
      pageCount: 9,
      content: 'page-3',
      revision: BigInt.from(7),
      size: BigInt.parse('9876543210123'),
      modified: '1700000001',
      error: null,
    );
    expect(textPageFromJson(textPageToJson(page)), page);
  });

  test('save, search and edit-event codecs round-trip', () {
    final save = FileSaveResultData(
      ok: true,
      conflict: false,
      message: null,
      size: BigInt.parse('42'),
      modified: 'm',
    );
    expect(saveResultFromJson(saveResultToJson(save)), save);
    final search = TextSearchResultData(
      matches: const [
        TextSearchMatchData(pageIndex: 1, offset: 5, length: 3, preview: 'foo'),
      ],
      total: 1,
      offset: 0,
      limit: 100,
      truncated: false,
      error: null,
    );
    final decodedSearch = searchResultFromJson(searchResultToJson(search));
    expect(decodedSearch.matches.single.pageIndex, 1);
    expect(decodedSearch.matches.single.offset, 5);
    expect(decodedSearch.matches.single.length, 3);
    expect(decodedSearch.matches.single.preview, 'foo');
    expect(decodedSearch.total, 1);
    expect(decodedSearch.limit, 100);
    const event = TextEditEventData(
      sessionId: 's1',
      editId: 'e1',
      name: 'a.txt',
      kind: 'modified',
      message: null,
    );
    expect(textEditEventFromMap(textEditEventToMap(event)), event);
    expect(textEditEventFromMap({'sessionId': 'only'}), isNull);
    final highlight = TextHighlightData(
      pageIndex: 1,
      revision: BigInt.from(9),
      spans: const [TextHighlightSpanData(start: 2, end: 6, kind: 'keyword')],
      complete: true,
      truncated: false,
      error: null,
    );
    final decodedHighlight = textHighlightFromJson(
      textHighlightToJson(highlight),
    );
    expect(decodedHighlight.pageIndex, 1);
    expect(decodedHighlight.revision, BigInt.from(9));
    expect(decodedHighlight.complete, isTrue);
    expect(decodedHighlight.spans.single.start, 2);
    expect(decodedHighlight.spans.single.end, 6);
    expect(decodedHighlight.spans.single.kind, 'keyword');
  });
  test('revision and batch edit codecs reject invalid payloads', () {
    expect(parseExpectedRevision(BigInt.from(3)), BigInt.from(3));
    expect(parseExpectedRevision('4'), BigInt.from(4));
    expect(() => parseExpectedRevision(null), throwsFormatException);
    expect(() => parseExpectedRevision(0), throwsFormatException);
    expect(() => parseExpectedRevision(-1), throwsFormatException);
    expect(() => parseExpectedRevision('1.5'), throwsFormatException);
    expect(() => parseExpectedRevision(''), throwsFormatException);
    final edits = [
      const TextEditOperationData(start: 0, end: 1, replacement: 'x'),
    ];
    final decoded = textEditOperationsFromJson(textEditOperationsToJson(edits));
    expect(decoded.single.start, 0);
    expect(decoded.single.end, 1);
    expect(decoded.single.replacement, 'x');
    expect(() => textEditOperationsFromJson([]), throwsFormatException);
    expect(
      () => textEditOperationsFromJson([
        {'start': 0, 'end': 1},
      ]),
      throwsFormatException,
    );
    expect(
      () => textEditOperationsFromJson([
        {'start': 2, 'end': 1, 'replacement': ''},
      ]),
      throwsFormatException,
    );
  });
}
