import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/app/app.dart';
import 'package:rsterm/src/app/client_memory_stats.dart';
import 'package:rsterm/src/app/bridge.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/app/shell.dart';
import 'package:rsterm/src/features/files/file_entry_tile.dart';
import 'package:rsterm/src/features/files/sidebar_files_view.dart';
import 'package:rsterm/src/features/home/home_page.dart';
import 'package:rsterm/src/features/monitor/monitor_view.dart';
import 'package:rsterm/src/rust/api/types.dart';
import 'package:rsterm/src/shared/scroll_behavior.dart';

import 'test_support.dart';

import 'package:rsterm/src/shared/motion.dart';

class _StatefulProbe extends StatefulWidget {
  const _StatefulProbe({required this.label, required this.onInit});

  final String label;
  final VoidCallback onInit;

  @override
  State<_StatefulProbe> createState() => _StatefulProbeState();
}

class _StatefulProbeState extends State<_StatefulProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => Text('probe ${widget.label}');
}

class _SidebarBridge extends Bridge {
  _SidebarBridge(this.data, {this.monitorData, this.filesData});

  final BootstrapData data;
  final MonitorData? monitorData;
  final SessionFilesData? filesData;
  String? navigatedPath;
  final renames = <(String, String)>[];
  final deletes = <List<String>>[];
  final moves = <(String, int)>[];
  int focusCalls = 0;

  @override
  Future<OpResult> terminalFilesNavigate(String id, String path) async {
    navigatedPath = path;
    return const OpResult(ok: true);
  }

  @override
  Future<OpResult> terminalFilesRename(
    String id,
    String oldName,
    String newName,
  ) async {
    renames.add((oldName, newName));
    return const OpResult(ok: true);
  }

  @override
  Future<OpResult> terminalFilesDelete(String id, List<String> names) async {
    deletes.add(List.of(names));
    return const OpResult(ok: true);
  }

  @override
  Future<BootstrapData> bootstrap() async => data;

  @override
  Future<OpResult> reorderSession(String id, int index) async {
    moves.add((id, index));
    return const OpResult(ok: true);
  }

  @override
  Future<void> focusSession(String id) async {
    focusCalls++;
  }

  @override
  Future<int> monitorRevision(String id) async => 1;

  @override
  Future<MonitorData> monitor(String id) async =>
      monitorData ?? const MonitorData(available: false, history: []);

  @override
  Future<int> terminalFilesRevision(String id) async => 1;

  @override
  Future<SessionFilesData?> terminalFiles(String id) async => filesData;

  @override
  Future<FileManagerFrame?> filesFrame(String id) async => null;
}

class _SlowSidebarBridge extends _SidebarBridge {
  _SlowSidebarBridge(super.data, {super.filesData});

  int revisionCalls = 0;
  final pendingRevisions = <Completer<int>>[];

  @override
  Future<int> terminalFilesRevision(String id) {
    revisionCalls++;
    final completer = Completer<int>();
    pendingRevisions.add(completer);
    return completer.future;
  }
}

BootstrapData _bootstrap({
  List<ConnectionData> connections = const [],
  String inputMode = 'pointer',
}) {
  final profile = newProfile().copyWith(isDefault: true);
  return BootstrapData(
    appVersion: '1.3.0',
    configDir: '/tmp/rsterm',
    homeDir: '/tmp',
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
      uiTheme: 'dark',
      inputMode: inputMode,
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
      configDir: '/tmp/rsterm',
      shortcuts: const [],
    ),
    profiles: [profile],
    connections: connections,
    commands: const [],
    users: const [],
    sshKeys: const [],
    syntaxPaletteDark: testSyntaxPalette(),
    syntaxPaletteLight: testSyntaxPalette(),
    dbEncrypted: false,
  );
}

SessionInfo _localSession() => const SessionInfo(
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
);

SessionInfo _namedSession(int number, String name, {String? id}) => SessionInfo(
  id: id ?? 's$number',
  number: number,
  kind: 'terminal',
  label: name,
  name: name,
  connType: 'local',
  state: 'connected',
  unread: 0,
  ports: const [],
  activePort: 0,
  title: name,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late L10n l10n;
  setUpAll(() async {
    l10n = await L10n.load('en');
  });

  testWidgets('sidebar switch keeps the outgoing child state during fade', (
    tester,
  ) async {
    var homeInits = 0;
    var activeInits = 0;
    Widget app(SidebarTab tab) {
      return MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(),
          child: SizedBox(
            width: 260,
            height: 240,
            child: SidebarBodySwitcher(
              tab: tab,
              child: KeyedSubtree(
                key: ValueKey(tab),
                child: tab == SidebarTab.home
                    ? _StatefulProbe(label: 'home', onInit: () => homeInits++)
                    : _StatefulProbe(
                        label: 'active',
                        onInit: () => activeInits++,
                      ),
              ),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(app(SidebarTab.home));
    expect(homeInits, 1);
    await tester.pumpWidget(app(SidebarTab.active));
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.text('probe home'), findsOneWidget);
    expect(find.text('probe active'), findsOneWidget);
    expect(homeInits, 1);
    expect(activeInits, 1);
    await tester.pump(kMotionSlow);
    await tester.pump();
    expect(find.text('probe home'), findsNothing);
    expect(find.text('probe active'), findsOneWidget);
    expect(activeInits, 1);
  });

  testWidgets('monitor view shows the connected host address above charts', (
    tester,
  ) async {
    const connection = ConnectionData(
      id: 'c1',
      name: 'server',
      connType: 'ssh',
      favorite: false,
      sshHost: '192.168.4.1',
      sshPort: 22,
      portForwards: [],
      hasSshPassword: false,
      envVars: [],
    );
    final bridge = _SidebarBridge(
      _bootstrap(connections: const [connection]),
      monitorData: const MonitorData(available: true, history: []),
    );
    final controller =
        AppController(
            bridge: bridge,
            bootstrap: bridge.data,
            l10n: l10n,
            runtimeTicker: false,
          )
          ..sessions = [
            const SessionInfo(
              id: 's1',
              number: 1,
              kind: 'terminal',
              label: 'server',
              name: 'server',
              connType: 'ssh',
              savedConnectionId: 'c1',
              state: 'connected',
              unread: 0,
              ports: [],
              activePort: 0,
              title: 'server',
            ),
          ];
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 260, height: 600, child: MonitorView()),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('192.168.4.1'), findsOneWidget);
    expect(find.text(l10n.t('sidebar_monitor_cpu')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('task switcher skips motion with reduced-motion setting', (
    tester,
  ) async {
    ClientMemoryDiagnostics.reset();
    addTearDown(ClientMemoryDiagnostics.reset);
    final bridge = _SidebarBridge(_bootstrap());
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    )..sessions = [_localSession()];
    addTearDown(controller.dispose);
    final switcherKey = GlobalKey<TaskSwitcherStageState>();
    var closed = 0;
    Widget app({required bool open}) {
      return MaterialApp(
        home: AppScope(
          controller: controller,
          child: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: TaskSwitcherStage(
              key: switcherKey,
              controller: controller,
              open: open,
              onClosed: () => closed++,
              child: const ColoredBox(color: Colors.black),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(app(open: false));
    await tester.pumpWidget(app(open: true));
    await tester.pump();
    expect(find.byKey(const ValueKey('switcher-overlay')), findsOneWidget);
    expect(controller.taskSwitcherOpen, isTrue);

    switcherKey.currentState!.dismiss();
    await tester.pump();
    expect(find.byKey(const ValueKey('switcher-overlay')), findsNothing);
    expect(controller.taskSwitcherOpen, isFalse);
    expect(closed, 1);
    expect(ClientMemoryDiagnostics.taskSwitcherTerminalFrames, 0);
    expect(ClientMemoryDiagnostics.taskSwitcherFileFrames, 0);
    expect(ClientMemoryDiagnostics.taskSwitcherSnapshots, 0);
  });

  testWidgets('monitor view renders initial data after async poll', (
    tester,
  ) async {
    final bridge = _SidebarBridge(
      _bootstrap(),
      monitorData: const MonitorData(available: true, history: []),
    );
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    )..sessions = [_localSession()];
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 260, height: 600, child: MonitorView()),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text(l10n.t('sidebar_monitor_cpu')), findsOneWidget);
    expect(find.text(l10n.t('sidebar_monitor_waiting_hint')), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('sidebar files renders initial data after async poll', (
    tester,
  ) async {
    final bridge = _SidebarBridge(
      _bootstrap(),
      filesData: SessionFilesData(
        cwd: '/tmp/demo',
        entries: [
          FileEntryData(
            name: 'README.md',
            isDir: false,
            isSymlink: false,
            size: BigInt.from(42),
            permissions: 'rw-r--r--',
            owner: 'user',
            group: 'group',
          ),
        ],
        error: null,
        loading: false,
        waitingCwd: false,
        storageTotal: BigInt.from(1000000),
        storageAvail: BigInt.from(500000),
      ),
    );
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    )..sessions = [_localSession()];
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 260, height: 600, child: SidebarFilesView()),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('/tmp/demo'), findsOneWidget);
    expect(find.text('README.md'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      tester.getSize(find.byType(FileEntryTile)).height,
      38,
      reason: 'sidebar file rows stay compact',
    );
    expect(find.byTooltip(l10n.t('fm_more_actions')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'embedded home shows workbench shortcuts, session and top connections',
    (tester) async {
      ConnectionData connection(
        String id,
        String name, {
        bool favorite = false,
        String? lastConnected,
      }) => ConnectionData(
        id: id,
        name: name,
        connType: 'ssh',
        favorite: favorite,
        lastConnected: lastConnected,
        sshHost: '10.0.0.1',
        sshPort: 22,
        portForwards: const [],
        hasSshPassword: false,
        envVars: const [],
      );
      final connections = [
        connection(
          'c0',
          'Fav Server',
          favorite: true,
          lastConnected: '2026-01-01',
        ),
        connection('c1', 'Recent 1', lastConnected: '2026-12-05'),
        connection('c2', 'Recent 2', lastConnected: '2026-12-04'),
        connection('c3', 'Recent 3', lastConnected: '2026-12-03'),
        connection('c4', 'Old 4', lastConnected: '2026-12-02'),
        connection('c5', 'Old 5', lastConnected: '2026-12-01'),
      ];
      final bridge = _SidebarBridge(_bootstrap(connections: connections));
      final controller = AppController(
        bridge: bridge,
        bootstrap: bridge.data,
        l10n: l10n,
        runtimeTicker: false,
      )..sessions = [_localSession()];
      addTearDown(controller.dispose);
      var openConnections = 0;
      var openCommands = 0;
      var openFiles = 0;
      var openMonitor = 0;
      await tester.pumpWidget(
        AppScope(
          controller: controller,
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 260,
                height: 600,
                child: HomePage(
                  embedded: true,
                  onOpenConnections: () => openConnections++,
                  onOpenCommands: () => openCommands++,
                  onOpenFiles: () => openFiles++,
                  onOpenMonitor: () => openMonitor++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text(l10n.t('home_quick_start')), findsOneWidget);
      expect(find.text(l10n.t('home_local_terminal')), findsOneWidget);
      expect(find.text(l10n.t('home_file_manager')), findsOneWidget);
      expect(find.text(l10n.t('home_new_connection')), findsOneWidget);
      expect(find.text(l10n.t('sidebar_tab_commands')), findsOneWidget);
      expect(find.text(l10n.t('home_current_session')), findsOneWidget);
      expect(
        find.text(_localSession().displayNumberedIdentity(l10n)),
        findsOneWidget,
      );
      expect(find.text(l10n.t('home_recent_connections')), findsOneWidget);
      expect(find.text('Fav Server'), findsOneWidget);
      expect(find.text('Recent 1'), findsOneWidget);
      expect(find.text('Recent 2'), findsOneWidget);
      expect(find.text('Recent 3'), findsOneWidget);
      expect(find.text('Old 4'), findsNothing);
      expect(find.text('Old 5'), findsNothing);
      expect(
        find.byKey(const ValueKey('sidebar-home-settings')),
        findsOneWidget,
      );
      expect(find.text(l10n.t('settings')), findsOneWidget);
      expect(
        tester
            .getBottomLeft(find.byKey(const ValueKey('sidebar-home-settings')))
            .dy,
        closeTo(596, 1),
      );

      await tester.tap(find.text(l10n.t('home_view_all')));
      await tester.tap(find.text(l10n.t('sidebar_tab_commands')));
      await tester.tap(find.byTooltip(l10n.t('sidebar_tab_files')));
      await tester.tap(find.byTooltip(l10n.t('sidebar_tab_monitor')));
      await tester.pump();
      expect(openConnections, 1);
      expect(openCommands, 1);
      expect(openFiles, 1);
      expect(openMonitor, 1);
    },
  );

  testWidgets('workspace quick start renders as one unified action panel', (
    tester,
  ) async {
    final bridge = _SidebarBridge(_bootstrap());
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    Widget app(double width) => AppScope(
      controller: controller,
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(width: width, height: 700, child: const HomePage()),
        ),
      ),
    );
    await tester.pumpWidget(app(820));
    await tester.pump();
    final panel = find.byKey(const ValueKey('quick-start-panel'));
    expect(panel, findsOneWidget);
    for (final key in [
      'home_local_terminal',
      'home_file_manager',
      'home_new_connection',
    ]) {
      expect(
        find.descendant(of: panel, matching: find.text(l10n.t(key))),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: panel, matching: find.byType(VerticalDivider)),
      findsNWidgets(2),
    );

    await tester.pumpWidget(app(600));
    await tester.pump();
    expect(find.byKey(const ValueKey('quick-start-panel')), findsOneWidget);
    expect(
      find.descendant(of: panel, matching: find.byType(Divider)),
      findsNWidgets(2),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('active sessions keep stable identity on the first line', (
    tester,
  ) async {
    final bridge = _SidebarBridge(_bootstrap());
    final controller =
        AppController(
            bridge: bridge,
            bootstrap: bridge.data,
            l10n: l10n,
            runtimeTicker: false,
          )
          ..sessions = [
            const SessionInfo(
              id: 's1',
              number: 1,
              kind: 'terminal',
              label: 'vim main.rs',
              name: 'Prod',
              host: '10.0.0.5',
              activity: 'vim main.rs',
              connType: 'ssh',
              savedConnectionId: 'c1',
              state: 'connected',
              unread: 0,
              ports: [],
              activePort: 0,
              cwd: '/srv/app',
              title: 'vim main.rs',
            ),
            const SessionInfo(
              id: 's2',
              number: 2,
              kind: 'terminal',
              label: 'Dev',
              name: 'Dev',
              host: '10.0.0.6',
              activity: null,
              connType: 'ssh',
              savedConnectionId: 'c2',
              state: 'connected',
              unread: 0,
              ports: [],
              activePort: 0,
              cwd: '/home/dev',
              title: '',
            ),
          ];
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 260,
              height: 600,
              child: ActiveSessionsView(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('1. Prod(10.0.0.5)'), findsOneWidget);
    expect(find.text('vim main.rs'), findsOneWidget);
    expect(find.text('/srv/app'), findsNothing);
    expect(find.text('2. Dev(10.0.0.6)'), findsOneWidget);
    expect(find.text('/home/dev'), findsOneWidget);
  });
  testWidgets('task switcher cards use stable identity and activity subtitle', (
    tester,
  ) async {
    final bridge = _SidebarBridge(_bootstrap());
    final controller =
        AppController(
            bridge: bridge,
            bootstrap: bridge.data,
            l10n: l10n,
            runtimeTicker: false,
          )
          ..sessions = [
            const SessionInfo(
              id: 's1',
              number: 1,
              kind: 'terminal',
              label: 'vim main.rs',
              name: 'Prod',
              host: '10.0.0.5',
              activity: 'vim main.rs',
              connType: 'ssh',
              savedConnectionId: 'c1',
              state: 'connected',
              unread: 0,
              ports: [],
              activePort: 0,
              cwd: '/srv/app',
              title: 'vim main.rs',
            ),
            const SessionInfo(
              id: 's2',
              number: 2,
              kind: 'terminal',
              label: 'Dev',
              name: 'Dev',
              host: '10.0.0.6',
              activity: null,
              connType: 'ssh',
              savedConnectionId: 'c2',
              state: 'connected',
              unread: 0,
              ports: [],
              activePort: 0,
              cwd: '/home/dev',
              title: '',
            ),
          ];
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          controller: controller,
          child: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: TaskSwitcherStage(
              controller: controller,
              open: true,
              onClosed: () {},
              child: const ColoredBox(color: Colors.black),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('1. Prod(10.0.0.5)'), findsOneWidget);
    expect(find.text('vim main.rs'), findsWidgets);
    expect(find.text('/srv/app'), findsNothing);
    expect(find.text('2. Dev(10.0.0.6)'), findsOneWidget);
    expect(find.text('/home/dev'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('pointer sidebar long press does not open touch sheet', (
    tester,
  ) async {
    final bridge = _SidebarBridge(
      _bootstrap(inputMode: 'pointer'),
      filesData: SessionFilesData(
        cwd: '/tmp/demo',
        entries: [
          FileEntryData(
            name: 'README.md',
            isDir: false,
            isSymlink: false,
            size: BigInt.from(42),
            permissions: 'rw-r--r--',
            owner: 'user',
            group: 'group',
          ),
        ],
        error: null,
        loading: false,
        waitingCwd: false,
        storageTotal: BigInt.from(1000000),
        storageAvail: BigInt.from(500000),
      ),
    );
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    )..sessions = [_localSession()];
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 200, height: 500, child: SidebarFilesView()),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(SingleChildScrollView), findsNothing);
    await tester.longPress(find.text('README.md'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text(l10n.t('file_properties')), findsNothing);

    await tester.tapAt(
      tester.getCenter(find.text('README.md')),
      buttons: kSecondaryButton,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text(l10n.t('file_properties')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('touch sidebar long press opens touch actions sheet', (
    tester,
  ) async {
    final bridge = _SidebarBridge(
      _bootstrap(inputMode: 'touch'),
      filesData: SessionFilesData(
        cwd: '/tmp/demo',
        entries: [
          FileEntryData(
            name: 'README.md',
            isDir: false,
            isSymlink: false,
            size: BigInt.from(42),
            permissions: 'rw-r--r--',
            owner: 'user',
            group: 'group',
          ),
        ],
        error: null,
        loading: false,
        waitingCwd: false,
        storageTotal: BigInt.from(1000000),
        storageAvail: BigInt.from(500000),
      ),
    );
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    )..sessions = [_localSession()];
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 200, height: 500, child: SidebarFilesView()),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.longPress(find.text('README.md'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text(l10n.t('rename')), findsOneWidget);
    expect(find.text(l10n.t('delete')), findsOneWidget);
    expect(find.text(l10n.t('fm_copy_path')), findsOneWidget);
    expect(find.text(l10n.t('file_properties')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('sidebar double-click path edits and copies current path', (
    tester,
  ) async {
    final bridge = _SidebarBridge(
      _bootstrap(),
      filesData: SessionFilesData(
        cwd: '/tmp/demo',
        entries: [
          FileEntryData(
            name: 'README.md',
            isDir: false,
            isSymlink: false,
            size: BigInt.from(42),
            permissions: 'rw-r--r--',
            owner: 'user',
            group: 'group',
          ),
        ],
        error: null,
        loading: false,
        waitingCwd: false,
        storageTotal: BigInt.from(1000000),
        storageAvail: BigInt.from(500000),
      ),
    );
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    )..sessions = [_localSession()];
    addTearDown(controller.dispose);
    String? clipboardText;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboardText = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 260, height: 500, child: SidebarFilesView()),
          ),
        ),
      ),
    );
    await tester.pump();

    final path = find.text('/tmp/demo');
    expect(path, findsOneWidget);
    await tester.tap(path);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(path);
    await tester.pump();
    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    await tester.enterText(field, '/tmp/other');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump();
    expect(bridge.navigatedPath, '/tmp/other');

    await tester.tap(find.byTooltip(l10n.t('fm_more_actions')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text(l10n.t('fm_copy_path')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(clipboardText, '/tmp/demo');
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('sidebar touch menu renames and deletes file', (tester) async {
    final bridge = _SidebarBridge(
      _bootstrap(inputMode: 'touch'),
      filesData: SessionFilesData(
        cwd: '/tmp/demo',
        entries: [
          FileEntryData(
            name: 'README.md',
            isDir: false,
            isSymlink: false,
            size: BigInt.from(42),
            permissions: 'rw-r--r--',
            owner: 'user',
            group: 'group',
          ),
        ],
        error: null,
        loading: false,
        waitingCwd: false,
        storageTotal: BigInt.from(1000000),
        storageAvail: BigInt.from(500000),
      ),
    );
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    )..sessions = [_localSession()];
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 260, height: 500, child: SidebarFilesView()),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.longPress(find.text('README.md'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(find.text(l10n.t('rename')));
    await tester.tap(find.text(l10n.t('rename')));
    await tester.pump(const Duration(milliseconds: 300));
    final renameField = find.byType(TextField);
    expect(renameField, findsOneWidget);
    await tester.enterText(renameField, 'NOTES.md');
    await tester.tap(find.widgetWithText(FilledButton, l10n.t('ok')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(bridge.renames, [('README.md', 'NOTES.md')]);

    await tester.longPress(find.text('README.md'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(find.text(l10n.t('delete')));
    await tester.tap(find.text(l10n.t('delete')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.widgetWithText(FilledButton, l10n.t('delete')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(bridge.deletes, [
      ['README.md'],
    ]);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('sidebar files poll does not overlap while a fetch is pending', (
    tester,
  ) async {
    final bridge = _SlowSidebarBridge(
      _bootstrap(),
      filesData: SessionFilesData(
        cwd: '/tmp/demo',
        entries: [
          FileEntryData(
            name: 'README.md',
            isDir: false,
            isSymlink: false,
            size: BigInt.from(42),
            permissions: 'rw-r--r--',
            owner: 'user',
            group: 'group',
          ),
        ],
        error: null,
        loading: false,
        waitingCwd: false,
        storageTotal: BigInt.from(1000000),
        storageAvail: BigInt.from(500000),
      ),
    );
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    )..sessions = [_localSession()];
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 260, height: 600, child: SidebarFilesView()),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(bridge.revisionCalls, 1);
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      bridge.revisionCalls,
      1,
      reason: 'timer ticks must not queue another poll while one is in flight',
    );
    bridge.pendingRevisions.first.complete(1);
    await tester.pump();
    await tester.pump();
    expect(find.text('/tmp/demo'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    for (final pending in bridge.pendingRevisions) {
      if (!pending.isCompleted) pending.complete(1);
    }
  });

  testWidgets('active sessions can be dragged to a new order', (tester) async {
    final bridge = _SidebarBridge(_bootstrap(inputMode: 'pointer'));
    final controller =
        AppController(
            bridge: bridge,
            bootstrap: bridge.data,
            l10n: l10n,
            runtimeTicker: false,
          )
          ..sessions = [
            _namedSession(1, 'Alpha', id: 'a'),
            _namedSession(2, 'Beta', id: 'b'),
            _namedSession(3, 'Gamma', id: 'c'),
          ];
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(320, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(
            body: ScrollConfiguration(
              behavior: AppDragScrollBehavior(includeMouse: false),
              child: SizedBox(
                width: 280,
                height: 400,
                child: ActiveSessionsView(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('2. Beta'));
    await tester.pump();
    expect(bridge.focusCalls, 1);
    expect(controller.activeSessionId, 'b');

    final start = tester.getCenter(find.text('1. Alpha'));
    final end = tester.getCenter(find.text('2. Beta'));
    final gesture = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(0, 25));
    await tester.pump(const Duration(milliseconds: 80));
    await gesture.moveTo(Offset(end.dx, end.dy + 6));
    await tester.pump(const Duration(milliseconds: 120));
    await gesture.moveTo(end);
    await tester.pump(const Duration(milliseconds: 120));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(bridge.moves, [('a', 1)]);
    expect(controller.sessions.map((s) => s.id).toList(growable: false), [
      'b',
      'a',
      'c',
    ]);
    expect([for (final s in controller.sessions) s.number], [2, 1, 3]);
  });

  testWidgets('task switcher long press drag animates and reorders sessions', (
    tester,
  ) async {
    final bridge = _SidebarBridge(_bootstrap());
    final controller =
        AppController(
            bridge: bridge,
            bootstrap: bridge.data,
            l10n: l10n,
            runtimeTicker: false,
          )
          ..sessions = [
            _namedSession(1, 'Alpha', id: 'a'),
            _namedSession(2, 'Beta', id: 'b'),
            _namedSession(3, 'Gamma', id: 'c'),
          ];
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Widget app({required bool open}) => MaterialApp(
      home: AppScope(
        controller: controller,
        child: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: TaskSwitcherStage(
            controller: controller,
            open: open,
            onClosed: () {},
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(open: false));
    await tester.pumpWidget(app(open: true));
    await tester.pump();
    expect(find.byType(AnimatedPositioned), findsNWidgets(3));

    final start = tester.getCenter(find.text('1. Alpha').last);
    final end = tester.getCenter(find.text('3. Gamma').last);
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 380));
    await gesture.moveTo(end);
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 220));

    expect(bridge.moves, [('a', 2)]);
    expect(controller.sessions.map((s) => s.id).toList(growable: false), [
      'b',
      'c',
      'a',
    ]);
    expect(bridge.focusCalls, 0);
    // Both views read the same session projection order.
    expect(find.text('1. Alpha'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  testWidgets('root shell opens on the workbench home tab by default', (
    tester,
  ) async {
    final bridge = _SidebarBridge(_bootstrap());
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(home: RootShell()),
      ),
    );
    await tester.pump();
    expect(find.text(l10n.t('home_quick_start')), findsWidgets);
    expect(find.text(l10n.t('home_recent_connections')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
