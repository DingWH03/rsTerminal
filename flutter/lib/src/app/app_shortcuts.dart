import 'package:flutter/services.dart';

/// Keyboard ownership scopes. Global app shortcuts are checked before the
/// active workspace scope.
enum ShortcutScope { global, terminal, files, editor }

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

  static const Map<String, LogicalKeyboardKey> _namedKeys = {
    'TAB': LogicalKeyboardKey.tab,
    'ENTER': LogicalKeyboardKey.enter,
    'ESCAPE': LogicalKeyboardKey.escape,
    'BACKSPACE': LogicalKeyboardKey.backspace,
    'DELETE': LogicalKeyboardKey.delete,
    'INSERT': LogicalKeyboardKey.insert,
    'HOME': LogicalKeyboardKey.home,
    'END': LogicalKeyboardKey.end,
    'PAGEUP': LogicalKeyboardKey.pageUp,
    'PAGEDOWN': LogicalKeyboardKey.pageDown,
    'ARROWUP': LogicalKeyboardKey.arrowUp,
    'ARROWDOWN': LogicalKeyboardKey.arrowDown,
    'ARROWLEFT': LogicalKeyboardKey.arrowLeft,
    'ARROWRIGHT': LogicalKeyboardKey.arrowRight,
    'SPACE': LogicalKeyboardKey.space,
    'COMMA': LogicalKeyboardKey.comma,
    'PERIOD': LogicalKeyboardKey.period,
    'SLASH': LogicalKeyboardKey.slash,
    'BACKSLASH': LogicalKeyboardKey.backslash,
    'SEMICOLON': LogicalKeyboardKey.semicolon,
    'QUOTE': LogicalKeyboardKey.quote,
    'BRACKETLEFT': LogicalKeyboardKey.bracketLeft,
    'BRACKETRIGHT': LogicalKeyboardKey.bracketRight,
    'MINUS': LogicalKeyboardKey.minus,
    'EQUAL': LogicalKeyboardKey.equal,
    'BACKQUOTE': LogicalKeyboardKey.backquote,
    'F1': LogicalKeyboardKey.f1,
    'F2': LogicalKeyboardKey.f2,
    'F3': LogicalKeyboardKey.f3,
    'F4': LogicalKeyboardKey.f4,
    'F5': LogicalKeyboardKey.f5,
    'F6': LogicalKeyboardKey.f6,
    'F7': LogicalKeyboardKey.f7,
    'F8': LogicalKeyboardKey.f8,
    'F9': LogicalKeyboardKey.f9,
    'F10': LogicalKeyboardKey.f10,
    'F11': LogicalKeyboardKey.f11,
    'F12': LogicalKeyboardKey.f12,
  };

  static const Map<String, LogicalKeyboardKey> _charKeys = {
    '0': LogicalKeyboardKey.digit0,
    '1': LogicalKeyboardKey.digit1,
    '2': LogicalKeyboardKey.digit2,
    '3': LogicalKeyboardKey.digit3,
    '4': LogicalKeyboardKey.digit4,
    '5': LogicalKeyboardKey.digit5,
    '6': LogicalKeyboardKey.digit6,
    '7': LogicalKeyboardKey.digit7,
    '8': LogicalKeyboardKey.digit8,
    '9': LogicalKeyboardKey.digit9,
    'A': LogicalKeyboardKey.keyA,
    'B': LogicalKeyboardKey.keyB,
    'C': LogicalKeyboardKey.keyC,
    'D': LogicalKeyboardKey.keyD,
    'E': LogicalKeyboardKey.keyE,
    'F': LogicalKeyboardKey.keyF,
    'G': LogicalKeyboardKey.keyG,
    'H': LogicalKeyboardKey.keyH,
    'I': LogicalKeyboardKey.keyI,
    'J': LogicalKeyboardKey.keyJ,
    'K': LogicalKeyboardKey.keyK,
    'L': LogicalKeyboardKey.keyL,
    'M': LogicalKeyboardKey.keyM,
    'N': LogicalKeyboardKey.keyN,
    'O': LogicalKeyboardKey.keyO,
    'P': LogicalKeyboardKey.keyP,
    'Q': LogicalKeyboardKey.keyQ,
    'R': LogicalKeyboardKey.keyR,
    'S': LogicalKeyboardKey.keyS,
    'T': LogicalKeyboardKey.keyT,
    'U': LogicalKeyboardKey.keyU,
    'V': LogicalKeyboardKey.keyV,
    'W': LogicalKeyboardKey.keyW,
    'X': LogicalKeyboardKey.keyX,
    'Y': LogicalKeyboardKey.keyY,
    'Z': LogicalKeyboardKey.keyZ,
  };

  static final Map<String, LogicalKeyboardKey> _keyByName = {
    ..._charKeys,
    ..._namedKeys,
  };

  static final Map<int, String> _nameByKeyId = {
    for (final entry in _keyByName.entries) entry.value.keyId: entry.key,
  };

  static String keyName(LogicalKeyboardKey key) =>
      _nameByKeyId[key.keyId] ?? 'Key${key.keyId}';

  static LogicalKeyboardKey? parseKey(String name) {
    final upper = name.trim().toUpperCase();
    final known = _keyByName[upper];
    if (known != null) return known;
    if (upper.startsWith('KEY')) {
      final id = int.tryParse(upper.substring(3));
      if (id != null) return LogicalKeyboardKey.findKeyByKeyId(id);
    }
    return null;
  }

  static bool isModifierOnly(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.control ||
      key == LogicalKeyboardKey.controlLeft ||
      key == LogicalKeyboardKey.controlRight ||
      key == LogicalKeyboardKey.shift ||
      key == LogicalKeyboardKey.shiftLeft ||
      key == LogicalKeyboardKey.shiftRight ||
      key == LogicalKeyboardKey.alt ||
      key == LogicalKeyboardKey.altLeft ||
      key == LogicalKeyboardKey.altRight ||
      key == LogicalKeyboardKey.meta ||
      key == LogicalKeyboardKey.metaLeft ||
      key == LogicalKeyboardKey.metaRight ||
      key == LogicalKeyboardKey.altGraph ||
      key == LogicalKeyboardKey.fn ||
      key == LogicalKeyboardKey.capsLock;

  factory ShortcutChord.capture(
    LogicalKeyboardKey key,
    HardwareKeyboard keyboard,
  ) => ShortcutChord(
    key,
    ctrl: keyboard.isControlPressed,
    shift: keyboard.isShiftPressed,
    alt: keyboard.isAltPressed,
    meta: keyboard.isMetaPressed,
  );

  String format() {
    final parts = <String>[];
    if (ctrl) parts.add('Ctrl');
    if (alt) parts.add('Alt');
    if (shift) parts.add('Shift');
    if (meta) parts.add('Meta');
    parts.add(keyName(key));
    return parts.join('+');
  }

  static ShortcutChord? parse(String value) {
    final raw = value.trim();
    if (raw.isEmpty) return null;
    var ctrl = false;
    var alt = false;
    var shift = false;
    var meta = false;
    LogicalKeyboardKey? key;
    for (final token in raw.split('+')) {
      final part = token.trim();
      switch (part.toLowerCase()) {
        case 'ctrl':
        case 'control':
          ctrl = true;
        case 'alt':
        case 'option':
          alt = true;
        case 'shift':
          shift = true;
        case 'meta':
        case 'cmd':
        case 'command':
        case 'super':
        case 'win':
          meta = true;
        default:
          key = parseKey(part);
          if (key == null) return null;
      }
    }
    if (key == null || isModifierOnly(key)) return null;
    return ShortcutChord(key, ctrl: ctrl, alt: alt, shift: shift, meta: meta);
  }

  bool matchesModifiers(HardwareKeyboard keyboard) =>
      keyboard.isControlPressed == ctrl &&
      keyboard.isShiftPressed == shift &&
      keyboard.isAltPressed == alt &&
      keyboard.isMetaPressed == meta;

  bool matches(HardwareKeyboard keyboard, LogicalKeyboardKey pressed) {
    if (key != pressed) return false;
    return matchesModifiers(keyboard);
  }
}

class ShortcutBinding {
  const ShortcutBinding(this.scope, this.action, this.chord);

  final ShortcutScope scope;
  final String action;
  final ShortcutChord chord;
}

class ShortcutActionDefinition {
  const ShortcutActionDefinition({
    required this.scope,
    required this.action,
    required this.labelKey,
    required this.defaultChords,
  });

  final ShortcutScope scope;
  final String action;
  final String labelKey;
  final List<ShortcutChord> defaultChords;
}

/// Central shortcut registry backed by persisted user overrides from prefs.
///
/// The handler lookup is synchronous: mapped chords are captured before the
/// terminal encoder sees the key, while unmatched keys continue to the terminal.
class AppShortcutRegistry {
  AppShortcutRegistry._() {
    applyOverrides(const {});
  }

  static final AppShortcutRegistry instance = AppShortcutRegistry._();

  Object? _globalOwner;
  Map<String, void Function()> _globalHandlers = const {};
  Map<String, String> _overrides = const {};
  List<ShortcutBinding> _activeBindings = const [];

  static const List<ShortcutActionDefinition> definitions = [
    ShortcutActionDefinition(
      scope: ShortcutScope.global,
      action: 'app.openSettings',
      labelKey: 'shortcut_open_settings',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.comma, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.global,
      action: 'app.newLocalTerminal',
      labelKey: 'shortcut_new_local_terminal',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.keyT, ctrl: true, shift: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.global,
      action: 'app.toggleTaskSwitcher',
      labelKey: 'shortcut_toggle_task_switcher',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.keyP, ctrl: true, shift: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.global,
      action: 'app.nextSession',
      labelKey: 'shortcut_next_session',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.tab, ctrl: true),
        ShortcutChord(LogicalKeyboardKey.pageDown, ctrl: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.global,
      action: 'app.prevSession',
      labelKey: 'shortcut_prev_session',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.tab, ctrl: true, shift: true),
        ShortcutChord(LogicalKeyboardKey.pageUp, ctrl: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.global,
      action: 'app.toggleSidebar',
      labelKey: 'shortcut_toggle_sidebar',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.keyB, ctrl: true, shift: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.global,
      action: 'app.toggleFullscreen',
      labelKey: 'shortcut_toggle_fullscreen',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.f11)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.terminal,
      action: 'terminal.copy',
      labelKey: 'shortcut_terminal_copy',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.keyC, ctrl: true, shift: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.terminal,
      action: 'terminal.paste',
      labelKey: 'shortcut_terminal_paste',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.keyV, ctrl: true, shift: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.terminal,
      action: 'terminal.selectAll',
      labelKey: 'shortcut_terminal_select_all',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.keyA, ctrl: true, shift: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.terminal,
      action: 'terminal.find',
      labelKey: 'shortcut_terminal_find',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.keyF, ctrl: true, shift: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.terminal,
      action: 'terminal.findNext',
      labelKey: 'shortcut_terminal_find_next',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.f3)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.terminal,
      action: 'terminal.findPrev',
      labelKey: 'shortcut_terminal_find_prev',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.f3, shift: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.terminal,
      action: 'terminal.scrollPageUp',
      labelKey: 'shortcut_terminal_scroll_page_up',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.pageUp, shift: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.terminal,
      action: 'terminal.scrollPageDown',
      labelKey: 'shortcut_terminal_scroll_page_down',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.pageDown, shift: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.terminal,
      action: 'terminal.zoomIn',
      labelKey: 'shortcut_terminal_zoom_in',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.equal, ctrl: true),
        ShortcutChord(LogicalKeyboardKey.equal, ctrl: true, shift: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.terminal,
      action: 'terminal.zoomOut',
      labelKey: 'shortcut_terminal_zoom_out',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.minus, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.terminal,
      action: 'terminal.zoomReset',
      labelKey: 'shortcut_terminal_zoom_reset',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.digit0, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.editor,
      action: 'editor.save',
      labelKey: 'shortcut_editor_save',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.keyS, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.editor,
      action: 'editor.saveAll',
      labelKey: 'shortcut_editor_save_all',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.keyS, ctrl: true, shift: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.editor,
      action: 'editor.close',
      labelKey: 'shortcut_editor_close',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.keyW, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.editor,
      action: 'editor.closeAll',
      labelKey: 'shortcut_editor_close_all',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.keyW, ctrl: true, shift: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.editor,
      action: 'editor.find',
      labelKey: 'shortcut_editor_find',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.keyF, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.editor,
      action: 'editor.findNext',
      labelKey: 'shortcut_editor_find_next',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.f3)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.editor,
      action: 'editor.findPrev',
      labelKey: 'shortcut_editor_find_prev',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.f3, shift: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.copy',
      labelKey: 'shortcut_files_copy',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.keyC, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.cut',
      labelKey: 'shortcut_files_cut',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.keyX, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.paste',
      labelKey: 'shortcut_files_paste',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.keyV, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.selectAll',
      labelKey: 'shortcut_files_select_all',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.keyA, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.search',
      labelKey: 'shortcut_files_search',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.keyF, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.editPath',
      labelKey: 'shortcut_files_edit_path',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.keyL, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.hidden',
      labelKey: 'shortcut_files_hidden',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.keyH, ctrl: true)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.newFolder',
      labelKey: 'shortcut_files_new_folder',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.keyN, ctrl: true, shift: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.rename',
      labelKey: 'shortcut_files_rename',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.f2)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.delete',
      labelKey: 'shortcut_files_delete',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.delete)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.refresh',
      labelKey: 'shortcut_files_refresh',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.f5)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.parent',
      labelKey: 'shortcut_files_parent',
      defaultChords: [
        ShortcutChord(LogicalKeyboardKey.backspace),
        ShortcutChord(LogicalKeyboardKey.arrowUp, alt: true),
      ],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.open',
      labelKey: 'shortcut_files_open',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.enter)],
    ),
    ShortcutActionDefinition(
      scope: ShortcutScope.files,
      action: 'files.escape',
      labelKey: 'shortcut_files_escape',
      defaultChords: [ShortcutChord(LogicalKeyboardKey.escape)],
    ),
  ];

  List<ShortcutBinding> get activeBindings => _activeBindings;

  List<ShortcutChord> currentChords(String action) {
    final definition = definitions.where((d) => d.action == action).firstOrNull;
    if (definition == null) return const [];
    if (_overrides.containsKey(action)) {
      final chord = ShortcutChord.parse(_overrides[action]!);
      return chord == null ? const [] : [chord];
    }
    return definition.defaultChords;
  }

  bool isCustomized(String action) => _overrides.containsKey(action);

  String defaultLabel(String action) {
    final definition = definitions.where((d) => d.action == action).firstOrNull;
    if (definition == null) return '';
    return definition.defaultChords.map((c) => c.format()).join(' / ');
  }

  String currentLabel(String action) =>
      currentChords(action).map((c) => c.format()).join(' / ');

  void applyOverrides(Map<String, String> overrides) {
    _overrides = Map.unmodifiable(overrides);
    final next = <ShortcutBinding>[];
    for (final definition in definitions) {
      for (final chord in currentChords(definition.action)) {
        next.add(ShortcutBinding(definition.scope, definition.action, chord));
      }
    }
    _activeBindings = List.unmodifiable(next);
  }

  void setGlobalHandlers(Object owner, Map<String, void Function()> handlers) {
    _globalOwner = owner;
    _globalHandlers = Map.unmodifiable(handlers);
  }

  void clearGlobalHandlers(Object owner) {
    if (!identical(_globalOwner, owner)) return;
    _globalOwner = null;
    _globalHandlers = const {};
  }

  /// Whether [event] matches the currently configured chord for [action].
  bool matchesAction(String action, KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    for (final chord in currentChords(action)) {
      if (chord.matches(keyboard, key)) return true;
      if (!chord.matchesModifiers(keyboard)) continue;
      final ch = event.character;
      if (ch == null || ch.length != 1) continue;
      final altKey = ShortcutChord.parseKey(ch.toUpperCase());
      if (altKey == chord.key) return true;
    }
    return false;
  }

  /// Returns true when the event was consumed by an application shortcut.
  ///
  /// Auto-repeat events for a bound chord are consumed without invoking the
  /// action again, so held shortcuts never leak their terminal control byte.
  bool handle(
    KeyEvent event,
    ShortcutScope scope,
    bool Function(String action) onLocalAction,
  ) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final repeated = event is KeyRepeatEvent;
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    for (final binding in _activeBindings) {
      if (binding.scope != ShortcutScope.global && binding.scope != scope) {
        continue;
      }
      var chordMatches = binding.chord.matches(keyboard, key);
      if (!chordMatches && binding.chord.matchesModifiers(keyboard)) {
        final ch = event.character;
        if (ch != null && ch.length == 1) {
          final altKey = ShortcutChord.parseKey(ch.toUpperCase());
          chordMatches = altKey != null && altKey == binding.chord.key;
        }
      }
      if (!chordMatches) continue;
      if (binding.scope == ShortcutScope.global) {
        final handler = _globalHandlers[binding.action];
        if (handler != null) {
          if (!repeated) handler();
          return true;
        }
        continue;
      }
      if (repeated) return true;
      if (onLocalAction(binding.action)) return true;
    }
    return false;
  }
}
