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

  test('text encoding applies sticky modifiers', () {
    expect(encodeTerminalText('c', ctrl: true), [3]);
    expect(encodeTerminalText('a', alt: true), [0x1b, 0x61]);
    expect(encodeTerminalText('a', shift: true), [0x41]);
    expect(encodeTerminalText('!', shift: true), [0x21]);
    expect(encodeTerminalText('c', ctrl: true, alt: true), [0x1b, 3]);
  });
}
