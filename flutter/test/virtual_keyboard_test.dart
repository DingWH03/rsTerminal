import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/features/terminal/terminal_input.dart';
import 'package:rsterm/src/features/terminal/virtual_keyboard.dart';

class _KeyboardHarness extends StatefulWidget {
  const _KeyboardHarness({
    required this.onText,
    required this.onSpecialKey,
    this.mode = 'full',
    this.onHide,
  });

  final void Function(String text, TerminalModifiers modifiers) onText;
  final void Function(LogicalKeyboardKey key, TerminalModifiers modifiers)
  onSpecialKey;
  final String mode;
  final VoidCallback? onHide;

  @override
  State<_KeyboardHarness> createState() => _KeyboardHarnessState();
}

class _KeyboardHarnessState extends State<_KeyboardHarness> {
  final TerminalModifierState modifiers = TerminalModifierState();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        fontFamily: 'RsTerminalMono',
      ),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: VirtualKeyboardPanel(
            keyboardMode: widget.mode,
            modifiers: modifiers,
            onText: widget.onText,
            onSpecialKey: widget.onSpecialKey,
            onHide: widget.onHide,
          ),
        ),
      ),
    );
  }
}

void main() {
  testWidgets('full keyboard emits text, modifiers and symbols', (
    tester,
  ) async {
    final texts = <(String, TerminalModifiers)>[];
    final specials = <(LogicalKeyboardKey, TerminalModifiers)>[];
    await tester.binding.setSurfaceSize(const Size(360, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _KeyboardHarness(
        onText: (text, modifiers) => texts.add((text, modifiers)),
        onSpecialKey: (key, modifiers) => specials.add((key, modifiers)),
      ),
    );
    await tester.tap(find.text('q'));
    await tester.tap(find.text('Ctrl'));
    await tester.tap(find.text('a'));
    expect(texts.map((e) => e.$1), ['q', 'a']);
    expect(texts.last.$2.ctrl, isTrue);
    await tester.tap(find.text('?123'));
    await tester.pump();
    await tester.tap(find.text('@'));
    expect(texts.last.$1, '@');
    expect(find.text('ABC'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('special keyboard exposes function and arrow keys', (
    tester,
  ) async {
    final specials = <LogicalKeyboardKey>[];
    var hidden = false;
    await tester.binding.setSurfaceSize(const Size(320, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _KeyboardHarness(
        mode: 'special',
        onText: (_, _) {},
        onSpecialKey: (key, _) => specials.add(key),
        onHide: () => hidden = true,
      ),
    );
    expect(find.text('F12'), findsOneWidget);
    await tester.tap(find.text('F1'));
    await tester.tap(find.text('←'));
    await tester.tap(find.byTooltip('Hide keyboard'));
    expect(specials, [LogicalKeyboardKey.f1, LogicalKeyboardKey.arrowLeft]);
    expect(hidden, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('function strip toggles in full layout', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _KeyboardHarness(onText: (_, _) {}, onSpecialKey: (_, _) {}),
    );
    expect(find.text('F1'), findsNothing);
    await tester.tap(find.text('Fn'));
    await tester.pump();
    expect(find.text('F1'), findsOneWidget);
    expect(find.text('F12'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
