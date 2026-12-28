import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/diagnostics.dart';
import 'package:rsterm/src/app/diagnostics_export.dart';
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
        terminalAutoHighlight: true,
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

  test('redacts prefixed, quoted, multi-word and CLI secrets', () {
    const sample = '''
Authorization: Bearer abc.def
Proxy-Authorization: Basic xyz
RSTERM_WEB_TOKEN=tok-123
RSTERM_DB_PASSWORD=pw-456
SSH_PASSWORD=ssh-secret
ANDROID_KEY_PASSWORD="android secret with spaces"
GPG_PASSPHRASE='gpg secret'
MY_SECRET=multi word secret continues
{"password": "json secret"}
MY_SECRET: "yaml secret"
web --token=cli-secret
web --api-key "cli quoted secret" --other value
SSH passphrase: hunter2
normal user=alice line
''';
    final redacted = redactDiagnosticSecrets(sample);
    expect(redacted, contains('Authorization: <redacted>'));
    expect(redacted, contains('Proxy-Authorization: <redacted>'));
    expect(redacted, contains('RSTERM_WEB_TOKEN=<redacted>'));
    expect(redacted, contains('RSTERM_DB_PASSWORD=<redacted>'));
    expect(redacted, contains('SSH_PASSWORD=<redacted>'));
    expect(redacted, contains('ANDROID_KEY_PASSWORD=<redacted>'));
    expect(redacted, contains('GPG_PASSPHRASE=<redacted>'));
    expect(redacted, contains('MY_SECRET=<redacted>'));
    expect(redacted, contains('"password": <redacted>'));
    expect(redacted, contains('--token=<redacted>'));
    expect(redacted, contains('--api-key <redacted>'));
    expect(redacted, contains('normal user=alice line'));
    for (final secret in [
      'abc.def',
      'xyz',
      'tok-123',
      'pw-456',
      'ssh-secret',
      'android secret',
      'with spaces',
      'gpg secret',
      'multi word',
      'continues',
      'json secret',
      'yaml secret',
      'cli-secret',
      'cli quoted',
      'hunter2',
    ]) {
      expect(redacted, isNot(contains(secret)), reason: secret);
    }
    expect(
      diagnosticsFileName(DateTime.utc(2026, 12, 27, 13, 5, 9)),
      'rsterm-diagnostics-20261227-130509.txt',
    );
  });

  test('redacts PEM and truncated private key blocks', () {
    const sample = '''
before
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAA=
-----END OPENSSH PRIVATE KEY-----
after
-----BEGIN RSA PRIVATE KEY-----
truncated-key-body
''';
    final redacted = redactDiagnosticSecrets(sample);
    expect(redacted, contains('before'));
    expect(redacted, contains('after'));
    expect(redacted, contains('<redacted private key>'));
    expect(redacted, isNot(contains('b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAA=')));
    expect(redacted, isNot(contains('truncated-key-body')));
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

    final override = Directory('${dir.path}/custom-logs')
      ..createSync(recursive: true);
    File('${override.path}/rsterm.log').writeAsStringSync('custom-line');
    final custom = await readDiagnosticsLogTail(
      dir.path,
      logDirOverride: override.path,
    );
    expect(custom, 'custom-line');
    expect(
      diagnosticsLogFile(dir.path, logDirOverride: override.path),
      '${override.path}/rsterm.log',
    );
    expect(
      diagnosticsLogDirectory(dir.path, logDirOverride: '  /var/log/rsterm  '),
      '/var/log/rsterm',
    );
    expect(diagnosticsLogDirectory(dir.path), '${dir.path}/logs');
  });

  test('writes private diagnostics exports without overwriting', () async {
    final dir = await Directory.systemTemp.createTemp('rsterm-export-test-');
    addTearDown(() => dir.delete(recursive: true));
    final now = DateTime.utc(2026, 12, 27, 13, 5, 9);
    final first = await exportDiagnosticsText(
      'first bundle',
      configDir: dir.path,
      now: now,
    );
    final second = await exportDiagnosticsText(
      'second bundle',
      configDir: dir.path,
      now: now,
    );
    expect(first, isNot(second));
    expect(first, endsWith('rsterm-diagnostics-20261227-130509.txt'));
    expect(second, endsWith('rsterm-diagnostics-20261227-130509-1.txt'));
    expect(File(first).readAsStringSync(), 'first bundle');
    expect(File(second).readAsStringSync(), 'second bundle');
    if (!Platform.isWindows) {
      final fileMode = File(first).statSync().mode & 0x1ff;
      final dirMode =
          Directory('${dir.path}/diagnostics').statSync().mode & 0x1ff;
      expect(fileMode, 0x180, reason: 'file should be 0600');
      expect(dirMode, 0x1c0, reason: 'directory should be 0700');
    }
  });
}
