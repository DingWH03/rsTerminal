import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/platform_info.dart';
import 'key_encoder.dart';

/// Platform input capabilities used by the terminal key/IME router.
class TerminalInputPlatform {
  const TerminalInputPlatform({
    required this.isWindows,
    required this.isLinux,
    required this.isMacOS,
    required this.isWeb,
    required this.isAndroid,
  });

  factory TerminalInputPlatform.current() => TerminalInputPlatform(
    isWindows: appIsWindows,
    isLinux: appIsLinux,
    isMacOS: appIsMacOS,
    isWeb: appIsWeb,
    isAndroid: appIsAndroid,
  );

  final bool isWindows;
  final bool isLinux;
  final bool isMacOS;
  final bool isWeb;
  final bool isAndroid;

  bool get supportsIme => isAndroid || isWindows || isLinux || isMacOS || isWeb;

  /// Desktop-like text input where printable keys are delivered through
  /// [TerminalInputController.handleEditingValue].
  bool get hardwareIme => isWindows || isLinux || isMacOS || isWeb;
}

/// Immutable keyboard modifier snapshot with AltGr resolved.
class TerminalModifiers {
  const TerminalModifiers({
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
    this.meta = false,
    this.altGr = false,
  });

  factory TerminalModifiers.capture(HardwareKeyboard keyboard) {
    final ctrl = keyboard.isControlPressed;
    final alt = keyboard.isAltPressed;
    final altGr =
        keyboard.isLogicalKeyPressed(LogicalKeyboardKey.altGraph) ||
        (ctrl &&
            alt &&
            keyboard.isPhysicalKeyPressed(PhysicalKeyboardKey.altRight));
    return TerminalModifiers(
      ctrl: ctrl,
      alt: alt,
      shift: keyboard.isShiftPressed,
      meta: keyboard.isMetaPressed,
      altGr: altGr,
    );
  }

  final bool ctrl;
  final bool alt;
  final bool shift;
  final bool meta;
  final bool altGr;

  bool get plain => !ctrl && !alt && !meta;
}

/// Result of routing one hardware key event.
class TerminalKeyDecision {
  const TerminalKeyDecision({
    required this.result,
    this.bytes,
    this.ensureIme = false,
    this.resetIme = false,
  });

  final KeyEventResult result;
  final Uint8List? bytes;
  final bool ensureIme;
  final bool resetIme;
}

/// Result of reconciling a TextInput update with the last synced terminal text.
class TerminalImeChange {
  const TerminalImeChange({
    this.deletedRunes = 0,
    this.text,
    this.bytes,
    this.resetIme = false,
  });

  final int deletedRunes;
  final String? text;
  final Uint8List? bytes;
  final bool resetIme;

  bool get isEmpty =>
      deletedRunes == 0 && text == null && bytes == null && !resetIme;
}

class TerminalImeState {
  TextEditingValue _value = TextEditingValue.empty;
  String _syncedText = '';
  bool _composing = false;

  TextEditingValue get value => _value;
  String get syncedText => _syncedText;
  bool get composing => _composing;
  bool get hasBufferedText =>
      _syncedText.isNotEmpty || _value.text.isNotEmpty || _composing;

  void reset() {
    _value = TextEditingValue.empty;
    _syncedText = '';
    _composing = false;
  }
}

/// Single place that decides how terminal input is routed.
///
/// Hardware keys, IME text updates, shortcut interception, hidden-input buffer
/// syncing and control-character handling live here so platform branches do not
/// leak into the widget and can be unit-tested directly.
class TerminalInputController {
  TerminalInputController({required this.platform});

  static const _encoder = TerminalKeyEncoder();

  final TerminalInputPlatform platform;
  final TerminalImeState ime = TerminalImeState();

  TextEditingValue get currentTextEditingValue => ime.value;

  /// The uncommitted IME preedit text, suitable for a UI preview.
  String get composingText {
    if (!ime.composing) return '';
    final value = ime.value;
    final range = value.composing;
    if (!range.isValid) return '';
    final start = range.start.clamp(0, value.text.length);
    final end = range.end.clamp(start, value.text.length);
    final text = value.text.substring(start, end);
    return text.trim().isEmpty ? '' : text;
  }

  void resetImeState() => ime.reset();

  /// Routes a hardware key event after application shortcuts and disconnected
  /// session actions have been handled by the caller.
  TerminalKeyDecision handleKey(
    KeyEvent event, {
    required TerminalModifiers modifiers,
    required bool appCursorKeys,
    required bool imeAttached,
    bool appKeypad = false,
    int modifyOtherKeys = 0,
    int kittyKeyboard = 0,
  }) {
    final kittyKeyUp =
        event is KeyUpEvent && kittyKeyboard != 0 && (kittyKeyboard & 2) != 0;
    if ((platform.isLinux || platform.isMacOS) &&
        event is KeyUpEvent &&
        imeAttached &&
        !kittyKeyUp) {
      // GTK/macOS input methods expect matching release events too.
      return const TerminalKeyDecision(result: KeyEventResult.ignored);
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent && !kittyKeyUp) {
      return const TerminalKeyDecision(result: KeyEventResult.handled);
    }

    final key = event.logicalKey;
    final textInputModifier = modifiers.plain || modifiers.altGr;

    if (platform.supportsIme && ime.composing && textInputModifier) {
      return TerminalKeyDecision(
        result: imeAttached ? KeyEventResult.ignored : KeyEventResult.handled,
        ensureIme: true,
      );
    }

    var ensureIme = false;
    if (platform.hardwareIme && textInputModifier) {
      // Web edits through its hidden input buffer for Backspace when it holds
      // text. Windows/Linux/macOS always send DEL directly and reset the hidden
      // IME buffer afterwards.
      if (platform.isWeb &&
          modifiers.plain &&
          key == LogicalKeyboardKey.backspace &&
          ime.syncedText.isNotEmpty) {
        return TerminalKeyDecision(
          result: imeAttached ? KeyEventResult.ignored : KeyEventResult.handled,
          ensureIme: true,
        );
      }
      if (isPrintableTerminalText(event.character)) {
        ensureIme = true;
        if (imeAttached) {
          return const TerminalKeyDecision(
            result: KeyEventResult.ignored,
            ensureIme: true,
          );
        }
      }
    }

    final bytes = _encoder.encode(
      event,
      appCursorKeys: appCursorKeys,
      ctrl: modifiers.ctrl,
      alt: modifiers.alt,
      shift: modifiers.shift,
      altGr: modifiers.altGr,
      appKeypad: appKeypad,
      modifyOtherKeys: modifyOtherKeys,
      kittyKeyboard: kittyKeyboard,
      meta: modifiers.meta,
    );
    if (bytes == null) {
      return const TerminalKeyDecision(result: KeyEventResult.handled);
    }

    final shouldReset =
        platform.supportsIme &&
        imeAttached &&
        (ime.hasBufferedText ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter);
    if (shouldReset) ime.reset();
    return TerminalKeyDecision(
      result: KeyEventResult.handled,
      bytes: bytes,
      ensureIme: ensureIme,
      resetIme: shouldReset,
    );
  }

  /// Routes a special key from the on-screen virtual keyboard through the
  /// same encoder and IME cleanup path as hardware keys.
  TerminalKeyDecision handleVirtualSpecialKey(
    LogicalKeyboardKey key, {
    required TerminalModifiers modifiers,
    required bool appCursorKeys,
    required bool imeAttached,
    bool appKeypad = false,
    int kittyKeyboard = 0,
  }) {
    final bytes = _encoder.encodeSpecialKey(
      key,
      appCursorKeys: appCursorKeys,
      ctrl: modifiers.ctrl,
      alt: modifiers.alt,
      shift: modifiers.shift,
      appKeypad: appKeypad,
      kittyKeyboard: kittyKeyboard,
    );
    if (bytes == null) {
      return const TerminalKeyDecision(result: KeyEventResult.handled);
    }
    final shouldReset =
        platform.supportsIme && imeAttached && ime.hasBufferedText;
    if (shouldReset) ime.reset();
    return TerminalKeyDecision(
      result: KeyEventResult.handled,
      bytes: bytes,
      resetIme: shouldReset,
    );
  }

  /// Routes committed text from the on-screen virtual keyboard with the same
  /// sticky-modifier and IME cleanup semantics as IME input.
  TerminalImeChange handleVirtualText(
    String text, {
    required TerminalModifiers modifiers,
    required bool imeAttached,
  }) {
    if (text.isEmpty) return const TerminalImeChange();
    final hasModifiers = modifiers.ctrl || modifiers.alt || modifiers.shift;
    Uint8List? bytes;
    String? plain;
    if (hasModifiers) {
      bytes = encodeTerminalText(
        text,
        ctrl: modifiers.ctrl,
        alt: modifiers.alt,
        shift: modifiers.shift,
      );
    } else {
      plain = text;
    }
    final shouldReset =
        platform.supportsIme && imeAttached && ime.hasBufferedText;
    if (shouldReset) ime.reset();
    return TerminalImeChange(text: plain, bytes: bytes, resetIme: shouldReset);
  }

  /// Computes the terminal changes for an IME/text-input update.
  TerminalImeChange handleEditingValue(
    TextEditingValue value, {
    TerminalModifiers modifiers = const TerminalModifiers(),
  }) {
    ime._value = value;
    ime._composing = value.composing.isValid && !value.composing.isCollapsed;
    // Do not forward pinyin/CJK candidate composition until the IME commits it.
    if (ime.composing) return const TerminalImeChange();
    final next = value.text;
    final old = ime._syncedText;
    if (next == old) return const TerminalImeChange();

    var prefix = 0;
    while (prefix < old.length &&
        prefix < next.length &&
        old.codeUnitAt(prefix) == next.codeUnitAt(prefix)) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < old.length - prefix &&
        suffix < next.length - prefix &&
        old.codeUnitAt(old.length - 1 - suffix) ==
            next.codeUnitAt(next.length - 1 - suffix)) {
      suffix++;
    }
    final removed = old.substring(prefix, old.length - suffix);
    var inserted = next.substring(prefix, next.length - suffix);
    if (platform.hardwareIme) {
      // Enter is forwarded as a terminal CR from the hardware key path.
      inserted = inserted.replaceAll('\r', '').replaceAll('\n', '');
    }

    String? text;
    Uint8List? bytes;
    if (inserted.isNotEmpty) {
      final normalized = inserted
          .replaceAll('\r\n', '\r')
          .replaceAll('\n', '\r');
      if (modifiers.ctrl || modifiers.alt || modifiers.shift) {
        bytes = encodeTerminalText(
          normalized,
          ctrl: modifiers.ctrl,
          alt: modifiers.alt,
          shift: modifiers.shift,
        );
      } else {
        text = normalized;
      }
    }

    ime._syncedText = next;
    var resetIme = false;
    if (next.contains('\n') || next.contains('\r')) {
      ime.reset();
      resetIme = true;
    }
    return TerminalImeChange(
      deletedRunes: removed.runes.length,
      text: text,
      bytes: bytes,
      resetIme: resetIme,
    );
  }

  /// State reset used when a TextInput action (Enter) is submitted.
  TerminalImeChange handleTextInputAction(TextInputAction action) {
    if (action == TextInputAction.none || platform.hardwareIme) {
      return const TerminalImeChange();
    }
    ime.reset();
    return TerminalImeChange(
      bytes: Uint8List.fromList(const [0x0d]),
      resetIme: true,
    );
  }
}
