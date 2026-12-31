import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/features/terminal/terminal_input.dart';
import 'package:rsterm/src/features/terminal/virtual_keyboard.dart';

Key _vk(String label) => ValueKey('virtual-key-$label');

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

  testWidgets(
    'special keyboard compacts function and arrow keys into three rows',
    (tester) async {
      final specials = <(LogicalKeyboardKey, TerminalModifiers)>[];
      var hidden = false;
      await tester.binding.setSurfaceSize(const Size(320, 500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _KeyboardHarness(
          mode: 'special',
          onText: (_, _) {},
          onSpecialKey: (key, modifiers) => specials.add((key, modifiers)),
          onHide: () => hidden = true,
        ),
      );
      expect(find.text('F1'), findsOneWidget);
      expect(find.text('F12'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_vk('⌫')),
          matching: find.byIcon(Icons.backspace_outlined),
        ),
        findsOneWidget,
      );
      expect(find.text('Space'), findsNothing);
      expect(find.text('↵'), findsNothing);
      expect(
        tester.getSize(find.byType(VirtualKeyboardPanel)).height,
        lessThanOrEqualTo(100),
      );

      final f1 = tester.getRect(find.byKey(_vk('F1')));
      final esc = tester.getRect(find.byKey(_vk('Esc')));
      final tab = tester.getRect(find.byKey(_vk('Tab')));
      final ctrl = tester.getRect(find.byKey(_vk('Ctrl')));
      final up = tester.getRect(find.byKey(_vk('↑')));
      final down = tester.getRect(find.byKey(_vk('↓')));
      final left = tester.getRect(find.byKey(_vk('←')));
      final right = tester.getRect(find.byKey(_vk('→')));
      expect(f1.top, lessThan(esc.top), reason: 'F keys move into the top row');
      expect(
        ctrl.top,
        greaterThan(f1.top),
        reason: 'Ctrl is not in the top row',
      );
      expect(esc.left, closeTo(tab.left, .5));
      expect(tab.top, greaterThan(esc.top));
      expect(up.top, lessThan(down.top));
      expect(up.center.dx, closeTo(down.center.dx, .5));
      expect(left.center.dx, lessThan(down.center.dx));
      expect(right.center.dx, greaterThan(down.center.dx));

      await tester.tap(find.text('F1'));
      await tester.tap(find.byKey(_vk('←')));
      await tester.tap(find.byKey(_vk('Ctrl')));
      await tester.tap(find.text('F1'));
      await tester.tap(find.byTooltip('Hide keyboard'));
      expect(specials.map((e) => e.$1).toList(), [
        LogicalKeyboardKey.f1,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.f1,
      ]);
      expect(specials.last.$2.ctrl, isTrue);
      expect(hidden, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('special function strip scrolls by touch drag and mouse wheel', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _KeyboardHarness(
        mode: 'special',
        onText: (_, _) {},
        onSpecialKey: (_, _) {},
      ),
    );
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    expect(scrollable.position.pixels, 0);

    await tester.drag(find.byKey(_vk('F2')), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(0));

    scrollable.position.jumpTo(0);
    await tester.pump();
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    final center = tester.getCenter(find.byKey(_vk('F2')));
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 80)));
    await tester.pump();
    expect(scrollable.position.pixels, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('full keyboard top strip exposes useful keys and scrolls', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _KeyboardHarness(onText: (_, _) {}, onSpecialKey: (_, _) {}),
    );
    expect(find.text('Fn'), findsNothing);
    for (final label in ['←', 'Hom', 'F1', 'F12']) {
      expect(find.byKey(_vk(label)), findsOneWidget);
    }
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    expect(scrollable.position.pixels, 0);

    await tester.drag(find.byKey(_vk('←')), const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(0));

    scrollable.position.jumpTo(0);
    await tester.pump();
    final pointer = TestPointer(2, PointerDeviceKind.mouse);
    final center = tester.getCenter(find.byKey(_vk('←')));
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 60)));
    await tester.pump();
    expect(scrollable.position.pixels, greaterThan(0));

    final ctrl = tester.getRect(find.byKey(_vk('Ctrl')));
    final space = tester.getRect(find.byKey(_vk('Space')));
    final f1 = tester.getRect(find.byKey(_vk('F1')));
    expect(ctrl.top, closeTo(space.top, .5));
    expect(ctrl.top, greaterThan(f1.top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('virtual keyboard defaults to function keys', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: VirtualKeyboardPanel(
              modifiers: TerminalModifierState(),
              onText: (_, _) {},
              onSpecialKey: (_, _) {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('F1'), findsOneWidget);
    expect(find.text('Esc'), findsOneWidget);
    expect(find.text('q'), findsNothing);
    expect(find.text('Space'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact full keyboard keeps shift and backspace proportional', (
    tester,
  ) async {
    final modes = <bool>[];
    await tester.binding.setSurfaceSize(const Size(360, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: VirtualKeyboardPanel(
              keyboardMode: 'full',
              modifiers: TerminalModifierState(),
              onText: (_, _) {},
              onSpecialKey: (_, _) {},
              onFullLayoutChanged: modes.add,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final panel = tester.getSize(find.byType(VirtualKeyboardPanel));
    expect(panel.height, lessThanOrEqualTo(175));
    final letter = tester.getSize(find.byKey(_vk('z')));
    final shift = tester.getSize(find.byKey(_vk('⇧')));
    final backspace = tester.getSize(find.byKey(_vk('⌫')));
    expect(letter.height, lessThanOrEqualTo(26));
    expect(shift.height, lessThanOrEqualTo(26));
    expect(backspace.height, lessThanOrEqualTo(26));
    expect(shift.width, lessThanOrEqualTo(letter.width * 1.4));
    expect(backspace.width, lessThanOrEqualTo(letter.width * 1.4));
    expect(
      find.descendant(
        of: find.byKey(_vk('⌫')),
        matching: find.byIcon(Icons.backspace_outlined),
      ),
      findsOneWidget,
    );
    for (final label in ['z', 'x', 'c', 'v', 'b', 'n', 'm']) {
      expect(
        tester.getSize(find.byKey(_vk(label))).width,
        greaterThanOrEqualTo(28),
        reason: '$label should not be squeezed by shift/backspace',
      );
    }

    final f1 = tester.getSize(find.byKey(_vk('F1')));
    expect(f1.height, lessThanOrEqualTo(26));
    expect(f1.width, lessThanOrEqualTo(36));
    final space = tester.getSize(find.byKey(_vk('Space')));
    final ctrl = tester.getSize(find.byKey(_vk('Ctrl')));
    final alt = tester.getSize(find.byKey(_vk('Alt')));
    expect(space.width, lessThanOrEqualTo(letter.width * 3));
    expect(ctrl.width, greaterThanOrEqualTo(24));
    expect(alt.width, greaterThanOrEqualTo(24));

    await tester.tap(find.byTooltip('Function Keys'));
    await tester.pump();
    await tester.tap(find.byTooltip('Full Keyboard'));
    await tester.pump();
    expect(modes, [false, true]);
    expect(tester.takeException(), isNull);
  });
}
