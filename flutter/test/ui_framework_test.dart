import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/app/app_nav_icons.dart';
import 'package:rsterm/src/app/shell.dart';
import 'package:rsterm/src/shared/app_toast.dart';
import 'package:rsterm/src/shared/motion.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('custom navigation glyphs render in a fixed optical box', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Wrap(
          children: [
            for (final glyph in AppNavGlyph.values) ...[
              AppNavGlyphIcon(glyph: glyph),
              AppNavGlyphIcon(glyph: glyph, active: true),
            ],
          ],
        ),
      ),
    );
    final icons = find.byType(AppNavGlyphIcon);
    expect(icons, findsNWidgets(AppNavGlyph.values.length * 2));
    for (final element in icons.evaluate()) {
      final box = element.renderObject! as RenderBox;
      expect(box.size, const Size(20, 20));
    }
  });

  testWidgets('sidebar tab switch uses the shared task-switcher motion', (
    tester,
  ) async {
    Widget app(SidebarTab tab, {bool reduceMotion = false}) {
      return MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: SizedBox(
            width: 260,
            height: 240,
            child: SidebarBodySwitcher(
              tab: tab,
              child: KeyedSubtree(
                key: ValueKey(tab),
                child: Center(child: Text(tab.name)),
              ),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(app(SidebarTab.home));
    await tester.pumpWidget(app(SidebarTab.active));
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.text('home'), findsOneWidget);
    expect(find.text('active'), findsOneWidget);
    await tester.pump(kMotionSlow);
    await tester.pump();
    expect(find.text('home'), findsNothing);
    expect(find.text('active'), findsOneWidget);

    await tester.pumpWidget(app(SidebarTab.files, reduceMotion: true));
    await tester.pumpAndSettle();
    expect(find.text('files'), findsOneWidget);
    expect(find.text('active'), findsNothing);
  });

  testWidgets('app toast floats at top-center with translucent surface', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var actionCalled = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showAppToast(
                  context,
                  'Copied',
                  kind: AppToastKind.success,
                  action: AppToastAction(
                    label: 'View',
                    onPressed: () => actionCalled = true,
                  ),
                ),
                child: const Text('toast'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('toast'));
    await tester.pump(const Duration(milliseconds: 180));

    expect(find.text('Copied'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);
    final center = tester.getCenter(find.text('Copied'));
    expect(center.dx, greaterThan(300));
    expect(center.dx, lessThan(500));
    expect(center.dy, lessThan(120));

    await tester.tap(find.text('View'));
    await tester.pump(kMotionReverse);
    await tester.pump();
    expect(actionCalled, isTrue);
    expect(find.text('Copied'), findsNothing);
  });
}
