import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/l10n.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('English and Chinese catalogues define the same keys', () async {
    Future<Set<String>> keys(String asset) async {
      final raw = await rootBundle.loadString(asset);
      return RegExp(
        r'^([A-Za-z0-9_]+):',
        multiLine: true,
      ).allMatches(raw).map((match) => match.group(1)!).toSet();
    }

    final en = await keys('assets/locales/en.yml');
    final zh = await keys('assets/locales/zh-CN.yml');
    expect(en.difference(zh), isEmpty, reason: 'missing in zh-CN.yml');
    expect(zh.difference(en), isEmpty, reason: 'missing in en.yml');
    expect(en.length, greaterThan(100));
  });

  test('locale catalogues keep top-level keys unindented', () async {
    for (final asset in ['assets/locales/en.yml', 'assets/locales/zh-CN.yml']) {
      final raw = await rootBundle.loadString(asset);
      expect(
        RegExp(r'^[ \t]+[A-Za-z0-9_]+:', multiLine: true).hasMatch(raw),
        isFalse,
        reason: '$asset has an indented top-level locale key',
      );
    }
  });

  test('reuses the Rust locale catalogues', () async {
    final en = await L10n.load('en');
    final zh = await L10n.load('zh_cn');
    expect(en.t('terminal_keyboard_hide'), 'Hide keyboard');
    expect(zh.t('terminal_keyboard_hide'), '收起键盘');
    expect(en.t('copy'), 'Copy');
    expect(zh.t('copy'), '复制');
    expect(en.t('quit_with_sessions_body', {'count': 3}), contains('3'));
    expect(en.t('cmd_install_key'), 'Install current key');
    expect(zh.t('cmd_install_key'), '安装当前密钥');
    expect(en.t('auth_user_credentials_required'), isNotEmpty);
    expect(zh.t('ssh_key_delete_in_use'), contains('删除'));
    expect(en.t('ssh_key_export_overwrite_title'), isNotEmpty);
    expect(zh.t('ssh_key_export_overwrite_title'), isNotEmpty);
    expect(en.t('settings_db_encryption_title'), 'Database encryption');
    expect(zh.t('settings_db_encryption_title'), '数据库加密');
    expect(en.t('temporary_credentials_title'), 'Temporary SSH Login');
    expect(zh.t('temporary_credentials_title'), '临时 SSH 登录');
    expect(zh.t('db_unlock_title'), isNotEmpty);
    expect(en.t('home_quick_start'), 'Quick Start');
    expect(zh.t('home_quick_start'), '快速开始');
    expect(zh.t('home_no_connections_hint'), isNotEmpty);
    expect(en.t('file_external_changed_title'), isNotEmpty);
    expect(zh.t('file_external_changed_title'), isNotEmpty);
    expect(zh.t('load_latest'), isNotEmpty);
    expect(zh.t('file_open_stage_reading'), isNotEmpty);
    expect(en.t('dont_ask_again'), "Don't ask again");
    expect(zh.t('dont_ask_again'), '不再提示');
    expect(zh.t('settings_monitor_remote_files'), isNotEmpty);
    expect(en.t('fm_pending_files', {'count': 2}), contains('2'));
    expect(en.t('fm_transfer_preparing'), isNotEmpty);
    expect(zh.t('search_whole_word'), isNotEmpty);
    expect(en.t('search_case_sensitive'), isNotEmpty);
    expect(en.t('open_internal_editor'), isNotEmpty);
    expect(en.t('editor_empty_title'), isNotEmpty);
    expect(zh.t('editor_connecting'), isNotEmpty);
    expect(en.t('editor_retry'), 'Retry');
    expect(en.t('settings_text_open_mode'), isNotEmpty);
    expect(en.t('menu_file'), 'File');
    expect(zh.t('menu_file'), '文件');
    expect(en.t('text_editor_cursor', {'line': 2, 'column': 3}), contains('2'));
    expect(en.t('text_editor_page_jump'), isNotEmpty);
    expect(en.t('editor_tab_scroll_left'), isNotEmpty);
    expect(en.t('editor_switcher_title'), 'Open files');
    expect(zh.t('editor_switcher_title'), '打开的文件');
    expect(en.t('editor_switcher_search_hint'), isNotEmpty);
    expect(zh.t('editor_switcher_no_results'), isNotEmpty);
    expect(en.t('menu_view_word_wrap'), 'Word Wrap');
    expect(zh.t('menu_view_word_wrap'), '自动换行');
    expect(en.t('menu_open_editor_page'), 'Open Editor Page');
    expect(zh.t('menu_open_editor_page'), '打开编辑器页面');
    expect(en.t('about_runtime'), 'Runtime');
    expect(zh.t('about_runtime'), '运行环境');
    expect(zh.t('color'), '颜色');
    expect(en.t('connection_mgmt'), 'Connection Management');
    expect(zh.t('connection_mgmt'), '连接管理');
  });
}
