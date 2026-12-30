import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/app_controller.dart';
import 'package:rsterm/src/app/bridge.dart';
import 'package:rsterm/src/app/diagnostics.dart';
import 'package:rsterm/src/app/editor_ipc.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/diagnostics_export.dart';
import 'package:rsterm/src/rust/api/types.dart';

import 'test_support.dart';

PrefsData _prefs() => PrefsData(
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
  terminalConfirmCopy: true,
  terminalConfirmPaste: true,
  fileDragMode: 'copy',
  paneAccentColors: Uint32List(0),
  functionPaneWidth: null,
  configDir: '/tmp/rsterm-config',
  shortcuts: const [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('diagnostics text includes resolved log path and Rust-tail excerpt', () {
    final text = buildDiagnosticsText(
      appVersion: '1.3.3',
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
      prefs: _prefs(),
      dbEncrypted: true,
      remoteBridge: false,
      logFilePath: '/var/log/rsterm/rsterm.log',
      logTail: 'line 1\npassword=<redacted>',
      generatedAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
    );
    expect(text, contains('Version: 1.3.3'));
    expect(text, contains('Platform: linux'));
    expect(text, contains('Config directory: /tmp/rsterm-config'));
    expect(text, contains('Log file: /var/log/rsterm/rsterm.log'));
    expect(text, contains('Database encrypted: true'));
    expect(text, contains('update_check_prompted=true'));
    expect(text, contains('--- Recent log excerpt (secrets redacted) ---'));
    expect(text, contains('password=<redacted>'));
    expect(text, contains('line 1'));
  });

  test('diagnostics text omits the excerpt when no tail is available', () {
    final text = buildDiagnosticsText(
      appVersion: '1.3.3',
      platform: 'linux',
      configDir: '/tmp/rsterm-config',
      homeDir: '/tmp/home',
      defaultShell: '/bin/sh',
      capabilities: const AppCapabilities(
        localTerminal: true,
        ssh: true,
        serial: false,
        ble: false,
        platform: 'linux',
      ),
      prefs: _prefs(),
      dbEncrypted: false,
      remoteBridge: true,
      logFilePath: null,
      logTail: null,
    );
    expect(text, contains('--- No readable log excerpt ---'));
    expect(text, contains('Remote bridge: true'));
  });

  test('diagnostics filename helper uses UTC timestamp', () {
    expect(
      diagnosticsFileName(DateTime.utc(2026, 12, 27, 13, 5, 9)),
      'rsterm-diagnostics-20261227-130509.txt',
    );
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
  test('editor IPC round-trips diagnostics path and tail', () async {
    final l10n = await L10n.load('en');
    final dir = await Directory.systemTemp.createTemp('rsterm-ipc-diag-');
    addTearDown(() => dir.delete(recursive: true));
    final bridge = _DiagnosticsBridge();
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(),
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    await EditorIpcServer.instance.start(controller);
    addTearDown(EditorIpcServer.instance.stop);
    final endpoint = EditorIpcServer.instance.endpointPath;
    if (endpoint == null) return; // non-Linux pipe platform
    final client = RemoteEditorClient(endpoint);
    addTearDown(client.dispose);
    await client.connect();
    expect(await client.diagnosticsLogPath(), '/var/log/rsterm/rsterm.log');
    expect(
      await client.diagnosticsLogTail(maxLines: 3, maxBytes: 20),
      'redacted-tail:3:20',
    );
  }, skip: Platform.isWindows);
}

class _DiagnosticsBridge extends Bridge {
  @override
  Future<TextEditApplyResultData> filesTextApplyEdit(
    String id,
    String editId,
    int pageIndex,
    int start,
    int end,
    String replacement, {
    BigInt? expectedRevision,
  }) async => TextEditApplyResultData(
    ok: true,
    revision: BigInt.from(2),
    lineCount: 3,
    newlines: 2,
    maxColumns: 7,
    error: null,
  );

  @override
  Future<List<TextHighlightSpanData>> filesTextSearchHighlights(
    String id,
    String editId,
    int pageIndex,
    String query, {
    required bool caseSensitive,
    required bool wholeWord,
    required bool useRegex,
    required int rangeStart,
    required int rangeEnd,
    int limit = 4000,
  }) async => const [TextHighlightSpanData(start: 1, end: 4, kind: 'search')];

  @override
  Future<String?> diagnosticsLogPath() async => '/var/log/rsterm/rsterm.log';

  @override
  Future<String?> diagnosticsLogTail({
    int maxLines = 160,
    int maxBytes = 16384,
  }) async => 'redacted-tail:$maxLines:$maxBytes';
}

BootstrapData _bootstrap({String configDir = '/tmp/rsterm-config'}) =>
    BootstrapData(
      appVersion: '1.3.3',
      configDir: configDir,
      homeDir: '/tmp/home',
      defaultShell: '/bin/sh',
      capabilities: const AppCapabilities(
        localTerminal: true,
        ssh: true,
        serial: false,
        ble: false,
        platform: 'linux',
      ),
      prefs: _prefs(),
      profiles: const [],
      connections: const [],
      commands: const [],
      users: const [],
      sshKeys: const [],
      syntaxPaletteDark: testSyntaxPalette(),
      syntaxPaletteLight: testSyntaxPalette(),
      dbEncrypted: false,
    );
