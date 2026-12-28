import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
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
    expect(has(ShortcutScope.global, 'app.toggleTaskSwitcher'), isTrue);
    expect(has(ShortcutScope.global, 'app.nextSession'), isTrue);
    expect(has(ShortcutScope.global, 'app.prevSession'), isTrue);
    AppShortcutRegistry.instance.applyOverrides(const {});
    expect(
      AppShortcutRegistry.instance
          .currentChords('app.nextSession')
          .map((c) => c.format()),
      containsAll(['Ctrl+TAB', 'Ctrl+PAGEDOWN']),
    );
    expect(
      AppShortcutRegistry.instance
          .currentChords('app.prevSession')
          .map((c) => c.format()),
      containsAll(['Ctrl+Shift+TAB', 'Ctrl+PAGEUP']),
    );
    expect(has(ShortcutScope.terminal, 'terminal.copy'), isTrue);
    expect(has(ShortcutScope.terminal, 'terminal.findNext'), isTrue);
    expect(has(ShortcutScope.terminal, 'terminal.findPrev'), isTrue);
    expect(has(ShortcutScope.terminal, 'terminal.scrollPageUp'), isTrue);
    expect(has(ShortcutScope.terminal, 'terminal.scrollPageDown'), isTrue);
    expect(has(ShortcutScope.terminal, 'terminal.zoomIn'), isTrue);
    expect(has(ShortcutScope.files, 'files.copy'), isTrue);
    expect(has(ShortcutScope.files, 'files.search'), isTrue);
    expect(has(ShortcutScope.editor, 'editor.save'), isTrue);
    expect(has(ShortcutScope.editor, 'editor.find'), isTrue);
    expect(has(ShortcutScope.editor, 'editor.findNext'), isTrue);
  });

  testWidgets('repeated shortcut keys are consumed without reacting twice', (
    tester,
  ) async {
    final registry = AppShortcutRegistry.instance;
    final owner = Object();
    var globalCalls = 0;
    var localCalls = 0;
    registry.applyOverrides(const {});
    registry.setGlobalHandlers(owner, {
      'app.newLocalTerminal': () => globalCalls++,
    });
    addTearDown(() {
      registry.clearGlobalHandlers(owner);
      registry.applyOverrides(const {});
    });

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            final handled = registry.handle(event, ShortcutScope.terminal, (
              action,
            ) {
              if (action == 'terminal.copy') {
                localCalls++;
                return true;
              }
              return false;
            });
            return handled ? KeyEventResult.handled : KeyEventResult.ignored;
          },
          child: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyT);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyT);
    expect(globalCalls, 1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyT);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyC);
    expect(localCalls, 1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  });
}
