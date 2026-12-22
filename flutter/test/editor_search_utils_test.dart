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
}
