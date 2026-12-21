import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/app_shortcuts.dart';

void main() {
  test('default shortcut chords are unique per scope', () {
    final registry = AppShortcutRegistry.instance;
    registry.applyOverrides(const {});
    final seen = <String>{};
    for (final binding in registry.activeBindings) {
      final c = binding.chord;
      final key =
          '${binding.scope}:${c.ctrl}:${c.shift}:${c.alt}:${c.meta}:${c.key.keyId}';
      expect(seen.add(key), isTrue, reason: 'duplicate shortcut $key');
    }
  });

  test('chords format, parse and apply persisted overrides', () {
    final chord = ShortcutChord(
      LogicalKeyboardKey.keyC,
      ctrl: true,
      shift: true,
    );
    expect(chord.format(), 'Ctrl+Shift+C');
    final parsed = ShortcutChord.parse('Ctrl+Shift+C');
    expect(parsed, isNotNull);
    expect(parsed!.format(), 'Ctrl+Shift+C');
    expect(ShortcutChord.parse(''), isNull);

    final registry = AppShortcutRegistry.instance;
    registry.applyOverrides(const {'terminal.copy': 'Alt+C'});
    expect(registry.currentLabel('terminal.copy'), 'Alt+C');
    expect(registry.isCustomized('terminal.copy'), isTrue);
    registry.applyOverrides(const {'terminal.copy': ''});
    expect(registry.currentLabel('terminal.copy'), isEmpty);
    expect(
      registry.activeBindings.where((b) => b.action == 'terminal.copy'),
      isEmpty,
    );
    registry.applyOverrides(const {});
  });

  test('expected core bindings exist', () {
    bool has(ShortcutScope scope, String action) => AppShortcutRegistry
        .definitions
        .any((d) => d.scope == scope && d.action == action);
    expect(has(ShortcutScope.global, 'app.openSettings'), isTrue);
    expect(has(ShortcutScope.terminal, 'terminal.copy'), isTrue);
    expect(has(ShortcutScope.terminal, 'terminal.zoomIn'), isTrue);
    expect(has(ShortcutScope.files, 'files.copy'), isTrue);
    expect(has(ShortcutScope.files, 'files.search'), isTrue);
    expect(has(ShortcutScope.editor, 'editor.save'), isTrue);
    expect(has(ShortcutScope.editor, 'editor.find'), isTrue);
    expect(has(ShortcutScope.editor, 'editor.findNext'), isTrue);
  });
}
