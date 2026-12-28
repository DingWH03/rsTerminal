import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/features/files/syntax/highlighting_text_controller.dart';
import 'package:rsterm/src/features/files/syntax/syntax_highlighter.dart';
import 'package:rsterm/src/rust/api/types.dart';

SyntaxPalette _palette() => SyntaxPalette.fromData(
  const SyntaxPaletteData(
    keyword: 0xFF112233,
    typeName: 0xFF223344,
    string: 0xFF334455,
    comment: 0xFF445566,
    number: 0xFF556677,
    operatorColor: 0xFF667788,
    bracket: 0xFF778899,
    key: 0xFF8899AA,
    logError: 0xFFAA1122,
    logWarning: 0xFFBB2233,
    logInfo: 0xFFCC3344,
    logSuccess: 0xFFDD4455,
    logDebug: 0xFFEE5566,
  ),
);

void main() {
  test('maps backend token kind names', () {
    expect(syntaxTokenKindFromName('keyword'), SyntaxTokenKind.keyword);
    expect(syntaxTokenKindFromName('logError'), SyntaxTokenKind.logError);
    expect(syntaxTokenKindFromName('unknown'), isNull);
  });

  testWidgets('controller renders supplied backend tokens', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    final palette = _palette();
    final controller = HighlightingTextEditingController(
      text: 'fn main() {}',
      fileName: 'main.rs',
      lightPalette: palette,
      darkPalette: palette,
    );
    addTearDown(controller.dispose);
    controller.setSyntaxTokens(const [
      SyntaxToken(0, 2, SyntaxTokenKind.keyword),
      SyntaxToken(3, 7, SyntaxTokenKind.typeName),
    ]);
    final span = controller.buildTextSpan(
      context: ctx,
      style: const TextStyle(color: Colors.black),
      withComposing: false,
    );
    final children = span.children!.cast<TextSpan>().toList();
    final fnSpan = children.firstWhere((child) => child.text == 'fn');
    expect(fnSpan.style?.color, palette.keyword);
    final mainSpan = children.firstWhere((child) => child.text == 'main');
    expect(mainSpan.style?.color, palette.typeName);
  });

  testWidgets('controller renders more than 8000 backend tokens', (
    tester,
  ) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    const count = 9000;
    final palette = _palette();
    final controller = HighlightingTextEditingController(
      text: List.filled(count, 'fn ').join(),
      fileName: 'large.log',
      lightPalette: palette,
      darkPalette: palette,
    );
    addTearDown(controller.dispose);
    controller.setSyntaxTokens(
      List.generate(
        count,
        (i) => SyntaxToken(i * 3, i * 3 + 2, SyntaxTokenKind.keyword),
      ),
    );
    final span = controller.buildTextSpan(
      context: ctx,
      style: const TextStyle(color: Colors.black),
      withComposing: false,
    );
    final keywordColor = palette.keyword;
    final keywordSpans = span.children!
        .cast<TextSpan>()
        .where((child) => child.style?.color == keywordColor)
        .length;
    expect(keywordSpans, count);
  });
}
