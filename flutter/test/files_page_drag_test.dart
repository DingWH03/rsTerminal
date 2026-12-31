import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/app/app.dart';
import 'package:rsterm/src/app/bridge.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/features/files/files_page.dart';
import 'package:rsterm/src/rust/api/types.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

import 'test_support.dart';

class _FilesBridge extends Bridge {
  _FilesBridge(this.frame);

  final FileManagerFrame frame;
  final prepared = <(String, List<String>)>[];

  @override
  Future<OpResult> savePrefs(PrefsData prefs) async => const OpResult(ok: true);

  @override
  Future<int> filesRevision(String id) async => 1;

  @override
  Future<FileManagerFrame?> filesFrame(String id) async => frame;

  @override
  Future<List<FileEntryData>> filesListChildren(
    String id,
    String pane,
    String path,
  ) async => const [];

  @override
  Future<FileDragData> filesPrepareDrag(
    String id,
    String pane,
    List<String> names,
  ) async {
    prepared.add((pane, List<String>.of(names)));
    return FileDragData(
      paths: [for (final name in names) '/tmp/$name'],
      tempDir: null,
      shellIdList: null,
      virtualFiles: const [],
      error: null,
    );
  }
}

BootstrapData _bootstrap(String viewMode) => BootstrapData(
  appVersion: '1.3.0',
  configDir: '/tmp/rsterm',
  homeDir: '/tmp',
  defaultShell: '/bin/sh',
  capabilities: const AppCapabilities(
    localTerminal: true,
    ssh: true,
    serial: false,
    ble: false,
    platform: 'windows',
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
    fileViewMode: viewMode,
    filePaneLayout: 'single',
    fileShowHidden: false,
    terminalStatusBar: true,
    terminalAutoHighlight: true,
    terminalConfirmCopy: true,
    terminalConfirmPaste: true,
    fileDragMode: 'move',
    paneAccentColors: Uint32List(0),
    functionPaneWidth: null,
    configDir: '/tmp/rsterm',
    shortcuts: const [],
  ),
  profiles: [newProfile().copyWith(isDefault: true)],
  connections: const [],
  commands: const [],
  users: const [],
  sshKeys: const [],
  syntaxPaletteDark: testSyntaxPalette(),
  syntaxPaletteLight: testSyntaxPalette(),
  dbEncrypted: false,
);

FileManagerFrame _frame() => FileManagerFrame(
  sessionId: 's1',
  title: 'Local',
  mode: 'local_dual',
  panes: [
    FilePaneData(
      pane: 'right',
      cwd: r'C:\work',
      entries: [
        FileEntryData(
          name: 'docs',
          isDir: true,
          isSymlink: false,
          size: BigInt.zero,
        ),
        FileEntryData(
          name: 'notes.txt',
          isDir: false,
          isSymlink: false,
          size: BigInt.from(12),
        ),
      ],
      loading: false,
      sortKey: 'name',
      sortAsc: true,
      filter: '',
      showHidden: false,
      exists: true,
      storageTotal: BigInt.zero,
      storageAvail: BigInt.zero,
    ),
  ],
  activePane: 'right',
  clipboardCount: 0,
  clipboardCut: false,
  clipboardFromRemote: false,
  transfer: const TransferData(
    active: false,
    progress: 0,
    label: '',
    failed: false,
    cancelled: false,
    queued: 0,
    pendingFiles: 0,
    files: [],
    tasks: [],
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late L10n l10n;
  setUpAll(() async {
    l10n = await L10n.load('en');
  });

  testWidgets('folder rows keep drag sources in every file view', (
    tester,
  ) async {
    for (final mode in ['list', 'details', 'grid']) {
      final bridge = _FilesBridge(_frame());
      final controller =
          AppController(
              bridge: bridge,
              bootstrap: _bootstrap(mode),
              l10n: l10n,
              runtimeTicker: false,
            )
            ..sessions = [
              const SessionInfo(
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
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        AppScope(
          controller: controller,
          child: const MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 620,
                child: FilesPage(sessionId: 's1'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('docs'), findsOneWidget, reason: mode);
      expect(find.text('notes.txt'), findsOneWidget, reason: mode);
      expect(
        find.ancestor(
          of: find.text('docs'),
          matching: find.byType(BaseDraggableWidget),
        ),
        findsOneWidget,
        reason: 'folder row must be draggable in $mode view',
      );
      expect(
        find.ancestor(
          of: find.text('notes.txt'),
          matching: find.byType(BaseDraggableWidget),
        ),
        findsOneWidget,
        reason: 'file row must be draggable in $mode view',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });
}
