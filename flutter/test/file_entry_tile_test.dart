import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/features/files/file_entry_tile.dart';

void main() {
  test('formats compact and full file times', () {
    expect(formatFileTime(null, true), '—');
    final old = DateTime(2025, 3, 4, 5, 6).millisecondsSinceEpoch ~/ 1000;
    expect(formatFileTime(old, true), '2025-03-04');
    expect(formatFileFullTime(old), '2025-03-04 05:06:00');
  });

  testWidgets('dense file tile shows name, time and size', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FileEntryTile(
            name: 'main.rs',
            isDir: false,
            modifiedLabel: '12-19 22:31',
            modifiedTooltip: '2026-12-19 22:31:00',
            sizeLabel: '4.2 KB',
          ),
        ),
      ),
    );
    expect(find.text('main.rs'), findsOneWidget);
    expect(find.text('12-19 22:31'), findsOneWidget);
    expect(find.text('4.2 KB'), findsOneWidget);
    expect(tester.getSize(find.byType(FileEntryTile)).height, 44);
  });

  testWidgets('compact file tile uses the dense sidebar row height', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FileEntryTile(
            name: 'main.rs',
            isDir: false,
            modifiedLabel: '12-19 22:31',
            modifiedTooltip: '2026-12-19 22:31:00',
            sizeLabel: '4.2 KB',
            compact: true,
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(FileEntryTile)).height, 38);
  });

  testWidgets('touch tap is immediate and long press fires', (tester) async {
    var taps = 0;
    var longPresses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FileEntryTile(
            name: 'main.rs',
            isDir: false,
            modifiedLabel: '12-19 22:31',
            modifiedTooltip: '2026-12-19 22:31:00',
            sizeLabel: '4.2 KB',
            onTap: () => taps++,
            onLongPress: () => longPresses++,
          ),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(FileEntryTile));
    final tap = await tester.startGesture(
      center,
      kind: PointerDeviceKind.touch,
    );
    await tap.up();
    await tester.pump();
    expect(taps, 1);

    final press = await tester.startGesture(
      center,
      kind: PointerDeviceKind.touch,
    );
    await tester.pump(const Duration(milliseconds: 550));
    await press.up();
    await tester.pump();
    expect(longPresses, 1);
  });
}
