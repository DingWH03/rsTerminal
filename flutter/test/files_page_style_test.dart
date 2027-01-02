import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/app/app.dart';
import 'package:rsterm/src/app/bridge.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/features/files/file_entry_tile.dart';
import 'package:rsterm/src/features/files/files_page.dart';
import 'package:rsterm/src/rust/api/types.dart';

import 'test_support.dart';

class _StyleBridge extends Bridge {
  _StyleBridge(this.frame);

  final FileManagerFrame frame;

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
}

BootstrapData _bootstrap() => BootstrapData(
  appVersion: 'test',
  configDir: '/tmp/rsterm',
  homeDir: '/home/dwh',
  defaultShell: '/bin/sh',
  capabilities: const AppCapabilities(
    localTerminal: true,
    ssh: true,
    serial: false,
    ble: false,
    platform: 'linux',
  ),
  prefs: PrefsData(
    language: 'en',
    uiTheme: 'light',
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
    filePaneLayout: 'single',
    fileShowHidden: false,
    terminalStatusBar: true,
    terminalAutoHighlight: true,
    terminalConfirmCopy: true,
    terminalConfirmPaste: true,
    fileDragMode: 'copy',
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
      cwd: '/home/dwh',
      entries: [
        FileEntryData(
          name: 'projects',
          isDir: true,
          isSymlink: false,
          size: BigInt.zero,
          modified: 1785000000,
          permissions: 'rwxr-xr-x',
          owner: 'dwh',
          group: 'dwh',
        ),
        FileEntryData(
          name: 'alpha.txt',
          isDir: false,
          isSymlink: false,
          size: BigInt.from(120),
          modified: 1785000000,
          permissions: 'rw-r--r--',
          owner: 'dwh',
          group: 'dwh',
        ),
        FileEntryData(
          name: 'notes.md',
          isDir: false,
          isSymlink: false,
          size: BigInt.from(4210),
          modified: 1785000000,
          permissions: 'rw-r--r--',
          owner: 'dwh',
          group: 'dwh',
        ),
        FileEntryData(
          name: 'beta.txt',
          isDir: false,
          isSymlink: false,
          size: BigInt.from(240),
          modified: 1785000000,
          permissions: 'rw-r--r--',
          owner: 'dwh',
          group: 'dwh',
        ),
        FileEntryData(
          name: 'gamma.txt',
          isDir: false,
          isSymlink: false,
          size: BigInt.from(360),
          modified: 1785000000,
          permissions: 'rw-r--r--',
          owner: 'dwh',
          group: 'dwh',
        ),
      ],
      loading: false,
      sortKey: 'name',
      sortAsc: true,
      filter: '',
      showHidden: false,
      exists: true,
      storageTotal: BigInt.from(1000000),
      storageAvail: BigInt.from(400000),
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

Future<void> _mount(
  WidgetTester tester, {
  required L10n l10n,
  Size size = const Size(900, 620),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final controller = AppController(
    bridge: _StyleBridge(_frame()),
    bootstrap: _bootstrap(),
    l10n: l10n,
    runtimeTicker: false,
  );
  addTearDown(controller.dispose);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  await tester.pumpWidget(
    AppScope(
      controller: controller,
      child: const MaterialApp(
        home: Scaffold(body: FilesPage(sessionId: 's1')),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Set<String> _selectedNames(WidgetTester tester) => {
  for (final tile in tester.widgetList<FileEntryTile>(
    find.byType(FileEntryTile),
  ))
    if (tile.selected) tile.name,
  for (final row in tester.widgetList<FileDetailRow>(
    find.byType(FileDetailRow),
  ))
    if (row.selected) row.name,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late L10n l10n;
  setUpAll(() async {
    l10n = await L10n.load('en');
  });

  testWidgets(
    'path bar is borderless until edited and shows names in narrow details',
    (tester) async {
      await _mount(tester, l10n: l10n, size: const Size(390, 700));
      expect(find.byKey(const ValueKey('files-path-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('files-search-bar')), findsNothing);
      expect(find.byKey(const ValueKey('files-path-edit')), findsNothing);
      expect(find.text('projects'), findsOneWidget);
      expect(find.text('notes.md'), findsOneWidget);
      expect(find.text('2 · /home/dwh'), findsNothing);

      final pathBar = find.byKey(const ValueKey('files-path-bar'));
      await tester.tap(pathBar);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('files-path-edit')), findsNothing);

      final crumb = tester.getCenter(find.text('dwh'));
      await tester.tapAt(crumb);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(crumb);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const ValueKey('files-path-edit')), findsOneWidget);
    },
  );

  testWidgets('search icon expands and close button collapses search bar', (
    tester,
  ) async {
    await _mount(tester, l10n: l10n);
    await tester.tap(find.byTooltip('Search'));
    await tester.pump();
    expect(find.byKey(const ValueKey('files-search-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-right')), findsOneWidget);
    await tester.tap(find.byTooltip('Close search'));
    await tester.pump();
    expect(find.byKey(const ValueKey('files-search-bar')), findsNothing);
    expect(find.byKey(const ValueKey('files-path-bar')), findsOneWidget);
  });

  testWidgets(
    'selection mode replaces toolbar actions and removes bottom bar',
    (tester) async {
      await _mount(tester, l10n: l10n);
      expect(find.byTooltip('New folder'), findsOneWidget);
      expect(find.byTooltip('Copy'), findsNothing);
      final normalHeader = tester.getSize(
        find.byKey(const ValueKey('files-header')),
      );
      await tester.tap(find.text('notes.md'));
      await tester.pump();
      expect(
        tester.getSize(find.byKey(const ValueKey('files-header'))),
        normalHeader,
      );
      expect(
        find.byKey(const ValueKey('files-selection-count')),
        findsOneWidget,
      );
      expect(find.byTooltip('Copy'), findsOneWidget);
      expect(find.byTooltip('Cut'), findsOneWidget);
      expect(find.byTooltip('Delete'), findsOneWidget);
      expect(find.byTooltip('New folder'), findsNothing);
      expect(find.byTooltip('Transfer tasks'), findsNothing);
      expect(find.byTooltip('Clear Selection'), findsOneWidget);
      expect(find.byTooltip('Search'), findsNothing);
      expect(find.byKey(const ValueKey('files-path-bar')), findsNothing);
      final clearX = tester.getCenter(find.byTooltip('Clear Selection')).dx;
      expect(clearX, greaterThan(800));
      await tester.tap(find.byTooltip('Clear Selection'));
      await tester.pump();
      expect(find.byTooltip('New folder'), findsOneWidget);
      expect(find.byTooltip('Copy'), findsNothing);
    },
  );

  testWidgets('narrow selection panel keeps the normal header height', (
    tester,
  ) async {
    await _mount(tester, l10n: l10n, size: const Size(390, 700));
    final normalHeader = tester.getSize(
      find.byKey(const ValueKey('files-header')),
    );
    await tester.tap(find.text('notes.md'));
    await tester.pump();
    expect(
      tester.getSize(find.byKey(const ValueKey('files-header'))),
      normalHeader,
    );
    expect(find.byKey(const ValueKey('files-path-bar')), findsOneWidget);
    expect(find.byTooltip('Search'), findsOneWidget);
    final count = tester.getCenter(
      find.byKey(const ValueKey('files-selection-count')),
    );
    expect(count.dx, lessThan(100));
    for (final tooltip in ['Copy', 'Cut', 'Delete', 'Clear Selection']) {
      final center = tester.getCenter(find.byTooltip(tooltip));
      expect(center.dx, greaterThan(200), reason: tooltip);
      expect(center.dy, lessThan(50), reason: tooltip);
    }
  });

  testWidgets(
    'plain click toggles sole selection and ctrl / shift follow Windows rules',
    (tester) async {
      await _mount(tester, l10n: l10n);
      await tester.tap(find.text('alpha.txt'));
      await tester.pump();
      expect(_selectedNames(tester), {'alpha.txt'});

      await tester.tap(find.text('beta.txt'));
      await tester.pump();
      expect(_selectedNames(tester), {'beta.txt'});

      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 420));
      });
      await tester.tap(find.text('beta.txt'));
      await tester.pump();
      expect(_selectedNames(tester), isEmpty);

      await tester.tap(find.text('alpha.txt'));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.text('beta.txt'));
      await tester.pump();
      await tester.tap(find.text('alpha.txt'));
      await tester.pump();
      expect(_selectedNames(tester), {'beta.txt'});
      await tester.tap(find.text('beta.txt'));
      await tester.pump();
      expect(_selectedNames(tester), isEmpty);

      await tester.tap(find.text('notes.md'));
      await tester.pump();
      await tester.tap(find.text('alpha.txt'));
      await tester.pump();
      expect(_selectedNames(tester), {'notes.md', 'alpha.txt'});
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

      await tester.tap(find.text('gamma.txt'));
      await tester.pump();
      expect(_selectedNames(tester), {'gamma.txt'});
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(find.text('alpha.txt'));
      await tester.pump();
      expect(_selectedNames(tester), {
        'alpha.txt',
        'notes.md',
        'beta.txt',
        'gamma.txt',
      });
      await tester.tap(find.text('beta.txt'));
      await tester.pump();
      expect(_selectedNames(tester), {'beta.txt', 'gamma.txt'});

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.text('projects'));
      await tester.pump();
      expect(_selectedNames(tester), {
        'projects',
        'alpha.txt',
        'notes.md',
        'beta.txt',
        'gamma.txt',
      });
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    },
  );

  testWidgets('clicking blank body area clears selection', (tester) async {
    await _mount(tester, l10n: l10n);
    await tester.tap(find.text('alpha.txt'));
    await tester.pump();
    expect(_selectedNames(tester), {'alpha.txt'});
    await tester.tapAt(const Offset(450, 520));
    await tester.pump();
    expect(_selectedNames(tester), isEmpty);
    expect(find.byTooltip('New folder'), findsOneWidget);
  });
}
