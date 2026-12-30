// Pure JSON codecs for the local editor IPC protocol shared by the standalone
// editor process and the main app. Keeping them in one library makes the wire
// format independently testable without opening sockets or pipes.

import 'dart:typed_data';

import '../rust/api/types.dart';

Map<String, dynamic> prefsToJson(PrefsData p) => {
  'language': p.language,
  'uiTheme': p.uiTheme,
  'inputMode': p.inputMode,
  'monitorRemoteFiles': p.monitorRemoteFiles,
  'checkUpdates': p.checkUpdates,
  'updateCheckPrompted': p.updateCheckPrompted,
  'textOpenMode': p.textOpenMode,
  'editorFontSize': p.editorFontSize,
  'editorShowSearch': p.editorShowSearch,
  'editorWordWrap': p.editorWordWrap,
  'editorSearchWidth': p.editorSearchWidth,
  'fileViewMode': p.fileViewMode,
  'filePaneLayout': p.filePaneLayout,
  'fileShowHidden': p.fileShowHidden,
  'terminalStatusBar': p.terminalStatusBar,
  'terminalAutoHighlight': p.terminalAutoHighlight,
  'terminalConfirmCopy': p.terminalConfirmCopy,
  'terminalConfirmPaste': p.terminalConfirmPaste,
  'fileDragMode': p.fileDragMode,
  'paneAccentColors': p.paneAccentColors.toList(growable: false),
  'functionPaneWidth': p.functionPaneWidth,
  'configDir': p.configDir,
  'shortcuts': [
    for (final s in p.shortcuts) {'action': s.action, 'chord': s.chord},
  ],
};

PrefsData prefsFromJson(Map<dynamic, dynamic> m) {
  final colors = (m['paneAccentColors'] as List? ?? const [])
      .map((e) => (e as num).toInt())
      .toList(growable: false);
  return PrefsData(
    language: m['language'] as String? ?? 'system',
    uiTheme: m['uiTheme'] as String? ?? 'system',
    inputMode: m['inputMode'] as String? ?? 'pointer',
    monitorRemoteFiles: m['monitorRemoteFiles'] as bool? ?? true,
    checkUpdates: m['checkUpdates'] as bool? ?? false,
    updateCheckPrompted: m['updateCheckPrompted'] as bool? ?? false,
    textOpenMode: m['textOpenMode'] as String? ?? 'internal',
    editorFontSize: (m['editorFontSize'] as num?)?.toDouble() ?? 12.0,
    editorShowSearch: m['editorShowSearch'] as bool? ?? false,
    editorWordWrap: m['editorWordWrap'] as bool? ?? false,
    editorSearchWidth: (m['editorSearchWidth'] as num?)?.toDouble() ?? 246.0,
    fileViewMode: m['fileViewMode'] as String? ?? 'list',
    filePaneLayout: m['filePaneLayout'] as String? ?? 'dual',
    fileShowHidden: m['fileShowHidden'] as bool? ?? false,
    terminalStatusBar: m['terminalStatusBar'] as bool? ?? true,
    terminalAutoHighlight: m['terminalAutoHighlight'] as bool? ?? true,
    terminalConfirmCopy: m['terminalConfirmCopy'] as bool? ?? true,
    terminalConfirmPaste: m['terminalConfirmPaste'] as bool? ?? true,
    fileDragMode: m['fileDragMode'] as String? ?? 'copy',
    paneAccentColors: Uint32List.fromList(colors),
    functionPaneWidth: (m['functionPaneWidth'] as num?)?.toDouble(),
    configDir: m['configDir'] as String? ?? '',
    shortcuts: [
      for (final raw in (m['shortcuts'] as List? ?? const []))
        ShortcutData(
          action: (raw as Map)['action'] as String? ?? '',
          chord: raw['chord'] as String? ?? '',
        ),
    ],
  );
}

Map<String, dynamic> fileOpenToJson(FileOpenData d) => {
  'kind': d.kind,
  'sessionId': d.sessionId,
  'pane': d.pane,
  'name': d.name,
  'localPath': d.localPath,
  'content': d.content,
  'size': d.size.toString(),
  'modified': d.modified,
  'remote': d.remote,
  'openId': d.openId,
  'editId': d.editId,
  'pageCount': d.pageCount,
  'pageSize': d.pageSize,
  'pageRevision': d.pageRevision.toString(),
  'message': d.message,
};

FileOpenData fileOpenFromJson(Map<dynamic, dynamic> m) => FileOpenData(
  kind: m['kind'] as String? ?? '',
  sessionId: m['sessionId'] as String? ?? '',
  pane: m['pane'] as String? ?? '',
  name: m['name'] as String? ?? '',
  localPath: m['localPath'] as String? ?? '',
  content: m['content'] as String? ?? '',
  size: BigInt.parse(m['size'] as String? ?? '0'),
  modified: m['modified'] as String? ?? '',
  remote: m['remote'] as bool? ?? false,
  openId: m['openId'] as String? ?? '',
  editId: m['editId'] as String? ?? '',
  pageCount: (m['pageCount'] as num?)?.toInt() ?? 0,
  pageSize: (m['pageSize'] as num?)?.toInt() ?? 0,
  pageRevision: BigInt.parse('${m['pageRevision'] ?? 0}'),
  message: m['message'] as String?,
);

Map<String, dynamic> opResultToJson(OpResult r) => {
  'ok': r.ok,
  'message': r.message,
  'id': r.id,
};

OpResult opResultFromJson(Map<dynamic, dynamic> m) => OpResult(
  ok: m['ok'] as bool? ?? false,
  message: m['message'] as String?,
  id: m['id'] as String?,
);

BigInt parseExpectedRevision(Object? raw) {
  BigInt? value;
  if (raw is BigInt) {
    value = raw;
  } else if (raw is int) {
    value = BigInt.from(raw);
  } else if (raw is String && RegExp(r'^[0-9]+$').hasMatch(raw)) {
    value = BigInt.parse(raw);
  }
  if (value == null || value <= BigInt.zero) {
    throw const FormatException('expectedRevision must be a positive integer');
  }
  return value;
}

List<Map<String, dynamic>> textEditOperationsToJson(
  List<TextEditOperationData> edits,
) => [
  for (final edit in edits)
    {'start': edit.start, 'end': edit.end, 'replacement': edit.replacement},
];

List<TextEditOperationData> textEditOperationsFromJson(Object? raw) {
  if (raw is! List || raw.isEmpty) {
    throw const FormatException('edits must be a non-empty list');
  }
  final result = <TextEditOperationData>[];
  for (final item in raw) {
    if (item is! Map) {
      throw const FormatException('edit operation must be an object');
    }
    final start = item['start'];
    final end = item['end'];
    final replacement = item['replacement'];
    if (start is! int ||
        end is! int ||
        start < 0 ||
        end < start ||
        start > 0xffffffff ||
        end > 0xffffffff ||
        replacement is! String) {
      throw const FormatException('invalid edit operation');
    }
    result.add(
      TextEditOperationData(start: start, end: end, replacement: replacement),
    );
  }
  return result;
}

Map<String, dynamic> textPageToJson(TextPageData p) => {
  'index': p.index,
  'pageCount': p.pageCount,
  'content': p.content,
  'revision': p.revision.toString(),
  'size': p.size.toString(),
  'modified': p.modified,
  'error': p.error,
};

TextPageData textPageFromJson(Map<dynamic, dynamic> m) => TextPageData(
  index: (m['index'] as num?)?.toInt() ?? 0,
  pageCount: (m['pageCount'] as num?)?.toInt() ?? 0,
  content: m['content'] as String? ?? '',
  revision: BigInt.parse('${m['revision'] ?? 1}'),
  size: BigInt.parse(m['size'] as String? ?? '0'),
  modified: m['modified'] as String? ?? '',
  error: m['error'] as String?,
);

Map<String, dynamic> saveResultToJson(FileSaveResultData r) => {
  'ok': r.ok,
  'conflict': r.conflict,
  'message': r.message,
  'size': r.size.toString(),
  'modified': r.modified,
};

FileSaveResultData saveResultFromJson(Map<dynamic, dynamic> m) =>
    FileSaveResultData(
      ok: m['ok'] as bool? ?? false,
      conflict: m['conflict'] as bool? ?? false,
      message: m['message'] as String?,
      size: BigInt.parse(m['size'] as String? ?? '0'),
      modified: m['modified'] as String? ?? '',
    );

Map<String, dynamic> searchResultToJson(TextSearchResultData r) => {
  'matches': [
    for (final m in r.matches)
      {
        'pageIndex': m.pageIndex,
        'offset': m.offset,
        'length': m.length,
        'preview': m.preview,
      },
  ],
  'total': r.total,
  'offset': r.offset,
  'limit': r.limit,
  'truncated': r.truncated,
  'error': r.error,
};

Map<String, dynamic> textHighlightToJson(TextHighlightData h) => {
  'pageIndex': h.pageIndex,
  'revision': h.revision.toString(),
  'spans': [
    for (final s in h.spans) {'start': s.start, 'end': s.end, 'kind': s.kind},
  ],
  'complete': h.complete,
  'truncated': h.truncated,
  'error': h.error,
};

TextHighlightData textHighlightFromJson(Map<dynamic, dynamic> m) =>
    TextHighlightData(
      pageIndex: (m['pageIndex'] as num?)?.toInt() ?? 0,
      revision: BigInt.parse(m['revision'] as String? ?? '0'),
      spans: [
        for (final raw in (m['spans'] as List? ?? const []))
          TextHighlightSpanData(
            start: ((raw as Map)['start'] as num?)?.toInt() ?? 0,
            end: (raw['end'] as num?)?.toInt() ?? 0,
            kind: raw['kind'] as String? ?? '',
          ),
      ],
      complete: m['complete'] as bool? ?? false,
      truncated: m['truncated'] as bool? ?? false,
      error: m['error'] as String?,
    );

TextSearchResultData searchResultFromJson(Map<dynamic, dynamic> m) =>
    TextSearchResultData(
      matches: [
        for (final raw in (m['matches'] as List? ?? const []))
          TextSearchMatchData(
            pageIndex: ((raw as Map)['pageIndex'] as num?)?.toInt() ?? 0,
            offset: (raw['offset'] as num?)?.toInt() ?? 0,
            length: (raw['length'] as num?)?.toInt() ?? 0,
            preview: raw['preview'] as String? ?? '',
          ),
      ],
      total: (m['total'] as num?)?.toInt() ?? 0,
      offset: (m['offset'] as num?)?.toInt() ?? 0,
      limit: (m['limit'] as num?)?.toInt() ?? 100,
      truncated: m['truncated'] as bool? ?? false,
      error: m['error'] as String?,
    );

Map<String, dynamic> textEditEventToMap(TextEditEventData event) => {
  'sessionId': event.sessionId,
  'editId': event.editId,
  'name': event.name,
  'kind': event.kind,
  'message': event.message,
};

TextEditEventData? textEditEventFromMap(Object? raw) {
  if (raw is! Map) return null;
  final sessionId = raw['sessionId'];
  final editId = raw['editId'];
  final name = raw['name'];
  final kind = raw['kind'];
  if (sessionId is! String ||
      editId is! String ||
      name is! String ||
      kind is! String) {
    return null;
  }
  final message = raw['message'];
  return TextEditEventData(
    sessionId: sessionId,
    editId: editId,
    name: name,
    kind: kind,
    message: message is String ? message : null,
  );
}

Map<String, dynamic> syntaxPaletteToJson(SyntaxPaletteData p) => {
  'keyword': p.keyword,
  'typeName': p.typeName,
  'string': p.string,
  'comment': p.comment,
  'number': p.number,
  'operatorColor': p.operatorColor,
  'bracket': p.bracket,
  'key': p.key,
  'logError': p.logError,
  'logWarning': p.logWarning,
  'logInfo': p.logInfo,
  'logSuccess': p.logSuccess,
  'logDebug': p.logDebug,
};

SyntaxPaletteData syntaxPaletteFromJson(Map<dynamic, dynamic> m) =>
    SyntaxPaletteData(
      keyword: (m['keyword'] as num?)?.toInt() ?? 0,
      typeName: (m['typeName'] as num?)?.toInt() ?? 0,
      string: (m['string'] as num?)?.toInt() ?? 0,
      comment: (m['comment'] as num?)?.toInt() ?? 0,
      number: (m['number'] as num?)?.toInt() ?? 0,
      operatorColor: (m['operatorColor'] as num?)?.toInt() ?? 0,
      bracket: (m['bracket'] as num?)?.toInt() ?? 0,
      key: (m['key'] as num?)?.toInt() ?? 0,
      logError: (m['logError'] as num?)?.toInt() ?? 0,
      logWarning: (m['logWarning'] as num?)?.toInt() ?? 0,
      logInfo: (m['logInfo'] as num?)?.toInt() ?? 0,
      logSuccess: (m['logSuccess'] as num?)?.toInt() ?? 0,
      logDebug: (m['logDebug'] as num?)?.toInt() ?? 0,
    );

Map<String, dynamic> textEditApplyResultToJson(TextEditApplyResultData value) =>
    {
      'ok': value.ok,
      'revision': value.revision.toString(),
      'lineCount': value.lineCount,
      'newlines': value.newlines,
      'maxColumns': value.maxColumns,
      'error': value.error,
    };

TextEditApplyResultData textEditApplyResultFromJson(Object? raw) {
  final m = Map<dynamic, dynamic>.from(raw as Map);
  return TextEditApplyResultData(
    ok: m['ok'] as bool? ?? false,
    revision: BigInt.parse('${m['revision'] ?? 0}'),
    lineCount: (m['lineCount'] as num?)?.toInt() ?? 0,
    newlines: (m['newlines'] as num?)?.toInt() ?? 0,
    maxColumns: (m['maxColumns'] as num?)?.toInt() ?? 0,
    error: m['error'] as String?,
  );
}

Map<String, dynamic> textHighlightSpanToJson(TextHighlightSpanData value) => {
  'start': value.start,
  'end': value.end,
  'kind': value.kind,
};

TextHighlightSpanData textHighlightSpanFromJson(Map<dynamic, dynamic> m) =>
    TextHighlightSpanData(
      start: (m['start'] as num?)?.toInt() ?? 0,
      end: (m['end'] as num?)?.toInt() ?? 0,
      kind: m['kind'] as String? ?? '',
    );
