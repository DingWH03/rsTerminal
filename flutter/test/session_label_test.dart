import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/rust/api/types.dart';

SessionInfo _session({
  required String kind,
  required String label,
  String? savedConnectionId,
}) => SessionInfo(
  id: 's1',
  kind: kind,
  label: label,
  connType: kind == 'files' ? 'files' : 'local',
  savedConnectionId: savedConnectionId,
  profileId: null,
  state: 'connected',
  disconnectMessage: null,
  unread: 0,
  ports: const [],
  activePort: 0,
  cwd: '/tmp/work',
  title: '',
  keyInstallCommand: null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('local file manager name follows the UI language', () async {
    final en = await L10n.load('en');
    final zh = en.withLanguage('zh_cn');
    final local = _session(kind: 'files', label: 'File Manager');
    expect(local.displayLabel(en), 'File Manager');
    expect(local.displayLabel(zh), '文件管理器');

    final remote = _session(
      kind: 'files',
      label: 'Production',
      savedConnectionId: 'c1',
    );
    expect(remote.displayLabel(zh), 'Production');
    final terminal = _session(kind: 'terminal', label: 'ssh-box');
    expect(terminal.displayLabel(zh), 'ssh-box');
  });
}
