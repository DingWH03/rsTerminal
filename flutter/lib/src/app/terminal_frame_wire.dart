import 'dart:collection';
import 'dart:typed_data';

import '../rust/api/types.dart';
import 'web_json_codec.dart' show decodeTerminalFrame;

/// Columnar backing store for Web terminal cells.
///
/// The server sends four parallel arrays; keeping them as compact typed lists
/// avoids allocating a [TerminalCellData] object for every cell during decode.
/// The list interface stays compatible with the generated DTO and materializes
/// a cell only when a caller explicitly indexes it.
class ColumnarTerminalCells extends ListBase<TerminalCellData> {
  ColumnarTerminalCells({
    required this.codes,
    required this.fgs,
    required this.bgs,
    required this.flags,
    required this.graphemes,
    required this.underlineColors,
  });

  final Uint32List codes;
  final Uint32List fgs;
  final Uint32List bgs;
  final Uint32List flags;
  final Uint32List graphemes;
  final Uint32List underlineColors;

  @override
  int get length => codes.length;

  @override
  set length(int value) => throw UnsupportedError('Columnar cells are fixed');

  @override
  TerminalCellData operator [](int index) {
    return TerminalCellData(
      code: codeAt(index),
      fg: fgAt(index),
      bg: bgAt(index),
      flags: flagsAt(index),
      grapheme: graphemeAt(index),
      underlineColor: underlineColorAt(index),
    );
  }

  @override
  void operator []=(int index, TerminalCellData value) {
    throw UnsupportedError('Columnar cells are immutable');
  }

  int codeAt(int index) =>
      index >= 0 && index < codes.length ? codes[index] : 0;
  int fgAt(int index) => index >= 0 && index < fgs.length ? fgs[index] : 0;
  int bgAt(int index) => index >= 0 && index < bgs.length ? bgs[index] : 0;
  int flagsAt(int index) =>
      index >= 0 && index < flags.length ? flags[index] : 0;
  int graphemeAt(int index) =>
      index >= 0 && index < graphemes.length ? graphemes[index] : 0;
  int underlineColorAt(int index) =>
      index >= 0 && index < underlineColors.length ? underlineColors[index] : 0;
}

/// Fast cell field access that avoids materializing [TerminalCellData] objects
/// for Web frames while remaining compatible with native/legacy list frames.
extension TerminalFrameCellAccess on TerminalFrame {
  bool get usesColumnarCells => cells is ColumnarTerminalCells;

  int cellCodeAt(int index) {
    final cells = this.cells;
    if (cells is ColumnarTerminalCells) return cells.codeAt(index);
    if (index < 0 || index >= cells.length) return 0;
    return cells[index].code;
  }

  int cellFgAt(int index) {
    final cells = this.cells;
    if (cells is ColumnarTerminalCells) return cells.fgAt(index);
    if (index < 0 || index >= cells.length) return 0;
    return cells[index].fg;
  }

  int cellBgAt(int index) {
    final cells = this.cells;
    if (cells is ColumnarTerminalCells) return cells.bgAt(index);
    if (index < 0 || index >= cells.length) return 0;
    return cells[index].bg;
  }

  int cellFlagsAt(int index) {
    final cells = this.cells;
    if (cells is ColumnarTerminalCells) return cells.flagsAt(index);
    if (index < 0 || index >= cells.length) return 0;
    return cells[index].flags;
  }

  int cellGraphemeAt(int index) {
    final cells = this.cells;
    if (cells is ColumnarTerminalCells) return cells.graphemeAt(index);
    if (index < 0 || index >= cells.length) return 0;
    return cells[index].grapheme;
  }

  int cellUnderlineColorAt(int index) {
    final cells = this.cells;
    if (cells is ColumnarTerminalCells) {
      return cells.underlineColorAt(index);
    }
    if (index < 0 || index >= cells.length) return 0;
    return cells[index].underlineColor;
  }

  String? clusterText(int id) {
    if (id == 0) return null;
    final cached = _clusterMaps[this];
    var map = cached;
    if (map == null || map.length != clusters.length) {
      map = {for (final cluster in clusters) cluster.id: cluster.text};
      _clusterMaps[this] = map;
    }
    return map[id];
  }
}

final Expando<Map<int, String>> _clusterMaps = Expando('terminalClusters');

Uint32List _decodeColumn(List? source, int count) {
  final out = Uint32List(count);
  if (source == null) return out;
  final limit = source.length < count ? source.length : count;
  for (var i = 0; i < limit; i++) {
    out[i] = (source[i] as num?)?.toInt() ?? 0;
  }
  return out;
}

/// Decodes either the compact web terminal-frame wire format (columnar cell
/// arrays) or the legacy object-per-cell format.
TerminalFrame decodeWebTerminalFrame(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  final cells = m['cells'];
  if (cells is! Map) return decodeTerminalFrame(raw);
  final codes = (cells['codes'] as List?) ?? const [];
  final count = codes.length;
  final cellData = ColumnarTerminalCells(
    codes: _decodeColumn(codes, count),
    fgs: _decodeColumn(cells['fgs'] as List?, count),
    bgs: _decodeColumn(cells['bgs'] as List?, count),
    flags: _decodeColumn(cells['flags'] as List?, count),
    graphemes: _decodeColumn(cells['graphemes'] as List?, count),
    underlineColors: _decodeColumn(cells['underlineColors'] as List?, count),
  );
  return TerminalFrame(
    sessionId: (m['sessionId'] as String? ?? ''),
    revision: BigInt.parse('${m['revision'] ?? 0}'),
    rows: ((m['rows'] as num?)?.toInt() ?? 0),
    cols: ((m['cols'] as num?)?.toInt() ?? 0),
    cursorRow: ((m['cursorRow'] as num?)?.toInt() ?? 0),
    cursorCol: ((m['cursorCol'] as num?)?.toInt() ?? 0),
    cursorVisible: (m['cursorVisible'] as bool? ?? false),
    scrollOffset: ((m['scrollOffset'] as num?)?.toInt() ?? 0),
    maxScrollOffset: ((m['maxScrollOffset'] as num?)?.toInt() ?? 0),
    viewportStart: ((m['viewportStart'] as num?)?.toInt() ?? 0),
    alternateScreen: (m['alternateScreen'] as bool? ?? false),
    bracketedPaste: (m['bracketedPaste'] as bool? ?? false),
    mouseReporting: (m['mouseReporting'] as bool? ?? false),
    mouseReportClicks: (m['mouseReportClicks'] as bool? ?? false),
    mouseReportDrag: (m['mouseReportDrag'] as bool? ?? false),
    mouseReportMotion: (m['mouseReportMotion'] as bool? ?? false),
    mouseEncoding: ((m['mouseEncoding'] as num?)?.toInt() ?? 0),
    focusReporting: (m['focusReporting'] as bool? ?? false),
    appCursorKeys: (m['appCursorKeys'] as bool? ?? false),
    appKeypad: (m['appKeypad'] as bool? ?? false),
    modifyOtherKeys: ((m['modifyOtherKeys'] as num?)?.toInt() ?? 0),
    kittyKeyboard: ((m['kittyKeyboard'] as num?)?.toInt() ?? 0),
    cursorStyle: ((m['cursorStyle'] as num?)?.toInt() ?? 0),
    pointerShape: (m['pointerShape'] as String? ?? ''),
    notificationSeq: BigInt.parse('${m['notificationSeq'] ?? 0}'),
    notificationTitle: (m['notificationTitle'] as String? ?? ''),
    notificationBody: (m['notificationBody'] as String? ?? ''),
    title: (m['title'] as String? ?? ''),
    cwd: m['cwd'] == null ? null : ((m['cwd'] as String? ?? '')),
    bellSeq: BigInt.parse('${m['bellSeq'] ?? 0}'),
    clipboardSeq: BigInt.parse('${m['clipboardSeq'] ?? 0}'),
    clipboardText: (m['clipboardText'] as String? ?? ''),
    cursorColor: m['cursorColor'] == null
        ? null
        : (((m['cursorColor'] as num?)?.toInt() ?? 0)),
    cells: cellData,
    links: ((m['links'] as List?) ?? const [])
        .map((e) => decodeTerminalLinkData(e))
        .toList(growable: false),
    clusters: ((m['clusters'] as List?) ?? const [])
        .map((e) => decodeTerminalClusterData(e))
        .toList(growable: false),
    images: ((m['images'] as List?) ?? const [])
        .map((e) => decodeTerminalImageData(e))
        .toList(growable: false),
    bidiRows: ((m['bidiRows'] as List?) ?? const [])
        .map((e) => decodeTerminalBidiRowData(e))
        .toList(growable: false),
  );
}

TerminalImageData decodeTerminalImageData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TerminalImageData(
    id: ((m['id'] as num?)?.toInt() ?? 0),
    imageId: ((m['imageId'] as num?)?.toInt() ?? 0),
    row: ((m['row'] as num?)?.toInt() ?? 0),
    col: ((m['col'] as num?)?.toInt() ?? 0),
    cols: ((m['cols'] as num?)?.toInt() ?? 0),
    rows: ((m['rows'] as num?)?.toInt() ?? 0),
  );
}

Uint32List _decodeU32List(Object? raw) {
  final list = (raw as List?) ?? const [];
  final out = Uint32List(list.length);
  for (var i = 0; i < list.length; i++) {
    out[i] = (list[i] as num).toInt();
  }
  return out;
}

TerminalBidiRunData decodeTerminalBidiRunData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TerminalBidiRunData(
    startCol: ((m['startCol'] as num?)?.toInt() ?? 0),
    cols: ((m['cols'] as num?)?.toInt() ?? 0),
    visualCol: ((m['visualCol'] as num?)?.toInt() ?? 0),
    level: ((m['level'] as num?)?.toInt() ?? 0),
  );
}

TerminalBidiRowData decodeTerminalBidiRowData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TerminalBidiRowData(
    row: ((m['row'] as num?)?.toInt() ?? 0),
    visualToLogical: _decodeU32List(m['visualToLogical']),
    logicalToVisual: _decodeU32List(m['logicalToVisual']),
    runs: ((m['runs'] as List?) ?? const [])
        .map((e) => decodeTerminalBidiRunData(e))
        .toList(growable: false),
  );
}

TerminalClusterData decodeTerminalClusterData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TerminalClusterData(
    id: ((m['id'] as num?)?.toInt() ?? 0),
    text: (m['text'] as String? ?? ''),
  );
}

TerminalLinkData decodeTerminalLinkData(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  return TerminalLinkData(
    row: ((m['row'] as num?)?.toInt() ?? 0),
    col: ((m['col'] as num?)?.toInt() ?? 0),
    length: ((m['length'] as num?)?.toInt() ?? 0),
    url: (m['url'] as String? ?? ''),
  );
}
