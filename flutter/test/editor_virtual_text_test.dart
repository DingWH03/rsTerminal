import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/features/files/editor_virtual_text.dart';

void main() {
  test('chunked virtual text matches String across edits and queries', () {
    final random = Random(7);
    const seed = 'alpha\nbeta gamma\ndelta\n';
    final store = EditorVirtualText()..setText(seed);
    var reference = seed;
    for (var step = 0; step < 300; step++) {
      final start = random.nextInt(reference.length + 1);
      final end = start + random.nextInt(reference.length - start + 1);
      final replacement = [
        '',
        'x',
        '新',
        'line\n',
        'two\nlines',
        reference.length > 20 ? reference.substring(start, end) : '',
      ][random.nextInt(6)];
      store.replaceRange(start, end, replacement);
      reference = reference.replaceRange(start, end, replacement);
      expect(store.length, reference.length, reason: 'step $step length');
      expect(store.text, reference, reason: 'step $step text');
      if (reference.isNotEmpty) {
        final index = random.nextInt(reference.length);
        expect(store.codeUnitAt(index), reference.codeUnitAt(index));
      }
      final qStart = random.nextInt(reference.length + 1);
      final qEnd = qStart + random.nextInt(reference.length - qStart + 1);
      expect(
        store.substring(qStart, qEnd),
        reference.substring(qStart, qEnd),
        reason: 'step $step substring',
      );
    }
  });

  test('chunked virtual text compacts without changing content', () {
    final store = EditorVirtualText()..setText('abcdef');
    for (var i = 0; i < 700; i++) {
      store.replaceRange(store.length, store.length, 'z');
    }
    expect(store.length, 706);
    expect(store.text, 'abcdef${'z' * 700}');
  });
}
