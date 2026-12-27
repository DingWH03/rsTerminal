import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/diagnostics.dart';
import 'package:rsterm/src/app/diagnostics_log.dart';
import 'package:rsterm/src/rust/api/types.dart';

void main() {
  test(
    'diagnostics text includes runtime details and redacted log excerpt',
    () {
      final prefs = PrefsData(
        language: 'en',
        uiTheme: 'dark',
        inputMode: 'pointer',
        monitorRemoteFiles: true,
        checkUpdates: false,
        updateCheckPrompted: true,
        textOpenMode: 'internal',
        editorFontSize: 12,
        editorShowSearch: false,
        editorWordWrap: false,
        editorSearchWidth: 246,
        fileViewMode: 'details',
        filePaneLayout: 'dual',
        fileShowHidden: false,
        terminalStatusBar: true,
        fileDragMode: 'copy',
        paneAccentColors: Uint32List(0),
        functionPaneWidth: null,
        configDir: '/tmp/rsterm-config',
        shortcuts: const [],
      );
      final text = buildDiagnosticsText(
        appVersion: '1.3.0',
        platform: 'linux',
        configDir: '/tmp/rsterm-config',
        homeDir: '/tmp/home',
        defaultShell: '/bin/sh',
        capabilities: const AppCapabilities(
          localTerminal: true,
          ssh: true,
          serial: false,
          ble: true,
          platform: 'linux',
        ),
        prefs: prefs,
        dbEncrypted: true,
        remoteBridge: false,
        logTail: 'password=supersecret\nweb --token abc123',
        generatedAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
      );
      expect(text, contains('Version: 1.3.0'));
      expect(text, contains('Platform: linux'));
      expect(text, contains('Config directory: /tmp/rsterm-config'));
      expect(text, contains('Log file: /tmp/rsterm-config/logs/rsterm.log'));
      expect(text, contains('Database encrypted: true'));
      expect(text, contains('update_check_prompted=true'));
      expect(text, contains('password=<redacted>'));
      expect(text, contains('--token <redacted>'));
      expect(text, isNot(contains('supersecret')));
      expect(text, isNot(contains('abc123')));
    },
  );

  test('redacts common secrets and builds stable bundle names', () {
    const sample = '''
Authorization: Bearer abc.def
RSTERM_WEB_TOKEN=tok-123
RSTERM_DB_PASSWORD=pw-456
SSH passphrase: hunter2
''';
    final redacted = redactDiagnosticSecrets(sample);
    expect(redacted, contains('Authorization: <redacted>'));
    expect(redacted, contains('RSTERM_WEB_TOKEN=<redacted>'));
    expect(redacted, contains('RSTERM_DB_PASSWORD=<redacted>'));
    expect(redacted, isNot(contains('abc.def')));
    expect(redacted, isNot(contains('tok-123')));
    expect(redacted, isNot(contains('pw-456')));
    expect(redacted, isNot(contains('hunter2')));
    expect(
      diagnosticsFileName(DateTime.utc(2026, 12, 27, 13, 5, 9)),
      'rsterm-diagnostics-20261227-130509.txt',
    );
  });

  test('reads a bounded redacted tail from the active log file', () async {
    final dir = await Directory.systemTemp.createTemp('rsterm-diag-test-');
    addTearDown(() => dir.delete(recursive: true));
    final logs = Directory('${dir.path}/logs')..createSync(recursive: true);
    File('${logs.path}/rsterm.log').writeAsStringSync(
      List.generate(200, (i) => 'line $i token=secret$i').join('\n'),
    );
    final tail = await readDiagnosticsLogTail(dir.path, maxLines: 5);
    expect(tail, isNotNull);
    final lines = tail!.split('\n');
    expect(lines, hasLength(5));
    expect(lines.last, contains('line 199'));
    expect(tail, contains('token=<redacted>'));
    expect(tail, isNot(contains('secret')));
    expect(await readDiagnosticsLogTail(''), isNull);
  });
}
