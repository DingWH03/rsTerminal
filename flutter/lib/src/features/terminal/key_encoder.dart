import 'dart:convert';

import 'package:flutter/services.dart';

/// Encodes Flutter hardware key events into xterm-compatible byte sequences.
class TerminalKeyEncoder {
  const TerminalKeyEncoder();

  Uint8List? encode(
    KeyEvent event, {
    required bool appCursorKeys,
    required bool ctrl,
    required bool alt,
    required bool shift,
  }) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return null;
    final key = event.logicalKey;

    // Custom shortcuts handled by the shell.
    if (ctrl && shift && key == LogicalKeyboardKey.keyC) return null;
    if (ctrl && shift && key == LogicalKeyboardKey.keyV) return null;

    final special = _special(key, appCursorKeys: appCursorKeys, shift: shift);
    if (special != null) {
      return Uint8List.fromList(alt ? [0x1b, ...special] : special);
    }

    final character = event.character;
    if (character == null || character.isEmpty) return null;
    if (character.codeUnitAt(0) < 0x20) return null;

    if (ctrl) {
      final lower = character.toLowerCase();
      if (lower.length == 1) {
        final code = lower.codeUnitAt(0);
        if (code >= 0x61 && code <= 0x7a) {
          return Uint8List.fromList([code - 0x60]);
        }
        if (code == 0x20 || code == 0x40) {
          return Uint8List.fromList([0]);
        }
        if (code == 0x5b) return Uint8List.fromList([27]);
        if (code == 0x5c) return Uint8List.fromList([28]);
        if (code == 0x5d) return Uint8List.fromList([29]);
        if (code == 0x5e) return Uint8List.fromList([30]);
        if (code == 0x5f) return Uint8List.fromList([31]);
      }
      return null;
    }

    final bytes = Uint8List.fromList(utf8.encode(character));
    return alt ? Uint8List.fromList([0x1b, ...bytes]) : bytes;
  }

  List<int>? _special(
    LogicalKeyboardKey key, {
    required bool appCursorKeys,
    required bool shift,
  }) {
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      return [0x0d];
    }
    if (key == LogicalKeyboardKey.tab) {
      return shift ? [0x1b, 0x5b, 0x5a] : [0x09];
    }
    if (key == LogicalKeyboardKey.backspace) return [0x7f];
    if (key == LogicalKeyboardKey.escape) return [0x1b];
    if (key == LogicalKeyboardKey.delete) return [0x1b, 0x5b, 0x33, 0x7e];
    if (key == LogicalKeyboardKey.insert) return [0x1b, 0x5b, 0x32, 0x7e];
    if (key == LogicalKeyboardKey.home) return [0x1b, 0x5b, 0x48];
    if (key == LogicalKeyboardKey.end) return [0x1b, 0x5b, 0x46];
    if (key == LogicalKeyboardKey.pageUp) return [0x1b, 0x5b, 0x35, 0x7e];
    if (key == LogicalKeyboardKey.pageDown) return [0x1b, 0x5b, 0x36, 0x7e];
    if (key == LogicalKeyboardKey.arrowUp) {
      return appCursorKeys ? [0x1b, 0x4f, 0x41] : [0x1b, 0x5b, 0x41];
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      return appCursorKeys ? [0x1b, 0x4f, 0x42] : [0x1b, 0x5b, 0x42];
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      return appCursorKeys ? [0x1b, 0x4f, 0x43] : [0x1b, 0x5b, 0x43];
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      return appCursorKeys ? [0x1b, 0x4f, 0x44] : [0x1b, 0x5b, 0x44];
    }
    final f = _functionKey(key);
    if (f != null) return f;
    return null;
  }

  List<int>? _functionKey(LogicalKeyboardKey key) {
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
    ];
    final index = keys.indexOf(key);
    if (index < 0) return null;
    final n = index + 1;
    if (n <= 4) return [0x1b, 0x4f, 0x50 + n - 1];
    if (n <= 10) return [0x1b, 0x5b, ...('${n + 10}~').codeUnits];
    return [0x1b, 0x5b, ...('${n + 12}~').codeUnits];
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
