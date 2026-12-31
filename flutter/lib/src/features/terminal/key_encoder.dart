import 'dart:convert';

import 'package:flutter/services.dart';

/// Whether [character] is printable text rather than a control character
/// (notably Backspace `\b` and Delete/DEL `\x7f`).
bool isPrintableTerminalText(String? character) {
  if (character == null || character.isEmpty) return false;
  final code = character.codeUnitAt(0);
  return code >= 0x20 && !(code >= 0x7f && code <= 0x9f);
}

/// Encodes Flutter hardware key events into xterm-compatible byte sequences.
class TerminalKeyEncoder {
  const TerminalKeyEncoder();

  Uint8List? encode(
    KeyEvent event, {
    required bool appCursorKeys,
    required bool ctrl,
    required bool alt,
    required bool shift,
    bool altGr = false,
    bool appKeypad = false,
    int modifyOtherKeys = 0,
    int kittyKeyboard = 0,
    bool meta = false,
  }) {
    final kittyRelease =
        event is KeyUpEvent && kittyKeyboard != 0 && (kittyKeyboard & 2) != 0;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent && !kittyRelease) {
      return null;
    }
    final key = event.logicalKey;

    if (kittyKeyboard != 0 && !altGr) {
      final kitty = _kittyEncode(
        event,
        key: key,
        ctrl: ctrl,
        alt: alt,
        shift: shift,
        meta: meta,
        kittyKeyboard: kittyKeyboard,
      );
      if (kitty != null) return Uint8List.fromList(kitty);
    }

    if (event is KeyUpEvent) return null;

    if (altGr) {
      // AltGr produces printable text (often via Ctrl+Alt on Windows); never
      // turn it into a control byte or prepend ESC for the Alt modifier.
      final composed = _printableCharacter(event, key: key, shift: shift);
      if (composed == null) return null;
      return Uint8List.fromList(utf8.encode(composed));
    }

    final special = _special(
      key,
      appCursorKeys: appCursorKeys,
      ctrl: ctrl,
      alt: alt,
      shift: shift,
      appKeypad: appKeypad,
    );
    if (special != null) return Uint8List.fromList(special);

    if (modifyOtherKeys > 0 && (ctrl || alt || meta)) {
      final codepoint = _baseCodepoint(event, key);
      if (codepoint != null) {
        final modifier =
            1 +
            (shift ? 1 : 0) +
            (alt ? 2 : 0) +
            (ctrl ? 4 : 0) +
            (meta ? 8 : 0);
        return Uint8List.fromList(utf8.encode('\x1b[27;$modifier;$codepoint~'));
      }
    }

    if (ctrl) {
      // Windows may report no printable character for Ctrl combinations;
      // derive the control byte from the logical key instead.
      final code = _ctrlByteFromKey(key) ?? _ctrlByteFromChar(event.character);
      if (code == null) return null;
      return Uint8List.fromList(alt ? [0x1b, code] : [code]);
    }

    final character = _printableCharacter(event, key: key, shift: shift);
    if (character == null) return null;

    final bytes = Uint8List.fromList(utf8.encode(character));
    return alt ? Uint8List.fromList([0x1b, ...bytes]) : bytes;
  }

  /// Encodes a non-printable key (used by the on-screen terminal keyboard)
  /// with the sticky Ctrl/Alt/Shift modifiers applied.
  Uint8List? encodeSpecialKey(
    LogicalKeyboardKey key, {
    required bool appCursorKeys,
    required bool ctrl,
    required bool alt,
    required bool shift,
    bool appKeypad = false,
    int kittyKeyboard = 0,
  }) {
    if (kittyKeyboard != 0) {
      final kitty = _kittyEncode(
        null,
        key: key,
        ctrl: ctrl,
        alt: alt,
        shift: shift,
        meta: false,
        kittyKeyboard: kittyKeyboard,
      );
      if (kitty != null) return Uint8List.fromList(kitty);
    }
    final special = _special(
      key,
      appCursorKeys: appCursorKeys,
      ctrl: ctrl,
      alt: alt,
      shift: shift,
      appKeypad: appKeypad,
    );
    return special == null ? null : Uint8List.fromList(special);
  }

  int? _baseCodepoint(KeyEvent? event, LogicalKeyboardKey key) {
    final base = _printableFromKey(key, shift: false);
    if (base != null) return base.runes.first;
    final character = event?.character;
    if (isPrintableTerminalText(character)) return character!.runes.first;
    return null;
  }

  int? _kittySpecialCode(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.escape) return 27;
    if (key == LogicalKeyboardKey.enter) return 13;
    if (key == LogicalKeyboardKey.tab) return 9;
    if (key == LogicalKeyboardKey.backspace) return 127;
    if (key == LogicalKeyboardKey.insert) return 57348;
    if (key == LogicalKeyboardKey.delete) return 57349;
    if (key == LogicalKeyboardKey.arrowLeft) return 57350;
    if (key == LogicalKeyboardKey.arrowRight) return 57351;
    if (key == LogicalKeyboardKey.arrowUp) return 57352;
    if (key == LogicalKeyboardKey.arrowDown) return 57353;
    if (key == LogicalKeyboardKey.pageUp) return 57354;
    if (key == LogicalKeyboardKey.pageDown) return 57355;
    if (key == LogicalKeyboardKey.home) return 57356;
    if (key == LogicalKeyboardKey.end) return 57357;
    if (key == LogicalKeyboardKey.capsLock) return 57358;
    const fkeys = [
      LogicalKeyboardKey.f1,
      LogicalKeyboardKey.f2,
      LogicalKeyboardKey.f3,
      LogicalKeyboardKey.f4,
      LogicalKeyboardKey.f5,
      LogicalKeyboardKey.f6,
      LogicalKeyboardKey.f7,
      LogicalKeyboardKey.f8,
      LogicalKeyboardKey.f9,
      LogicalKeyboardKey.f10,
      LogicalKeyboardKey.f11,
      LogicalKeyboardKey.f12,
      LogicalKeyboardKey.f13,
      LogicalKeyboardKey.f14,
      LogicalKeyboardKey.f15,
      LogicalKeyboardKey.f16,
      LogicalKeyboardKey.f17,
      LogicalKeyboardKey.f18,
      LogicalKeyboardKey.f19,
      LogicalKeyboardKey.f20,
      LogicalKeyboardKey.f21,
      LogicalKeyboardKey.f22,
      LogicalKeyboardKey.f23,
      LogicalKeyboardKey.f24,
    ];
    final fi = fkeys.indexOf(key);
    if (fi >= 0) return 57364 + fi;
    return null;
  }

  List<int>? _kittyEncode(
    KeyEvent? event, {
    required LogicalKeyboardKey key,
    required bool ctrl,
    required bool alt,
    required bool shift,
    required bool meta,
    required int kittyKeyboard,
  }) {
    final isRelease = event is KeyUpEvent;
    final eventType = event is KeyRepeatEvent ? 2 : (isRelease ? 3 : 1);
    if (isRelease && (kittyKeyboard & 2) == 0) return null;
    final special = _kittySpecialCode(key);
    final hasNonShiftMod = ctrl || alt || meta;
    final reportAll = (kittyKeyboard & 8) != 0;
    if (special == null && !hasNonShiftMod && !reportAll) {
      return null;
    }
    int? code = special ?? _baseCodepoint(event, key);
    if (code == null) return null;
    final modifier =
        1 + (shift ? 1 : 0) + (alt ? 2 : 0) + (ctrl ? 4 : 0) + (meta ? 8 : 0);
    final buffer = StringBuffer('\x1b[$code');
    if (modifier != 1 || (kittyKeyboard & 2) != 0) {
      buffer.write(';$modifier');
      if ((kittyKeyboard & 2) != 0) buffer.write(':$eventType');
    }
    buffer.write('u');
    return utf8.encode(buffer.toString());
  }

  String? _printableCharacter(
    KeyEvent event, {
    required LogicalKeyboardKey key,
    required bool shift,
  }) {
    final character = event.character;
    if (isPrintableTerminalText(character)) {
      return character;
    }
    return _printableFromKey(key, shift: shift);
  }

  int? _ctrlByteFromKey(LogicalKeyboardKey key) {
    if (key.keyId >= LogicalKeyboardKey.keyA.keyId &&
        key.keyId <= LogicalKeyboardKey.keyZ.keyId) {
      return key.keyId - LogicalKeyboardKey.keyA.keyId + 1;
    }
    if (key == LogicalKeyboardKey.space) return 0;
    if (key == LogicalKeyboardKey.bracketLeft) return 27;
    if (key == LogicalKeyboardKey.backslash) return 28;
    if (key == LogicalKeyboardKey.bracketRight) return 29;
    if (key == LogicalKeyboardKey.digit6) return 30;
    if (key == LogicalKeyboardKey.minus) return 31;
    return switch (key) {
      LogicalKeyboardKey.at => 0,
      LogicalKeyboardKey.caret => 30,
      LogicalKeyboardKey.underscore => 31,
      _ => null,
    };
  }

  int? _ctrlByteFromChar(String? character) {
    if (character == null || character.isEmpty) return null;
    final lower = character.toLowerCase();
    if (lower.length != 1) return null;
    final code = lower.codeUnitAt(0);
    if (code >= 0x61 && code <= 0x7a) return code - 0x60;
    if (code == 0x20 || code == 0x40) return 0;
    if (code == 0x5b) return 27;
    if (code == 0x5c) return 28;
    if (code == 0x5d) return 29;
    if (code == 0x5e) return 30;
    if (code == 0x5f) return 31;
    return null;
  }

  String? _printableFromKey(LogicalKeyboardKey key, {required bool shift}) {
    if (key.keyId >= LogicalKeyboardKey.keyA.keyId &&
        key.keyId <= LogicalKeyboardKey.keyZ.keyId) {
      final c = String.fromCharCode(
        0x61 + key.keyId - LogicalKeyboardKey.keyA.keyId,
      );
      return shift ? c.toUpperCase() : c;
    }
    if (key.keyId >= LogicalKeyboardKey.digit0.keyId &&
        key.keyId <= LogicalKeyboardKey.digit9.keyId) {
      final digit = key.keyId - LogicalKeyboardKey.digit0.keyId;
      if (!shift) return '$digit';
      return const [')', '!', '@', '#', r'$', '%', '^', '&', '*', '('][digit];
    }
    if (key.keyId >= LogicalKeyboardKey.numpad0.keyId &&
        key.keyId <= LogicalKeyboardKey.numpad9.keyId) {
      return '${key.keyId - LogicalKeyboardKey.numpad0.keyId}';
    }
    if (shift) {
      final shifted = switch (key) {
        LogicalKeyboardKey.period => '>',
        LogicalKeyboardKey.comma => '<',
        LogicalKeyboardKey.slash => '?',
        LogicalKeyboardKey.backslash => '|',
        LogicalKeyboardKey.minus => '_',
        LogicalKeyboardKey.equal => '+',
        LogicalKeyboardKey.semicolon => ':',
        LogicalKeyboardKey.quote => '"',
        LogicalKeyboardKey.bracketLeft => '{',
        LogicalKeyboardKey.bracketRight => '}',
        LogicalKeyboardKey.backquote => '~',
        _ => null,
      };
      if (shifted != null) return shifted;
    }
    return switch (key) {
      LogicalKeyboardKey.space => ' ',
      LogicalKeyboardKey.period => '.',
      LogicalKeyboardKey.comma => ',',
      LogicalKeyboardKey.slash => '/',
      LogicalKeyboardKey.backslash => '\\',
      LogicalKeyboardKey.minus => '-',
      LogicalKeyboardKey.equal => '=',
      LogicalKeyboardKey.semicolon => ';',
      LogicalKeyboardKey.quote => "'",
      LogicalKeyboardKey.bracketLeft => '[',
      LogicalKeyboardKey.bracketRight => ']',
      LogicalKeyboardKey.backquote => '`',
      LogicalKeyboardKey.numpadDecimal => '.',
      LogicalKeyboardKey.numpadDivide => '/',
      LogicalKeyboardKey.numpadMultiply => '*',
      LogicalKeyboardKey.numpadSubtract => '-',
      LogicalKeyboardKey.numpadAdd => '+',
      LogicalKeyboardKey.numpadEqual => '=',
      _ => null,
    };
  }

  List<int>? _special(
    LogicalKeyboardKey key, {
    required bool appCursorKeys,
    required bool ctrl,
    required bool alt,
    required bool shift,
    bool appKeypad = false,
  }) {
    final modified = ctrl || alt || shift;
    final modifier = 1 + (shift ? 1 : 0) + (alt ? 2 : 0) + (ctrl ? 4 : 0);

    if (appKeypad && !ctrl && !alt) {
      final keypad = _keypadSequence(key);
      if (keypad != null) return keypad;
    }

    List<int> csiCursor(int finalByte) {
      if (!modified) {
        return appCursorKeys
            ? [0x1b, 0x4f, finalByte]
            : [0x1b, 0x5b, finalByte];
      }
      return [0x1b, 0x5b, ...'1;$modifier'.codeUnits, finalByte];
    }

    List<int> csiTilde(int code) {
      if (!modified) return [0x1b, 0x5b, ...'$code~'.codeUnits];
      return [0x1b, 0x5b, ...'$code;$modifier~'.codeUnits];
    }

    if (key == LogicalKeyboardKey.numpadEnter) {
      if (appKeypad && !ctrl && !alt) return [0x1b, 0x4f, 0x4d];
      return alt ? [0x1b, 0x0d] : [0x0d];
    }
    if (key == LogicalKeyboardKey.enter) {
      return alt ? [0x1b, 0x0d] : [0x0d];
    }
    if (key == LogicalKeyboardKey.tab) {
      final sequence = shift ? [0x1b, 0x5b, 0x5a] : [0x09];
      return alt ? [0x1b, ...sequence] : sequence;
    }
    if (key == LogicalKeyboardKey.backspace) {
      final byte = ctrl ? 0x08 : 0x7f;
      return alt ? [0x1b, byte] : [byte];
    }
    if (key == LogicalKeyboardKey.escape) {
      return alt ? [0x1b, 0x1b] : [0x1b];
    }
    if (key == LogicalKeyboardKey.delete) return csiTilde(3);
    if (key == LogicalKeyboardKey.insert) return csiTilde(2);
    if (key == LogicalKeyboardKey.home) {
      if (!modified) return [0x1b, 0x5b, 0x48];
      return [0x1b, 0x5b, ...'1;${modifier}H'.codeUnits];
    }
    if (key == LogicalKeyboardKey.end) {
      if (!modified) return [0x1b, 0x5b, 0x46];
      return [0x1b, 0x5b, ...'1;${modifier}F'.codeUnits];
    }
    if (key == LogicalKeyboardKey.pageUp) return csiTilde(5);
    if (key == LogicalKeyboardKey.pageDown) return csiTilde(6);
    if (key == LogicalKeyboardKey.arrowUp) return csiCursor(0x41);
    if (key == LogicalKeyboardKey.arrowDown) return csiCursor(0x42);
    if (key == LogicalKeyboardKey.arrowRight) return csiCursor(0x43);
    if (key == LogicalKeyboardKey.arrowLeft) return csiCursor(0x44);
    final f = _functionKey(key, modified: modified, modifier: modifier);
    if (f != null) return f;
    return null;
  }

  List<int>? _keypadSequence(LogicalKeyboardKey key) {
    if (key.keyId >= LogicalKeyboardKey.numpad0.keyId &&
        key.keyId <= LogicalKeyboardKey.numpad9.keyId) {
      final digit = key.keyId - LogicalKeyboardKey.numpad0.keyId;
      return [0x1b, 0x4f, 0x70 + digit];
    }
    if (key == LogicalKeyboardKey.numpadDecimal) return [0x1b, 0x4f, 0x6e];
    if (key == LogicalKeyboardKey.numpadDivide) return [0x1b, 0x4f, 0x6f];
    if (key == LogicalKeyboardKey.numpadMultiply) return [0x1b, 0x4f, 0x6a];
    if (key == LogicalKeyboardKey.numpadSubtract) return [0x1b, 0x4f, 0x6d];
    if (key == LogicalKeyboardKey.numpadAdd) return [0x1b, 0x4f, 0x6b];
    return null;
  }

  List<int>? _functionKey(
    LogicalKeyboardKey key, {
    required bool modified,
    required int modifier,
  }) {
    const keys = [
      LogicalKeyboardKey.f1,
      LogicalKeyboardKey.f2,
      LogicalKeyboardKey.f3,
      LogicalKeyboardKey.f4,
      LogicalKeyboardKey.f5,
      LogicalKeyboardKey.f6,
      LogicalKeyboardKey.f7,
      LogicalKeyboardKey.f8,
      LogicalKeyboardKey.f9,
      LogicalKeyboardKey.f10,
      LogicalKeyboardKey.f11,
      LogicalKeyboardKey.f12,
      LogicalKeyboardKey.f13,
      LogicalKeyboardKey.f14,
      LogicalKeyboardKey.f15,
      LogicalKeyboardKey.f16,
      LogicalKeyboardKey.f17,
      LogicalKeyboardKey.f18,
      LogicalKeyboardKey.f19,
      LogicalKeyboardKey.f20,
      LogicalKeyboardKey.f21,
      LogicalKeyboardKey.f22,
      LogicalKeyboardKey.f23,
      LogicalKeyboardKey.f24,
    ];
    final index = keys.indexOf(key);
    if (index < 0) return null;
    final n = index + 1;
    if (n <= 4) {
      if (modified) {
        final finalByte = String.fromCharCode(0x50 + n - 1);
        return [0x1b, 0x5b, ...'1;$modifier$finalByte'.codeUnits];
      }
      return [0x1b, 0x4f, 0x50 + n - 1];
    }
    final code = n <= 10 ? n + 10 : (n == 11 ? 23 : (n == 12 ? 24 : n + 12));
    if (!modified) return [0x1b, 0x5b, ...'$code~'.codeUnits];
    return [0x1b, 0x5b, ...'$code;$modifier~'.codeUnits];
  }
}

/// Encodes committed text (IME / on-screen keyboard) while applying the
/// virtual keyboard's sticky modifiers. This deliberately bypasses the
/// application shortcut registry: screen-keyboard input always goes to the
/// terminal.
Uint8List? encodeTerminalText(
  String text, {
  bool ctrl = false,
  bool alt = false,
  bool shift = false,
}) {
  if (text.isEmpty) return null;
  final out = <int>[];
  for (final rune in text.runes) {
    var ch = String.fromCharCode(rune);
    if (shift && ch.length == 1) {
      final code = ch.codeUnitAt(0);
      if (code >= 0x61 && code <= 0x7a) {
        ch = ch.toUpperCase();
      }
    }
    if (ctrl) {
      final mapped = _ctrlByte(ch);
      if (mapped != null) {
        if (alt) out.add(0x1b);
        out.add(mapped);
        continue;
      }
      // Keep un-mappable characters out of control sequences.
      continue;
    }
    if (alt) out.add(0x1b);
    out.addAll(utf8.encode(ch));
  }
  return out.isEmpty ? null : Uint8List.fromList(out);
}

int? _ctrlByte(String ch) {
  if (ch.length != 1) return null;
  final lower = ch.toLowerCase();
  final code = lower.codeUnitAt(0);
  if (code >= 0x61 && code <= 0x7a) return code - 0x60;
  if (code == 0x20 || code == 0x40) return 0;
  return switch (code) {
    0x5b => 27,
    0x5c => 28,
    0x5d => 29,
    0x5e => 30,
    0x5f => 31,
    _ => null,
  };
}
