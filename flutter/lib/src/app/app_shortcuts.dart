import 'package:flutter/services.dart';

/// Keyboard ownership scopes. Bindings are checked in this order:
/// global app shortcuts first, then the active workspace's shortcuts.
enum ShortcutScope { global, terminal, files }

class ShortcutChord {
  const ShortcutChord(
    this.key, {
    this.ctrl = false,
    this.shift = false,
    this.alt = false,
    this.meta = false,
  });

  final LogicalKeyboardKey key;
  final bool ctrl;
  final bool shift;
  final bool alt;
  final bool meta;

  bool matches(HardwareKeyboard keyboard, LogicalKeyboardKey pressed) {
    if (key != pressed) return false;
    return keyboard.isControlPressed == ctrl &&
        keyboard.isShiftPressed == shift &&
        keyboard.isAltPressed == alt &&
        keyboard.isMetaPressed == meta;
  }
}

class ShortcutBinding {
  const ShortcutBinding(this.scope, this.action, this.chord);

  final ShortcutScope scope;
  final String action;
  final ShortcutChord chord;
}

/// Central shortcut definition table.
///
/// Handlers are supplied by the focused workspace (or registered globally by
/// the shell). When a chord is not defined/handled here the caller is expected
/// to forward the key event to the terminal encoder.
class AppShortcutRegistry {
  AppShortcutRegistry._();

  static final AppShortcutRegistry instance = AppShortcutRegistry._();

  Object? _globalOwner;
  Map<String, void Function()> _globalHandlers = const {};

  static const List<ShortcutBinding> bindings = [
    // Global application shortcuts.
    ShortcutBinding(
      ShortcutScope.global,
      'app.openSettings',
      ShortcutChord(LogicalKeyboardKey.comma, ctrl: true),
    ),
    ShortcutBinding(
      ShortcutScope.global,
      'app.newLocalTerminal',
      ShortcutChord(LogicalKeyboardKey.keyT, ctrl: true, shift: true),
    ),
    ShortcutBinding(
      ShortcutScope.global,
      'app.nextSession',
      ShortcutChord(LogicalKeyboardKey.tab, ctrl: true),
    ),
    ShortcutBinding(
      ShortcutScope.global,
      'app.prevSession',
      ShortcutChord(LogicalKeyboardKey.tab, ctrl: true, shift: true),
    ),
    ShortcutBinding(
      ShortcutScope.global,
      'app.toggleSidebar',
      ShortcutChord(LogicalKeyboardKey.keyB, ctrl: true, shift: true),
    ),

    // Terminal workspace shortcuts.
    ShortcutBinding(
      ShortcutScope.terminal,
      'terminal.copy',
      ShortcutChord(LogicalKeyboardKey.keyC, ctrl: true, shift: true),
    ),
    ShortcutBinding(
      ShortcutScope.terminal,
      'terminal.paste',
      ShortcutChord(LogicalKeyboardKey.keyV, ctrl: true, shift: true),
    ),
    ShortcutBinding(
      ShortcutScope.terminal,
      'terminal.selectAll',
      ShortcutChord(LogicalKeyboardKey.keyA, ctrl: true, shift: true),
    ),
    ShortcutBinding(
      ShortcutScope.terminal,
      'terminal.zoomIn',
      ShortcutChord(LogicalKeyboardKey.equal, ctrl: true),
    ),
    ShortcutBinding(
      ShortcutScope.terminal,
      'terminal.zoomIn',
      ShortcutChord(LogicalKeyboardKey.equal, ctrl: true, shift: true),
    ),
    ShortcutBinding(
      ShortcutScope.terminal,
      'terminal.zoomOut',
      ShortcutChord(LogicalKeyboardKey.minus, ctrl: true),
    ),
    ShortcutBinding(
      ShortcutScope.terminal,
      'terminal.zoomReset',
      ShortcutChord(LogicalKeyboardKey.digit0, ctrl: true),
    ),

    // File manager workspace shortcuts.
    ShortcutBinding(
      ShortcutScope.files,
      'files.copy',
      ShortcutChord(LogicalKeyboardKey.keyC, ctrl: true),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.cut',
      ShortcutChord(LogicalKeyboardKey.keyX, ctrl: true),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.paste',
      ShortcutChord(LogicalKeyboardKey.keyV, ctrl: true),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.selectAll',
      ShortcutChord(LogicalKeyboardKey.keyA, ctrl: true),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.search',
      ShortcutChord(LogicalKeyboardKey.keyF, ctrl: true),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.editPath',
      ShortcutChord(LogicalKeyboardKey.keyL, ctrl: true),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.hidden',
      ShortcutChord(LogicalKeyboardKey.keyH, ctrl: true),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.newFolder',
      ShortcutChord(LogicalKeyboardKey.keyN, ctrl: true, shift: true),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.rename',
      ShortcutChord(LogicalKeyboardKey.f2),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.delete',
      ShortcutChord(LogicalKeyboardKey.delete),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.refresh',
      ShortcutChord(LogicalKeyboardKey.f5),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.parent',
      ShortcutChord(LogicalKeyboardKey.backspace),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.parent',
      ShortcutChord(LogicalKeyboardKey.arrowUp, alt: true),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.open',
      ShortcutChord(LogicalKeyboardKey.enter),
    ),
    ShortcutBinding(
      ShortcutScope.files,
      'files.escape',
      ShortcutChord(LogicalKeyboardKey.escape),
    ),
  ];

  void setGlobalHandlers(Object owner, Map<String, void Function()> handlers) {
    _globalOwner = owner;
    _globalHandlers = Map.unmodifiable(handlers);
  }

  void clearGlobalHandlers(Object owner) {
    if (!identical(_globalOwner, owner)) return;
    _globalOwner = null;
    _globalHandlers = const {};
  }

  /// Returns true when the event was consumed by an application shortcut.
  ///
  /// Only KeyDownEvent is considered so held modifiers/keys don't repeat
  /// one-shot actions. KeyUpEvent is left to callers (terminal ignores it).
  bool handle(
    KeyEvent event,
    ShortcutScope scope,
    bool Function(String action) onLocalAction,
  ) {
    if (event is! KeyDownEvent) return false;
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    for (final binding in bindings) {
      if (binding.scope != ShortcutScope.global && binding.scope != scope) {
        continue;
      }
      if (!binding.chord.matches(keyboard, key)) continue;
      if (binding.scope == ShortcutScope.global) {
        final handler = _globalHandlers[binding.action];
        if (handler != null) {
          handler();
          return true;
        }
        continue;
      }
      if (onLocalAction(binding.action)) return true;
    }
    return false;
  }
}
