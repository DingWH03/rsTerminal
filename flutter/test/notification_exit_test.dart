import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/app.dart';
import 'package:rsterm/src/app/bridge.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/features/files/editor_state.dart';
import 'package:rsterm/src/rust/api/types.dart';

import 'test_support.dart';

class _ExitBridge extends Bridge {
  final List<String> closedSessions = [];

  @override
  Future<OpResult> closeSession(String id) async {
    closedSessions.add(id);
    return const OpResult(ok: true);
  }
}

BootstrapData _bootstrap() {
  final profile = newProfile().copyWith(isDefault: true);
  return BootstrapData(
    appVersion: 'test',
    configDir: '/tmp/rsterm-exit-test',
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
      configDir: '/tmp/rsterm-exit-test',
      shortcuts: const [],
    ),
    profiles: [profile],
    connections: const [],
    commands: const [],
    users: const [],
    sshKeys: const [],
    syntaxPaletteDark: testSyntaxPalette(),
    syntaxPaletteLight: testSyntaxPalette(),
    dbEncrypted: false,
  );
}

EditorDocumentHandle _handle({String editId = 'edit-1'}) {
  return EditorDocumentHandle(
    FileOpenData(
      kind: 'text',
      sessionId: 's1',
      pane: 'terminal',
      name: 'notes.txt',
      localPath: '/tmp/notes.txt',
      content: 'draft',
      size: BigInt.from(5),
      modified: 'm1',
      remote: false,
      openId: '',
      editId: editId,
      pageCount: 1,
      pageSize: 512 * 1024,
      pageRevision: BigInt.one,
      message: null,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late L10n l10n;
  setUpAll(() async {
    l10n = await L10n.load('en');
  });

  test(
    'notification exit closes sessions and exits when no documents dirty',
    () async {
      final bridge = _ExitBridge();
      var exitCalls = 0;
      final controller = AppController(
        bridge: bridge,
        bootstrap: _bootstrap(),
        l10n: l10n,
        runtimeTicker: false,
        exitApp: () async => exitCalls++,
      );
      addTearDown(controller.dispose);
      controller.sessions = const [
        SessionInfo(
          id: 's1',
          number: 1,
          kind: 'terminal',
          label: 'local',
          name: 'local',
          connType: 'local',
          state: 'connected',
          unread: 0,
          ports: [],
          activePort: 0,
          title: 'Local',
        ),
      ];
      await controller.exitFromNotification();
      expect(exitCalls, 1);
      expect(bridge.closedSessions, ['s1']);
      expect(controller.sessions, isEmpty);
      expect(controller.shuttingDown, isTrue);
    },
  );

  test(
    'notification exit stays running when dirty document close is cancelled',
    () async {
      final bridge = _ExitBridge();
      var exitCalls = 0;
      final controller = AppController(
        bridge: bridge,
        bootstrap: _bootstrap(),
        l10n: l10n,
        runtimeTicker: false,
        exitApp: () async => exitCalls++,
      );
      addTearDown(controller.dispose);
      final handle = _handle();
      addTearDown(handle.disposeNotifiers);
      handle.requestClose = () async {
        // User cancelled or save failed: the document remains open.
      };
      controller.editorDocuments[handle.editId] = handle;
      controller.sessions = const [
        SessionInfo(
          id: 's1',
          number: 1,
          kind: 'terminal',
          label: 'local',
          name: 'local',
          connType: 'local',
          state: 'connected',
          unread: 0,
          ports: [],
          activePort: 0,
          title: 'Local',
        ),
      ];

      await controller.exitFromNotification();
      expect(exitCalls, 0);
      expect(bridge.closedSessions, isEmpty);
      expect(controller.sessions, hasLength(1));
      expect(controller.shuttingDown, isFalse);
      expect(controller.editorDocuments, contains(handle.editId));
    },
  );

  test(
    'notification exit proceeds after dirty document is confirmed closed',
    () async {
      final bridge = _ExitBridge();
      var exitCalls = 0;
      final controller = AppController(
        bridge: bridge,
        bootstrap: _bootstrap(),
        l10n: l10n,
        runtimeTicker: false,
        exitApp: () async => exitCalls++,
      );
      addTearDown(controller.dispose);
      final handle = _handle();
      addTearDown(handle.disposeNotifiers);
      handle.requestClose = () async {
        controller.editorDocuments.remove(handle.editId);
      };
      controller.editorDocuments[handle.editId] = handle;

      await controller.exitFromNotification();
      expect(exitCalls, 1);
      expect(controller.shuttingDown, isTrue);
      expect(controller.editorDocuments, isEmpty);
    },
  );
}
