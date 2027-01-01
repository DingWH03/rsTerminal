import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/terminal_frame_wire.dart';

void main() {
  test('decodes compact columnar terminal frames', () {
    final frame = decodeWebTerminalFrame({
      'sessionId': 's1',
      'revision': 42,
      'rows': 1,
      'cols': 2,
      'cursorRow': 0,
      'cursorCol': 1,
      'cursorVisible': true,
      'scrollOffset': 0,
      'maxScrollOffset': 3,
      'viewportStart': 1,
      'alternateScreen': false,
      'bracketedPaste': true,
      'mouseReporting': false,
      'appCursorKeys': false,
      'title': 'shell',
      'cwd': '/tmp',
      'bellSeq': 2,
      'clipboardSeq': 0,
      'clipboardText': '',
      'cursorColor': 0xff112233,
      'cells': {
        'codes': [65, 66],
        'fgs': [0xff010203, 0xff111213],
        'bgs': [0xff000000, 0xff222222],
        'flags': [0x100, 0x180],
      },
      'links': [
        {'row': 0, 'col': 0, 'length': 1, 'url': 'https://example.com'},
      ],
      'images': [
        {'id': 3, 'imageId': 9, 'row': 1, 'col': 2, 'cols': 4, 'rows': 2},
      ],
      'bidiRows': [
        {
          'row': 0,
          'visualToLogical': [3, 2, 1, 0],
          'logicalToVisual': [3, 2, 1, 0],
          'runs': [
            {'startCol': 0, 'cols': 4, 'visualCol': 0, 'level': 1},
          ],
        },
      ],
    });
    expect(frame.sessionId, 's1');
    expect(frame.revision, BigInt.from(42));
    expect(frame.usesColumnarCells, isTrue);
    expect(frame.cells, hasLength(2));
    expect(frame.cellCodeAt(0), 65);
    expect(frame.cellFgAt(1), 0xff111213);
    expect(frame.cellFlagsAt(1), 0x180);
    // Legacy list indexing still materializes a compatible cell on demand.
    expect(frame.cells[0].code, 65);
    expect(frame.cells[1].fg, 0xff111213);
    expect(frame.cells[1].flags, 0x180);
    expect(frame.links.single.url, 'https://example.com');
    expect(frame.images.single.id, 3);
    expect(frame.images.single.imageId, 9);
    expect(frame.images.single.cols, 4);
    expect(frame.bidiRows.single.row, 0);
    expect(frame.bidiRows.single.visualToLogical, [3, 2, 1, 0]);
    expect(frame.bidiRows.single.logicalToVisual, [3, 2, 1, 0]);
    expect(frame.bidiRows.single.runs.single.startCol, 0);
    expect(frame.bidiRows.single.runs.single.cols, 4);
    expect(frame.bidiRows.single.runs.single.visualCol, 0);
    expect(frame.bidiRows.single.runs.single.level, 1);
  });

  test('handles missing/short columns and legacy object cells', () {
    final frame = decodeWebTerminalFrame({
      'sessionId': 's2',
      'revision': 1,
      'rows': 1,
      'cols': 3,
      'cells': {
        'codes': [65, 0x4e2d],
        'fgs': [1],
        // bgs/flags missing
      },
      'links': [],
    });
    expect(frame.usesColumnarCells, isTrue);
    expect(frame.cells, hasLength(2));
    expect(frame.cellCodeAt(1), 0x4e2d);
    expect(frame.cellBgAt(1), 0);
    expect(frame.cellCodeAt(99), 0);

    final legacy = decodeWebTerminalFrame({
      'sessionId': 'legacy',
      'revision': 2,
      'rows': 1,
      'cols': 1,
      'cells': [
        {'code': 66, 'fg': 7, 'bg': 8, 'flags': 9},
      ],
      'links': [],
    });
    expect(legacy.usesColumnarCells, isFalse);
    expect(legacy.cells.single.code, 66);
    expect(legacy.cellFgAt(0), 7);
  });

  test('decodes an 80x200 compact frame without eager cell objects', () {
    const count = 80 * 200;
    final codes = List<int>.filled(count, 65);
    final fgs = List<int>.filled(count, 0xff010203);
    final bgs = List<int>.filled(count, 0xff000000);
    final flags = List<int>.filled(count, 0x100);
    final raw = {
      'sessionId': 'big',
      'revision': 9,
      'rows': 80,
      'cols': 200,
      'cells': {'codes': codes, 'fgs': fgs, 'bgs': bgs, 'flags': flags},
      'links': [],
    };
    final watch = Stopwatch()..start();
    final frame = decodeWebTerminalFrame(raw);
    watch.stop();
    // ignore: avoid_print
    print('80x200 Dart columnar decode: ${watch.elapsedMicroseconds} us');
    expect(frame.usesColumnarCells, isTrue);
    expect(frame.cells, hasLength(count));
    expect(frame.cellFgAt(count - 1), 0xff010203);
  });
}
