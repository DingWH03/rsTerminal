import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/external_url.dart';

void main() {
  test('accepts http, https and mailto links', () {
    expect(validateExternalUrl('https://example.com/path?q=1'), isNull);
    expect(validateExternalUrl('http://localhost:8080'), isNull);
    expect(validateExternalUrl('mailto:user@example.com'), isNull);
    expect(
      normalizedExternalUrl('  https://example.com/a  '),
      'https://example.com/a',
    );
  });

  test('rejects unsafe or malformed external links', () {
    expect(validateExternalUrl(''), isNotNull);
    expect(validateExternalUrl('   '), isNotNull);
    expect(validateExternalUrl('javascript:alert(1)'), isNotNull);
    expect(validateExternalUrl('file:///etc/passwd'), isNotNull);
    expect(validateExternalUrl('intent://foo'), isNotNull);
    expect(validateExternalUrl('https://example.com/\n'), isNotNull);
    expect(validateExternalUrl('https://'), isNotNull);
    expect(validateExternalUrl('mailto:   '), isNotNull);
    expect(validateExternalUrl('https://example.com/${'a' * 4096}'), isNotNull);
  });
}
