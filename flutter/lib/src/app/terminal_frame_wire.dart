import '../rust/api/types.dart';
import 'web_json_codec.dart' show decodeTerminalFrame;

/// Decodes either the compact web terminal-frame wire format (columnar cell
/// arrays) or the legacy object-per-cell format.
TerminalFrame decodeWebTerminalFrame(Object? raw) {
  final m = Map<String, dynamic>.from(raw as Map);
  final cells = m['cells'];
  if (cells is! Map) return decodeTerminalFrame(raw);
  final codes = (cells['codes'] as List?) ?? const [];
  final fgs = (cells['fgs'] as List?) ?? const [];
  final bgs = (cells['bgs'] as List?) ?? const [];
  final flags = (cells['flags'] as List?) ?? const [];
  final count = codes.length;
  final cellData = List<TerminalCellData>.generate(count, (i) {
    return TerminalCellData(
      code: (codes[i] as num?)?.toInt() ?? 0,
      fg: i < fgs.length ? ((fgs[i] as num?)?.toInt() ?? 0) : 0,
      bg: i < bgs.length ? ((bgs[i] as num?)?.toInt() ?? 0) : 0,
      flags: i < flags.length ? ((flags[i] as num?)?.toInt() ?? 0) : 0,
    );
  }, growable: false);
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
