import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/app_shortcuts.dart';

void main() {
  test('shortcut table has unique chords per scope', () {
    final seen = <String>{};
    for (final binding in AppShortcutRegistry.bindings) {
      final c = binding.chord;
      final key =
          '${binding.scope}:${c.ctrl}:${c.shift}:${c.alt}:${c.meta}:${c.key.keyId}';
      expect(seen.add(key), isTrue, reason: 'duplicate shortcut $key');
    }
  });

  test('expected core bindings exist', () {
    bool has(ShortcutScope scope, String action) =>
        AppShortcutRegistry.bindings.any(
          (b) => b.scope == scope && b.action == action,
        );
    expect(has(ShortcutScope.global, 'app.openSettings'), isTrue);
    expect(has(ShortcutScope.terminal, 'terminal.copy'), isTrue);
    expect(has(ShortcutScope.terminal, 'terminal.zoomIn'), isTrue);
    expect(has(ShortcutScope.files, 'files.copy'), isTrue);
    expect(has(ShortcutScope.files, 'files.search'), isTrue);
  });
}
