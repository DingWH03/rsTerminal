import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/l10n.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reuses the Rust locale catalogues', () async {
    final en = await L10n.load('en');
    final zh = await L10n.load('zh_cn');
    expect(en.t('copy'), 'Copy');
    expect(zh.t('copy'), '复制');
    expect(en.t('quit_with_sessions_body', {'count': 3}), contains('3'));
  });
}
