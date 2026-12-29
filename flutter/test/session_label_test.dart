import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/rust/api/types.dart';

SessionInfo _session({
  required String kind,
  required String label,
  String? name,
  String? host,
  String? activity,
  String connType = 'local',
  String? savedConnectionId,
  String? cwd = '/tmp/work',
}) => SessionInfo(
  id: 's1',
  kind: kind,
  label: label,
  name: name ?? label,
  host: host,
  activity: activity,
  connType: kind == 'files' ? 'files' : connType,
  savedConnectionId: savedConnectionId,
  profileId: null,
  state: 'connected',
  disconnectMessage: null,
  unread: 0,
  ports: const [],
  activePort: 0,
  cwd: cwd,
  title: '',
  keyInstallCommand: null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('local file manager name follows the UI language', () async {
    final en = await L10n.load('en');
    final zh = en.withLanguage('zh_cn');
    final local = _session(kind: 'files', label: 'File Manager');
    expect(local.displayName(en), 'File Manager');
    expect(local.displayName(zh), '文件管理器');

    final remote = _session(
      kind: 'files',
      label: 'Production',
      host: '10.0.0.5',
      savedConnectionId: 'c1',
    );
    expect(remote.displayIdentity(zh), 'Production(10.0.0.5)');
  });

  test(
    'session identity shows host once and never shows a dynamic activity',
    () {
      final named = _session(
        kind: 'terminal',
        label: 'vim main.rs',
        name: 'Prod',
        host: '10.0.0.5',
        activity: 'vim main.rs',
        connType: 'ssh',
        savedConnectionId: 'c1',
      );
      expect(
        named.displayIdentity(L10n(en: const {}, zh: const {}, language: 'en')),
        'Prod(10.0.0.5)',
      );

      final hostOnly = _session(
        kind: 'terminal',
        label: '10.0.0.5',
        name: '10.0.0.5',
        host: '10.0.0.5',
        connType: 'ssh',
      );
      expect(
        hostOnly.displayIdentity(
          L10n(en: const {}, zh: const {}, language: 'en'),
        ),
        '10.0.0.5',
      );
      final defaultName = _session(
        kind: 'terminal',
        label: 'root@10.0.0.5',
        name: 'root@10.0.0.5',
        host: '10.0.0.5',
        connType: 'ssh',
      );
      expect(
        defaultName.displayIdentity(
          L10n(en: const {}, zh: const {}, language: 'en'),
        ),
        'root@10.0.0.5',
      );
    },
  );

  test('secondary line prefers activity when busy and cwd when idle', () {
    final busy = _session(
      kind: 'terminal',
      label: 'vim',
      name: 'Prod',
      activity: 'vim main.rs',
      cwd: '/srv/app',
    );
    final idle = _session(
      kind: 'terminal',
      label: 'Prod',
      name: 'Prod',
      cwd: '/srv/app',
    );
    final noCwd = _session(
      kind: 'terminal',
      label: 'Prod',
      name: 'Prod',
      cwd: null,
      connType: 'ssh',
    );
    expect(busy.sessionSubtitle(), 'vim main.rs');
    expect(idle.sessionSubtitle(), '/srv/app');
    expect(noCwd.sessionSubtitle(), 'ssh');
  });
}
