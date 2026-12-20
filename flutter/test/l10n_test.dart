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
    expect(en.t('cmd_install_key'), 'Install current key');
    expect(zh.t('cmd_install_key'), '安装当前密钥');
    expect(en.t('auth_user_credentials_required'), isNotEmpty);
    expect(zh.t('ssh_key_delete_in_use'), contains('删除'));
    expect(en.t('ssh_key_export_overwrite_title'), isNotEmpty);
    expect(zh.t('ssh_key_export_overwrite_title'), isNotEmpty);
  });
}
