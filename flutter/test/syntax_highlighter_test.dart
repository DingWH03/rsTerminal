import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/features/files/syntax/builtin_syntax_highlighter.dart';
import 'package:rsterm/src/features/files/syntax/syntax_highlighter.dart';

void main() {
  test('log fallback highlights brackets and keywords', () {
    registerBuiltinSyntaxHighlighters();
    final highlighter = SyntaxHighlighterRegistry.instance.forFile('app.log');
    expect(highlighter, isNotNull);
    final tokens = highlighter!.tokenize(
      '[ERROR] successfully opened 127.0.0.1',
    );
    final kinds = tokens.map((t) => t.kind).toList();
    expect(kinds, contains(SyntaxTokenKind.bracket));
    expect(kinds, contains(SyntaxTokenKind.logError));
    expect(kinds, contains(SyntaxTokenKind.logSuccess));
  });

  test('language provider is selected by extension', () {
    registerBuiltinSyntaxHighlighters();
    final registry = SyntaxHighlighterRegistry.instance;
    expect(registry.forFile('main.rs')?.id, 'rust');
    expect(registry.forFile('app.py')?.id, 'python');
    final tokens = registry
        .forFile('main.rs')!
        .tokenize('fn main() { let x = 1; }');
    expect(tokens.any((t) => t.kind == SyntaxTokenKind.keyword), isTrue);
    expect(tokens.any((t) => t.kind == SyntaxTokenKind.number), isTrue);
  });
}
