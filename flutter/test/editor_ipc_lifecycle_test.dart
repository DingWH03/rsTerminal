import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/app.dart';
import 'package:rsterm/src/app/bridge.dart';
import 'package:rsterm/src/app/editor_ipc.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/rust/api/types.dart';

import 'test_support.dart';

class _IpcBridge extends Bridge {}

BootstrapData _bootstrap(String configDir) => BootstrapData(
  appVersion: 'test',
  configDir: configDir,
  homeDir: '/tmp',
  defaultShell: '/bin/sh',
  capabilities: const AppCapabilities(
    localTerminal: true,
    ssh: false,
    serial: false,
    ble: false,
    platform: 'linux',
  ),
  prefs: PrefsData(
    language: 'en',
    uiTheme: 'dark',
    inputMode: 'pointer',
    monitorRemoteFiles: false,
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
    configDir: configDir,
    shortcuts: const [],
  ),
  profiles: const [],
  connections: const [],
  commands: const [],
  users: const [],
  sshKeys: const [],
  syntaxPaletteDark: testSyntaxPalette(),
  syntaxPaletteLight: testSyntaxPalette(),
  dbEncrypted: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'closing editor connection finishes pending close-handshake immediately',
    () async {
      final l10n = await L10n.load('en');
      final dir = await Directory.systemTemp.createTemp('rsterm-ipc-close-');
      addTearDown(() => dir.delete(recursive: true));
      final controller = AppController(
        bridge: _IpcBridge(),
        bootstrap: _bootstrap(dir.path),
        l10n: l10n,
        runtimeTicker: false,
      );
      addTearDown(controller.dispose);
      await EditorIpcServer.instance.start(controller);
      addTearDown(EditorIpcServer.instance.stop);
      final endpoint = EditorIpcServer.instance.endpointPath;
      if (endpoint == null) return; // Windows uses inherited stdio pipes.
      final client = RemoteEditorClient(endpoint);
      addTearDown(client.dispose);
      await client.connect();
      final never = Completer<bool>();
      client.onCloseDocumentsRequested = (_) => never.future;

      final stopwatch = Stopwatch()..start();
      final future = EditorIpcServer.instance.requestCloseDocuments(
        timeout: const Duration(seconds: 5),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      client.dispose();
      final allowed = await future;
      stopwatch.stop();
      expect(allowed, isFalse);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
    },
    skip: Platform.isWindows,
  );

  test(
    'editor close handshake times out with a bounded wait',
    () async {
      final l10n = await L10n.load('en');
      final dir = await Directory.systemTemp.createTemp('rsterm-ipc-timeout-');
      addTearDown(() => dir.delete(recursive: true));
      final controller = AppController(
        bridge: _IpcBridge(),
        bootstrap: _bootstrap(dir.path),
        l10n: l10n,
        runtimeTicker: false,
      );
      addTearDown(controller.dispose);
      await EditorIpcServer.instance.start(controller);
      addTearDown(EditorIpcServer.instance.stop);
      final endpoint = EditorIpcServer.instance.endpointPath;
      if (endpoint == null) return; // Windows uses inherited stdio pipes.
      final client = RemoteEditorClient(endpoint);
      addTearDown(client.dispose);
      await client.connect();
      final never = Completer<bool>();
      client.onCloseDocumentsRequested = (_) => never.future;

      final stopwatch = Stopwatch()..start();
      final allowed = await EditorIpcServer.instance.requestCloseDocuments(
        timeout: const Duration(milliseconds: 80),
      );
      stopwatch.stop();
      expect(allowed, isFalse);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
    },
    skip: Platform.isWindows,
  );
}
