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
  });

  final Uint32List codes;
  final Uint32List fgs;
  final Uint32List bgs;
  final Uint32List flags;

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
}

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
    appCursorKeys: (m['appCursorKeys'] as bool? ?? false),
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
