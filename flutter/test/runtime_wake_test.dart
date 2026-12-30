import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/app.dart';
import 'package:rsterm/src/app/bridge.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/rust/api/types.dart';

import 'test_support.dart';

RuntimeDelta _emptyDelta() => const RuntimeDelta(
  sessions: [],
  sessionsChanged: false,
  closedIds: [],
  changedIds: [],
  hasTransfers: false,
  commandCompletions: [],
  fileOpenJobs: [],
  textEditEvents: [],
  hostKeyPrompts: [],
  focusedSessionId: null,
);

class _WakeBridge extends Bridge {
  final StreamController<void> wakeController =
      StreamController<void>.broadcast(sync: true);
  int tickCalls = 0;
  Completer<RuntimeDelta>? pendingTick;

  @override
  Stream<void>? get runtimeWakeEvents => wakeController.stream;

  @override
  Future<RuntimeDelta> tick({bool editorOnly = false}) {
    tickCalls++;
    final pending = pendingTick;
    if (pending != null) {
      pendingTick = null;
      return pending.future;
    }
    return Future<RuntimeDelta>.value(_emptyDelta());
  }

  Future<void> dispose() => wakeController.close();
}

BootstrapData _bootstrap() {
  final profile = newProfile().copyWith(isDefault: true);
  return BootstrapData(
    appVersion: 'test',
    configDir: '/tmp/rsterm-runtime-wake-test',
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
      configDir: '/tmp/rsterm-runtime-wake-test',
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late L10n l10n;

  setUpAll(() async {
    l10n = await L10n.load('en');
  });

  testWidgets('runtime wake stream triggers an immediate tick', (tester) async {
    final bridge = _WakeBridge();
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(),
      l10n: l10n,
      runtimeTicker: true,
    );
    addTearDown(() async {
      controller.dispose();
      await bridge.dispose();
    });

    await tester.pump(const Duration(milliseconds: 410));
    final before = bridge.tickCalls;
    bridge.wakeController.add(null);
    await tester.pump(const Duration(milliseconds: 1));
    expect(bridge.tickCalls, before + 1);
  });

  testWidgets('a wake during an in-flight tick runs one more tick', (
    tester,
  ) async {
    final bridge = _WakeBridge();
    final tick = Completer<RuntimeDelta>();
    bridge.pendingTick = tick;
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(),
      l10n: l10n,
      runtimeTicker: true,
    );
    addTearDown(() async {
      controller.dispose();
      await bridge.dispose();
    });

    await tester.pump(const Duration(milliseconds: 410));
    expect(bridge.tickCalls, 1);
    bridge.wakeController.add(null);
    tick.complete(_emptyDelta());
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(bridge.tickCalls, 2);
  });
}
