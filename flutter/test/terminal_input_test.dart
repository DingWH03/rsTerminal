import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/features/terminal/terminal_input.dart';

const _windows = TerminalInputPlatform(
  isWindows: true,
  isLinux: false,
  isMacOS: false,
  isWeb: false,
  isAndroid: false,
);
const _linux = TerminalInputPlatform(
  isWindows: false,
  isLinux: true,
  isMacOS: false,
  isWeb: false,
  isAndroid: false,
);
const _web = TerminalInputPlatform(
  isWindows: false,
  isLinux: false,
  isMacOS: false,
  isWeb: true,
  isAndroid: false,
);
const _android = TerminalInputPlatform(
  isWindows: false,
  isLinux: false,
  isMacOS: false,
  isWeb: false,
  isAndroid: true,
);

KeyDownEvent _down(LogicalKeyboardKey key, {String? character}) => KeyDownEvent(
  physicalKey: PhysicalKeyboardKey.keyA,
  logicalKey: key,
  character: character,
  timeStamp: Duration.zero,
);

KeyUpEvent _up(LogicalKeyboardKey key) => KeyUpEvent(
  physicalKey: PhysicalKeyboardKey.keyA,
  logicalKey: key,
  timeStamp: Duration.zero,
);

TextEditingValue _value(String text, {TextRange? composing}) =>
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
      composing: composing ?? TextRange.empty,
    );

void main() {
  test('Windows Backspace sends DEL directly and resets hidden IME state', () {
    final input = TerminalInputController(platform: _windows);
    final inserted = input.handleEditingValue(_value('中文'));
    expect(inserted.text, '中文');

    final backspace = input.handleKey(
      _down(LogicalKeyboardKey.backspace, character: '\b'),
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: true,
    );
    expect(backspace.result, KeyEventResult.handled);
    expect(backspace.bytes, [0x7f]);
    expect(backspace.resetIme, isTrue);
    expect(backspace.ensureIme, isFalse);
    expect(input.currentTextEditingValue, TextEditingValue.empty);
  });

  test('Windows Delete is encoded as CSI 3~ even with DEL character', () {
    final input = TerminalInputController(platform: _windows);
    final decision = input.handleKey(
      _down(LogicalKeyboardKey.delete, character: '\x7f'),
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: true,
    );
    expect(decision.result, KeyEventResult.handled);
    expect(decision.bytes, [0x1b, 0x5b, 0x33, 0x7e]);
    expect(decision.ensureIme, isFalse);
  });

  test(
    'Windows printable and AltGr keys go through TextInput when attached',
    () {
      final input = TerminalInputController(platform: _windows);
      final plain = input.handleKey(
        _down(LogicalKeyboardKey.keyA, character: 'a'),
        modifiers: const TerminalModifiers(),
        appCursorKeys: false,
        imeAttached: true,
      );
      expect(plain.result, KeyEventResult.ignored);
      expect(plain.ensureIme, isTrue);
      expect(plain.bytes, isNull);

      const altGr = TerminalModifiers(ctrl: true, alt: true, altGr: true);
      final composed = input.handleKey(
        _down(LogicalKeyboardKey.keyQ, character: '@'),
        modifiers: altGr,
        appCursorKeys: false,
        imeAttached: true,
      );
      expect(composed.result, KeyEventResult.ignored);
      expect(composed.ensureIme, isTrue);

      final fallback = input.handleKey(
        _down(LogicalKeyboardKey.keyQ, character: '@'),
        modifiers: altGr,
        appCursorKeys: false,
        imeAttached: false,
      );
      expect(fallback.result, KeyEventResult.handled);
      expect(fallback.bytes, [0x40]);
    },
  );

  test('Linux key release is passed to an attached IME', () {
    final input = TerminalInputController(platform: _linux);
    final attached = input.handleKey(
      _up(LogicalKeyboardKey.keyA),
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: true,
    );
    expect(attached.result, KeyEventResult.ignored);
    expect(attached.bytes, isNull);

    final detached = input.handleKey(
      _up(LogicalKeyboardKey.keyA),
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: false,
    );
    expect(detached.result, KeyEventResult.handled);
  });

  test('Web Backspace uses the hidden buffer only while it has text', () {
    final input = TerminalInputController(platform: _web);
    input.handleEditingValue(_value('中'));
    final buffered = input.handleKey(
      _down(LogicalKeyboardKey.backspace, character: '\b'),
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: true,
    );
    expect(buffered.result, KeyEventResult.ignored);
    expect(buffered.ensureIme, isTrue);

    input.resetImeState();
    final empty = input.handleKey(
      _down(LogicalKeyboardKey.backspace, character: '\b'),
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: true,
    );
    expect(empty.result, KeyEventResult.handled);
    expect(empty.bytes, [0x7f]);
  });

  test('Android composition and hardware keys are routed separately', () {
    final input = TerminalInputController(platform: _android);
    final composing = input.handleEditingValue(
      _value('中', composing: const TextRange(start: 0, end: 1)),
    );
    expect(composing.isEmpty, isTrue);
    final ignored = input.handleKey(
      _down(LogicalKeyboardKey.keyA, character: 'a'),
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: true,
    );
    expect(ignored.result, KeyEventResult.ignored);
    expect(ignored.ensureIme, isTrue);

    input.resetImeState();
    input.handleEditingValue(_value('中'));
    final backspace = input.handleKey(
      _down(LogicalKeyboardKey.backspace, character: '\x7f'),
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: true,
    );
    expect(backspace.result, KeyEventResult.handled);
    expect(backspace.bytes, [0x7f]);
    expect(backspace.resetIme, isTrue);

    final hardware = input.handleKey(
      _down(LogicalKeyboardKey.keyA, character: 'a'),
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: true,
    );
    expect(hardware.bytes, [0x61]);
  });

  test('IME edits diff committed text and count code points for deletion', () {
    final input = TerminalInputController(platform: _linux);
    final first = input.handleEditingValue(_value('中文'));
    expect(first.deletedRunes, 0);
    expect(first.text, '中文');

    final removed = input.handleEditingValue(_value('中'));
    expect(removed.deletedRunes, 1);
    expect(removed.text, isNull);

    input.resetImeState();
    input.handleEditingValue(_value('😀'));
    final emojiRemoved = input.handleEditingValue(_value(''));
    expect(emojiRemoved.deletedRunes, 1);
  });

  test('IME edits honor sticky modifiers and reset after newline', () {
    final input = TerminalInputController(platform: _linux);
    final shifted = input.handleEditingValue(
      _value('a'),
      modifiers: const TerminalModifiers(shift: true),
    );
    expect(shifted.bytes, [0x41]);
    expect(shifted.text, isNull);

    input.resetImeState();
    final newline = input.handleEditingValue(_value('x\n'));
    expect(newline.text, 'x');
    expect(newline.resetIme, isTrue);
    expect(input.currentTextEditingValue, TextEditingValue.empty);

    final next = input.handleEditingValue(_value('y'));
    expect(next.text, 'y');
    expect(next.deletedRunes, 0);
  });

  test('IME preedit text is exposed separately from committed text', () {
    final input = TerminalInputController(platform: _windows);
    final composing = input.handleEditingValue(
      _value('zhong', composing: const TextRange(start: 0, end: 5)),
    );
    expect(composing.isEmpty, isTrue);
    expect(input.composingText, 'zhong');

    final committed = input.handleEditingValue(_value('中'));
    expect(input.composingText, isEmpty);
    expect(committed.text, '中');
  });

  test('control keys clear buffered IME text before the next commit', () {
    final input = TerminalInputController(platform: _windows);
    input.handleEditingValue(_value('中'));
    final arrow = input.handleKey(
      _down(LogicalKeyboardKey.arrowUp),
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: true,
    );
    expect(arrow.bytes, [0x1b, 0x5b, 0x41]);
    expect(arrow.resetIme, isTrue);
    final next = input.handleEditingValue(_value('文'));
    expect(next.text, '文');
    expect(next.deletedRunes, 0);
  });

  test('virtual keyboard special keys share encoding and IME cleanup', () {
    final input = TerminalInputController(platform: _linux);
    input.handleEditingValue(_value('中'));
    final backspace = input.handleVirtualSpecialKey(
      LogicalKeyboardKey.backspace,
      modifiers: const TerminalModifiers(),
      appCursorKeys: true,
      imeAttached: true,
    );
    expect(backspace.bytes, [0x7f]);
    expect(backspace.resetIme, isTrue);
    expect(input.currentTextEditingValue, TextEditingValue.empty);

    final arrow = input.handleVirtualSpecialKey(
      LogicalKeyboardKey.arrowUp,
      modifiers: const TerminalModifiers(ctrl: true),
      appCursorKeys: true,
      imeAttached: true,
    );
    expect(arrow.bytes, [0x1b, 0x5b, ...'1;5A'.codeUnits]);
  });

  test('virtual keyboard text applies sticky modifiers and cleanup', () {
    final input = TerminalInputController(platform: _android);
    final plain = input.handleVirtualText(
      '中',
      modifiers: const TerminalModifiers(),
      imeAttached: true,
    );
    expect(plain.text, '中');
    expect(plain.bytes, isNull);

    input.handleEditingValue(_value('中'));
    final shifted = input.handleVirtualText(
      'a',
      modifiers: const TerminalModifiers(shift: true),
      imeAttached: true,
    );
    expect(shifted.bytes, [0x41]);
    expect(shifted.text, isNull);
    expect(shifted.resetIme, isTrue);

    final ctrl = input.handleVirtualText(
      'c',
      modifiers: const TerminalModifiers(ctrl: true),
      imeAttached: true,
    );
    expect(ctrl.bytes, [0x03]);
  });

  test('TextInput actions submit CR only on soft-keyboard platforms', () {
    final android = TerminalInputController(platform: _android);
    final submitted = android.handleTextInputAction(TextInputAction.done);
    expect(submitted.bytes, [0x0d]);
    expect(submitted.resetIme, isTrue);

    final windows = TerminalInputController(platform: _windows);
    final ignored = windows.handleTextInputAction(TextInputAction.done);
    expect(ignored.isEmpty, isTrue);
  });

  test('modifyOtherKeys, kitty keyboard, app keypad and F13-F24 encodings', () {
    final input = TerminalInputController(platform: _linux);
    final modify = input.handleKey(
      _down(LogicalKeyboardKey.keyA, character: 'a'),
      modifiers: const TerminalModifiers(ctrl: true),
      appCursorKeys: false,
      imeAttached: false,
      modifyOtherKeys: 2,
    );
    expect(modify.bytes, '\x1b[27;5;97~'.codeUnits);

    final kitty = input.handleKey(
      _down(LogicalKeyboardKey.keyA, character: 'a'),
      modifiers: const TerminalModifiers(ctrl: true),
      appCursorKeys: false,
      imeAttached: false,
      kittyKeyboard: 1,
    );
    expect(kitty.bytes, '\x1b[97;5u'.codeUnits);

    final kittyPress = input.handleKey(
      _down(LogicalKeyboardKey.keyA, character: 'a'),
      modifiers: const TerminalModifiers(ctrl: true),
      appCursorKeys: false,
      imeAttached: false,
      kittyKeyboard: 3,
    );
    expect(kittyPress.bytes, '\x1b[97;5:1u'.codeUnits);
    final release = input.handleKey(
      _up(LogicalKeyboardKey.keyA),
      modifiers: const TerminalModifiers(ctrl: true),
      appCursorKeys: false,
      imeAttached: false,
      kittyKeyboard: 3,
    );
    expect(release.bytes, '\x1b[97;5:3u'.codeUnits);

    final keypad = input.handleVirtualSpecialKey(
      LogicalKeyboardKey.numpad5,
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: false,
      appKeypad: true,
    );
    expect(keypad.bytes, [0x1b, 0x4f, 0x75]);
    final keypadOff = input.handleKey(
      _down(LogicalKeyboardKey.numpad5, character: '5'),
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: false,
    );
    expect(keypadOff.bytes, '5'.codeUnits);

    final f13 = input.handleVirtualSpecialKey(
      LogicalKeyboardKey.f13,
      modifiers: const TerminalModifiers(),
      appCursorKeys: false,
      imeAttached: false,
    );
    expect(f13.bytes, '\x1b[25~'.codeUnits);
    final f24 = input.handleVirtualSpecialKey(
      LogicalKeyboardKey.f24,
      modifiers: const TerminalModifiers(shift: true),
      appCursorKeys: false,
      imeAttached: false,
    );
    expect(f24.bytes, '\x1b[36;2~'.codeUnits);
  });
}
