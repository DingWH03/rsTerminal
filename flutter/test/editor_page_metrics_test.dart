import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/features/files/editor_page_metrics.dart';
import 'package:rsterm/src/features/files/editor_wrap_metrics.dart';

void main() {
  test('incremental page metrics match a full rescan after edits', () {
    final metrics = EditorPageMetrics();
    var text = 'alpha beta\n中文\tline\r\nlast';
    metrics.reset(text);
    expect(metrics.lineCount, 3);
    expect(metrics.newlines, 2);
    expect(metrics.maxColumns, 12);

    final edits = <({int start, int end, String replacement})>[
      (start: 5, end: 9, replacement: 'X\nY'),
      (start: 0, end: 0, replacement: '新'),
      (start: 2, end: 4, replacement: ''),
      (start: text.length - 4, end: text.length, replacement: '尾部\n\n'),
    ];
    for (var i = 0; i < edits.length; i++) {
      final edit = edits[i];
      final start = edit.start.clamp(0, text.length);
      final end = edit.end.clamp(start, text.length);
      final oldText = text;
      text = oldText.replaceRange(start, end, edit.replacement);
      metrics.applyEdit(oldText, start, end, edit.replacement);
      final check = EditorPageMetrics()..reset(text);
      expect(metrics.lineStarts, check.lineStarts, reason: 'edit $i');
      expect(metrics.lineCount, check.lineCount, reason: 'edit $i');
      expect(metrics.maxColumns, check.maxColumns, reason: 'edit $i');
      expect(metrics.newlines, check.newlines, reason: 'edit $i');
    }
  });

  test('large page single-key edit only scans the affected line region', () {
    final line = '${'x' * 120} 中文\tvalue';
    final buffer = StringBuffer();
    for (var i = 0; i < 16000; i++) {
      if (i > 0) buffer.write('\n');
      buffer.write('$i $line');
    }
    final page = buffer.toString();
    expect(page.length, greaterThan(2 * 1024 * 1024));

    final metrics = EditorPageMetrics()..reset(page);
    final start = page.length ~/ 2;
    final next = page.replaceRange(start, start, 'Z');
    final watch = Stopwatch()..start();
    metrics.applyEdit(page, start, start, 'Z');
    watch.stop();
    // ignore: avoid_print
    print(
      '2MiB page incremental metrics edit: ${watch.elapsedMicroseconds} us, '
      'scanned ${metrics.lastEditScannedCodeUnits} code units',
    );
    final expected = EditorPageMetrics()..reset(next);
    expect(metrics.lineStarts, expected.lineStarts);
    expect(metrics.maxColumns, expected.maxColumns);
    expect(metrics.lastEditScannedCodeUnits, lessThan(2048));
    expect(metrics.lastEditScannedCodeUnits, lessThan(page.length ~/ 100));
  });

  test('wrap metrics updates row tops without full page recompute', () {
    final wrap = EditorWrapMetrics();
    wrap.rebuild(
      List<int>.filled(1000, 1),
      width: 80,
      fontSize: 12,
      lineHeight: 16,
    );
    expect(wrap.visualLines, 1000);
    expect(wrap.topOf(500), 500 * 16);
    expect(wrap.lineForVisualOffset(500 * 16 + 1), 500);

    wrap.updateLines(10, 1, [3]);
    expect(wrap.visualLines, 1002);
    expect(wrap.topOf(11), 13 * 16);
    expect(wrap.lineForVisualOffset(12 * 16), 10);
    expect(wrap.lineForVisualOffset(13 * 16), 11);

    wrap.updateLines(10, 1, [1, 2, 1]);
    expect(wrap.lineCount, 1002);
    expect(wrap.visualLines, 1003);
    expect(wrap.topOf(11), 11 * 16);
    expect(wrap.topOf(13), 14 * 16);

    wrap.updateLines(10, 3, [1]);
    expect(wrap.lineCount, 1000);
    expect(wrap.visualLines, 1000);
    expect(wrap.topOf(500), 500 * 16);
  });
}
