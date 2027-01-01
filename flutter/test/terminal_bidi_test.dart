import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/features/terminal/terminal_bidi.dart';
import 'package:rsterm/src/rust/api/types.dart';

TerminalFrame _frameWithBidi({
  int rows = 1,
  int cols = 6,
  required TerminalBidiRowData row,
}) {
  return TerminalFrame(
    sessionId: 's1',
    revision: BigInt.zero,
    rows: rows,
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
    mouseReportClicks: false,
    mouseReportDrag: false,
    mouseReportMotion: false,
    mouseEncoding: 0,
    focusReporting: false,
    appCursorKeys: false,
    appKeypad: false,
    modifyOtherKeys: 0,
    kittyKeyboard: 0,
    cursorStyle: 0,
    pointerShape: '',
    notificationSeq: BigInt.zero,
    notificationTitle: '',
    notificationBody: '',
    title: '',
    cwd: null,
    bellSeq: BigInt.zero,
    clipboardSeq: BigInt.zero,
    clipboardText: '',
    cursorColor: null,
    cells: List.generate(
      rows * cols,
      (_) => const TerminalCellData(
        code: 32,
        fg: 0xffeeeeee,
        bg: 0xff111111,
        flags: 0,
        grapheme: 0,
        underlineColor: 0,
      ),
    ),
    links: const [],
    clusters: const [],
    images: const [],
    bidiRows: [row],
  );
}

void main() {
  final rtlRow = TerminalBidiRowData(
    row: 0,
    visualToLogical: Uint32List.fromList([3, 2, 1, 0, 4, 5]),
    logicalToVisual: Uint32List.fromList([3, 2, 1, 0, 4, 5]),
    runs: [
      TerminalBidiRunData(startCol: 0, cols: 4, visualCol: 0, level: 1),
      TerminalBidiRunData(startCol: 4, cols: 2, visualCol: 4, level: 0),
    ],
  );

  test('maps visual clicks to logical cells and back on RTL rows', () {
    final frame = _frameWithBidi(row: rtlRow);
    expect(frame.logicalColForVisual(0, 0), 3);
    expect(frame.logicalColForVisual(0, 1), 2);
    expect(frame.logicalColForVisual(0, 3), 0);
    expect(frame.logicalColForVisual(0, 5), 5);
    expect(frame.visualColForLogical(0, 0), 3);
    expect(frame.visualColForLogical(0, 2), 1);
    expect(frame.visualColForLogical(0, 5), 5);
  });

  test('maps logical selection and search spans to visual columns', () {
    final frame = _frameWithBidi(row: rtlRow);
    // Selecting logical cell 0 alone highlights the rightmost RTL cell.
    expect(frame.visualSpansForLogicalRange(0, 0, 0), [(3, 3)]);
    // Logical range 0..1 is visual 2..3.
    expect(frame.visualSpansForLogicalRange(0, 0, 1), [(2, 3)]);
    // Search span with exclusive length maps identically.
    expect(frame.visualSpansForLogicalSpan(0, 0, 2), [(2, 3)]);
    // LTR tail stays contiguous and separate from the RTL run.
    expect(frame.visualSpansForLogicalRange(0, 0, 5), [(0, 5)]);
    expect(frame.logicalColForVisual(0, 5), 5);
  });

  test('non-contiguous visual spans are returned for mixed RTL/LTR ranges', () {
    final mixed = TerminalBidiRowData(
      row: 0,
      visualToLogical: Uint32List.fromList([5, 4, 3, 2, 1, 0, 6, 7]),
      logicalToVisual: Uint32List.fromList([5, 4, 3, 2, 1, 0, 6, 7]),
      runs: [
        TerminalBidiRunData(startCol: 0, cols: 6, visualCol: 0, level: 1),
        TerminalBidiRunData(startCol: 6, cols: 2, visualCol: 6, level: 0),
      ],
    );
    final frame = _frameWithBidi(cols: 8, row: mixed);
    expect(frame.visualSpansForLogicalRange(0, 0, 1), [(4, 5)]);
    expect(frame.visualSpansForLogicalRange(0, 4, 7), [(0, 1), (6, 7)]);
    expect(frame.visualSpansForLogicalSpan(0, 4, 4), [(0, 1), (6, 7)]);
    expect(frame.visualColForLogical(0, 5), 0);
    expect(frame.logicalColForVisual(0, 0), 5);
  });

  test('rows without bidi layout keep direct column mapping', () {
    final frame = _frameWithBidi(
      row: TerminalBidiRowData(
        row: 0,
        visualToLogical: Uint32List.fromList([0, 1, 2, 3, 4, 5]),
        logicalToVisual: Uint32List.fromList([0, 1, 2, 3, 4, 5]),
        runs: const [],
      ),
    );
    expect(frame.logicalColForVisual(0, 2), 2);
    expect(frame.visualColForLogical(0, 2), 2);
    expect(frame.visualSpansForLogicalRange(0, 1, 3), [(1, 3)]);
  });
}
