import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/features/terminal/key_encoder.dart';

KeyDownEvent _key(LogicalKeyboardKey key, String? character) => KeyDownEvent(
  physicalKey: PhysicalKeyboardKey.keyC,
  logicalKey: key,
  character: character,
  timeStamp: Duration.zero,
);

void main() {
  const encoder = TerminalKeyEncoder();

  test('Ctrl+letter becomes a control byte', () {
    final bytes = encoder.encode(
      _key(LogicalKeyboardKey.keyC, 'c'),
      appCursorKeys: false,
      ctrl: true,
      alt: false,
      shift: false,
    );
    expect(bytes, [3]);
  });

  test('Ctrl+letter works when Windows omits the character', () {
    final bytes = encoder.encode(
      _key(LogicalKeyboardKey.keyC, null),
      appCursorKeys: false,
      ctrl: true,
      alt: false,
      shift: false,
    );
    expect(bytes, [3]);
    final control = encoder.encode(
      _key(LogicalKeyboardKey.keyC, '\u0003'),
      appCursorKeys: false,
      ctrl: true,
      alt: false,
      shift: false,
    );
    expect(control, [3]);
  });

  test('Alt prefixes ESC', () {
    final bytes = encoder.encode(
      _key(LogicalKeyboardKey.keyA, 'a'),
      appCursorKeys: false,
      ctrl: false,
      alt: true,
      shift: false,
    );
    expect(bytes, [0x1b, 0x61]);
  });

  test('application cursor keys use SS3', () {
    final bytes = encoder.encode(
      _key(LogicalKeyboardKey.arrowUp, null),
      appCursorKeys: true,
      ctrl: false,
      alt: false,
      shift: false,
    );
    expect(bytes, [0x1b, 0x4f, 0x41]);
  });

  test('modified navigation and function keys use xterm CSI', () {
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.arrowUp, null),
        appCursorKeys: true,
        ctrl: false,
        alt: false,
        shift: true,
      ),
      [0x1b, 0x5b, ...'1;2A'.codeUnits],
    );
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.arrowRight, null),
        appCursorKeys: false,
        ctrl: true,
        alt: false,
        shift: false,
      ),
      [0x1b, 0x5b, ...'1;5C'.codeUnits],
    );
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.arrowLeft, null),
        appCursorKeys: false,
        ctrl: false,
        alt: true,
        shift: false,
      ),
      [0x1b, 0x5b, ...'1;3D'.codeUnits],
    );
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.delete, null),
        appCursorKeys: false,
        ctrl: true,
        alt: false,
        shift: false,
      ),
      [0x1b, 0x5b, ...'3;5~'.codeUnits],
    );
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.home, null),
        appCursorKeys: false,
        ctrl: false,
        alt: false,
        shift: true,
      ),
      [0x1b, 0x5b, ...'1;2H'.codeUnits],
    );
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.f1, null),
        appCursorKeys: false,
        ctrl: false,
        alt: false,
        shift: true,
      ),
      [0x1b, 0x5b, ...'1;2P'.codeUnits],
    );
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.f5, null),
        appCursorKeys: false,
        ctrl: true,
        alt: false,
        shift: false,
      ),
      [0x1b, 0x5b, ...'15;5~'.codeUnits],
    );
  });

  test('control characters are not treated as printable text', () {
    expect(isPrintableTerminalText('\x08'), isFalse);
    expect(isPrintableTerminalText('\x7f'), isFalse);
    expect(isPrintableTerminalText('\x9f'), isFalse);
    expect(isPrintableTerminalText('a'), isTrue);
    expect(isPrintableTerminalText('中'), isTrue);
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.delete, '\x7f'),
        appCursorKeys: false,
        ctrl: false,
        alt: false,
        shift: false,
      ),
      [0x1b, 0x5b, 0x33, 0x7e],
    );
  });

  test('Tab, Backspace and Ctrl+Shift shortcuts encode normally', () {
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.tab, null),
        appCursorKeys: false,
        ctrl: false,
        alt: false,
        shift: true,
      ),
      [0x1b, 0x5b, 0x5a],
    );
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.backspace, null),
        appCursorKeys: false,
        ctrl: true,
        alt: false,
        shift: false,
      ),
      [0x08],
    );
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.keyC, 'C'),
        appCursorKeys: false,
        ctrl: true,
        alt: false,
        shift: true,
      ),
      [3],
    );
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.keyV, 'V'),
        appCursorKeys: false,
        ctrl: true,
        alt: false,
        shift: true,
      ),
      [0x16],
    );
  });

  test('AltGr composition bypasses Ctrl/Alt control encoding', () {
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.keyQ, '@'),
        appCursorKeys: false,
        ctrl: true,
        alt: true,
        shift: false,
        altGr: true,
      ),
      [0x40],
    );
  });

  test('missing characters fall back to shifted and numpad keys', () {
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.digit1, null),
        appCursorKeys: false,
        ctrl: false,
        alt: false,
        shift: true,
      ),
      '!'.codeUnits,
    );
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.bracketLeft, null),
        appCursorKeys: false,
        ctrl: false,
        alt: false,
        shift: true,
      ),
      '{'.codeUnits,
    );
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.numpad5, null),
        appCursorKeys: false,
        ctrl: false,
        alt: false,
        shift: false,
      ),
      '5'.codeUnits,
    );
    expect(
      encoder.encode(
        _key(LogicalKeyboardKey.numpadAdd, null),
        appCursorKeys: false,
        ctrl: false,
        alt: false,
        shift: false,
      ),
      '+'.codeUnits,
    );
  });

  test('text encoding applies sticky modifiers', () {
    expect(encodeTerminalText('c', ctrl: true), [3]);
    expect(encodeTerminalText('a', alt: true), [0x1b, 0x61]);
    expect(encodeTerminalText('a', shift: true), [0x41]);
    expect(encodeTerminalText('!', shift: true), [0x21]);
    expect(encodeTerminalText('c', ctrl: true, alt: true), [0x1b, 3]);
  });
}
