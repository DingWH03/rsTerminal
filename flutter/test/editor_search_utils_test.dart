import 'package:flutter/services.dart' show TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/features/files/editor_search_utils.dart';

void main() {
  test('uses a non-empty selection as the search query', () {
    const text = 'alpha beta gamma';
    expect(
      searchQueryFromSelection(
        text,
        const TextSelection(baseOffset: 6, extentOffset: 10),
      ),
      'beta',
    );
    expect(
      searchQueryFromSelection(
        text,
        const TextSelection(baseOffset: 10, extentOffset: 6),
      ),
      'beta',
    );
    expect(
      searchQueryFromSelection(
        '  hello  ',
        const TextSelection(baseOffset: 0, extentOffset: 9),
      ),
      'hello',
    );
  });

  test('ignores collapsed, invalid and whitespace-only selections', () {
    const text = 'alpha';
    expect(
      searchQueryFromSelection(text, const TextSelection.collapsed(offset: 2)),
      isNull,
    );
    expect(
      searchQueryFromSelection(
        text,
        const TextSelection(baseOffset: -1, extentOffset: -1),
      ),
      isNull,
    );
    expect(
      searchQueryFromSelection(
        '   ',
        const TextSelection(baseOffset: 0, extentOffset: 3),
      ),
      isNull,
    );
  });

  test('finds all visible search highlight ranges', () {
    expect(
      findSearchHighlightRanges(
        'Cat scatter cat\n中文 cat',
        'cat',
        caseSensitive: true,
        wholeWord: false,
        regex: false,
      ),
      [(5, 8), (12, 15), (19, 22)],
    );
    expect(
      findSearchHighlightRanges(
        'Cat scatter cat',
        'cat',
        caseSensitive: false,
        wholeWord: true,
        regex: false,
      ),
      [(0, 3), (12, 15)],
    );
    expect(
      findSearchHighlightRanges(
        'a1 b22 a333',
        r'[ab]\d+',
        caseSensitive: true,
        wholeWord: false,
        regex: true,
      ),
      [(0, 2), (3, 6), (7, 11)],
    );
    expect(
      findSearchHighlightRanges(
        'abc',
        '(',
        caseSensitive: true,
        wholeWord: false,
        regex: true,
      ),
      isEmpty,
    );
  });
}
