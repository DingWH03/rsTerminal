import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/app/app.dart';
import 'package:rsterm/src/app/bridge.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/app/shell.dart';
import 'package:rsterm/src/features/files/sidebar_files_view.dart';
import 'package:rsterm/src/features/monitor/monitor_view.dart';
import 'package:rsterm/src/rust/api/types.dart';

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

  @override
  Future<BootstrapData> bootstrap() async => data;

  @override
  int monitorRevision(String id) => 1;

  @override
  MonitorData monitor(String id) =>
      monitorData ?? const MonitorData(available: false, history: []);

  @override
  int terminalFilesRevision(String id) => 1;

  @override
  SessionFilesData? terminalFiles(String id) => filesData;

  @override
  TerminalFrame? terminalFrame(String id) => null;

  @override
  FileManagerFrame? filesFrame(String id) => null;
}

BootstrapData _bootstrap({List<ConnectionData> connections = const []}) {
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
  });

  testWidgets('monitor view renders initial data before the first frame ends', (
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
    expect(find.text(l10n.t('sidebar_monitor_cpu')), findsOneWidget);
    expect(find.text(l10n.t('sidebar_monitor_waiting_hint')), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'sidebar files renders initial data before the first frame ends',
    (tester) async {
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
              body: SizedBox(
                width: 260,
                height: 600,
                child: SidebarFilesView(),
              ),
            ),
          ),
        ),
      );
      expect(find.text('/tmp/demo'), findsOneWidget);
      expect(find.text('README.md'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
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
}
