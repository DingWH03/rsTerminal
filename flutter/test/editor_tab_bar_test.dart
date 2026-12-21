import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/features/files/editor_tab_bar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('editor tab bar shows dirty marker and edge scrolling', (
    tester,
  ) async {
    final l10n = await L10n.load('en');
    String? selected;
    String? closed;
    final items = [
      for (var i = 0; i < 8; i++)
        EditorTabItem(
          id: 'doc$i',
          title: 'file_$i.dart',
          active: i == 0,
          dirty: i == 1,
          tooltip: '/tmp/file_$i.dart',
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 280,
              child: EditorTabBar(
                l10n: l10n,
                items: items,
                onSelected: (id) => selected = id,
                onClosed: (id) => closed = id,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('editor-tab-dirty-doc1')), findsOneWidget);
    expect(find.byKey(const ValueKey('editor-tab-dirty-doc0')), findsNothing);

    IconButton arrow(String id) => tester.widget<IconButton>(
      find.descendant(
        of: find.byKey(ValueKey(id)),
        matching: find.byType(IconButton),
      ),
    );

    expect(arrow('editor-tab-scroll-left').onPressed, isNull);
    expect(arrow('editor-tab-scroll-right').onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('editor-tab-scroll-right')));
    await tester.pumpAndSettle();
    expect(arrow('editor-tab-scroll-left').onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('editor-tab-scroll-left')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('file_0.dart'));
    expect(selected, 'doc0');

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('editor-tab-doc0')),
        matching: find.byIcon(Icons.close),
      ),
    );
    expect(closed, 'doc0');
  });
}
