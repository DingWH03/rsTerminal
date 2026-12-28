import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/features/files/syntax/syntax_highlighter.dart';
import 'package:rsterm/src/features/terminal/terminal_syntax.dart';
import 'package:rsterm/src/rust/api/types.dart';

TerminalFrame _frame(List<String> rows) {
  final cols = rows.fold<int>(
    1,
    (max, row) => row.length > max ? row.length : max,
  );
  final cells = <TerminalCellData>[];
  for (final row in rows) {
    for (var col = 0; col < cols; col++) {
      final code = col < row.length ? row.codeUnitAt(col) : 32;
      cells.add(
        TerminalCellData(
          code: code,
          fg: 0xffe0e0e0,
          bg: 0xff101010,
          flags: code == 32 ? 0 : 0x100,
        ),
      );
    }
  }
  return TerminalFrame(
    sessionId: 's1',
    revision: BigInt.zero,
    rows: rows.length,
    cols: cols,
    cursorRow: 0,
    cursorCol: 0,
    cursorVisible: true,
    scrollOffset: 0,
    maxScrollOffset: 0,
    viewportStart: 0,
    alternateScreen: false,
    bracketedPaste: false,
    mouseReporting: false,
    appCursorKeys: false,
    title: '',
    cwd: null,
    bellSeq: BigInt.zero,
    clipboardSeq: BigInt.zero,
    clipboardText: '',
    cursorColor: null,
    cells: cells,
    links: const [],
  );
}

void main() {
  setUp(TerminalSyntaxCache.debugClear);

  test('tokenizes terminal lines using the editor log rules', () {
    const line = 'ERROR failed "quoted value" 42 // note';
    final spans = TerminalSyntaxCache.tokenize(line);
    expect(
      spans.map((s) => s.kind).toList(),
      containsAll([
        SyntaxTokenKind.logError,
        SyntaxTokenKind.string,
        SyntaxTokenKind.number,
        SyntaxTokenKind.comment,
      ]),
    );
    expect(
      spans
          .where((s) => s.kind == SyntaxTokenKind.string)
          .map((s) => line.substring(s.start, s.end))
          .single,
      '"quoted value"',
    );
    final cached = TerminalSyntaxCache.tokenize(line);
    expect(identical(cached, spans), isTrue);
    expect(TerminalSyntaxCache.debugLength, 1);
  });

  test('colors only default-foreground cells and skips reverse/explicit', () {
    final palette = SyntaxPalette.of(Brightness.dark);
    final frame = _frame(['ERROR 123 WARN']);
    // Make 123 explicitly colored by clearing the default-fg marker.
    for (var col = 6; col < 9; col++) {
      final index = col;
      final cell = frame.cells[index];
      frame.cells[index] = TerminalCellData(
        code: cell.code,
        fg: cell.fg,
        bg: cell.bg,
        flags: cell.flags & ~0x100,
      );
    }
    // Reverse-video WARN uses the default fg as its background; leave it alone.
    for (var col = 10; col < 14; col++) {
      final cell = frame.cells[col];
      frame.cells[col] = TerminalCellData(
        code: cell.code,
        fg: cell.fg,
        bg: cell.bg,
        flags: cell.flags | 0x10,
      );
    }
    final overrides = terminalAutoForegrounds(frame, Brightness.dark);
    expect(overrides, isNotNull);
    final errorColor = palette.colorFor(SyntaxTokenKind.logError).toARGB32();
    expect(overrides![0], errorColor);
    expect(overrides[4], errorColor);
    expect(overrides[6], 0);
    expect(overrides[7], 0);
    expect(overrides[8], 0);
    expect(overrides[10], 0);
    expect(overrides[13], 0);
  });

  test('chooses a contrast palette from the terminal background', () {
    expect(terminalSyntaxBrightnessForBackground(0xff111111), Brightness.dark);
    expect(terminalSyntaxBrightnessForBackground(0xfff5f5f5), Brightness.light);
    final frame = _frame(['ERROR']);
    final dark = terminalAutoForegrounds(frame, Brightness.dark)!;
    final light = terminalAutoForegrounds(frame, Brightness.light)!;
    expect(dark[0], isNot(light[0]));
  });

  test('returns no overrides when all cells are already colored', () {
    final frame = _frame(['plain text']);
    for (var i = 0; i < frame.cells.length; i++) {
      final cell = frame.cells[i];
      frame.cells[i] = TerminalCellData(
        code: cell.code,
        fg: cell.fg,
        bg: cell.bg,
        flags: 0,
      );
    }
    expect(terminalAutoForegrounds(frame, Brightness.dark), isNull);
  });
}
