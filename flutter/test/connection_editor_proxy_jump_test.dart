import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/app/app.dart';
import 'package:rsterm/src/app/bridge.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/features/connections/connection_editor.dart';
import 'package:rsterm/src/rust/api/types.dart';

import 'test_support.dart';

class _FakeBridge extends Bridge {
  _FakeBridge(this.bootstrapData);

  final BootstrapData bootstrapData;
  ConnectionData? savedConnection;

  @override
  Future<BootstrapData> bootstrap() async => bootstrapData;

  @override
  Future<List<SerialPortData>> serialPorts() async => const [];

  @override
  Future<OpResult> saveConnection(ConnectionData data) async {
    savedConnection = data;
    return const OpResult(ok: true, id: 'c1');
  }
}

BootstrapData _bootstrap(List<ConnectionData> connections) {
  final profile = newProfile().copyWith(isDefault: true);
  return BootstrapData(
    appVersion: 'test',
    configDir: '/tmp',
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
      checkUpdates: true,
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
      configDir: '/tmp',
      shortcuts: [],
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('proxy jump selects a saved SSH connection by id', (
    tester,
  ) async {
    final l10n = await L10n.load('en');
    final existing = newConnection('ssh').copyWith(
      id: 'c1',
      name: 'Target',
      sshHost: 'target.example',
      sshUser: 'alice',
    );
    final jump = newConnection('ssh').copyWith(
      id: 'j1',
      name: 'Bastion',
      sshHost: 'bastion.example',
      sshPort: 2200,
      sshUser: 'ops',
    );
    final bridge = _FakeBridge(_bootstrap([existing, jump]));
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.bootstrapData,
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          controller: controller,
          child: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => editConnection(context, existing),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text(l10n.t('dialog_proxy_jump_add')));
    await tester.tap(find.text(l10n.t('dialog_proxy_jump_add')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bastion (bastion.example:2200)').last);
    await tester.pumpAndSettle();
    expect(find.text('Bastion (bastion.example:2200)'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, l10n.t('save')));
    await tester.pumpAndSettle();

    expect(bridge.savedConnection, isNotNull);
    expect(bridge.savedConnection!.proxyJump, 'j1');
  });
}
