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
    });
    expect(frame.sessionId, 's1');
    expect(frame.revision, BigInt.from(42));
    expect(frame.cells, hasLength(2));
    expect(frame.cells[0].code, 65);
    expect(frame.cells[1].fg, 0xff111213);
    expect(frame.cells[1].flags, 0x180);
    expect(frame.links.single.url, 'https://example.com');
  });
}
