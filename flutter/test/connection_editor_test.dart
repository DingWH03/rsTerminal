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

import 'package:rsterm/src/shared/ui.dart';
import 'package:rsterm/src/shared/widgets.dart';

class _FakeBridge extends Bridge {
  _FakeBridge(this.bootstrapData);

  BootstrapData bootstrapData;
  ConnectionData? savedConnection;
  final List<(String, String)> setPasswordCalls = [];

  @override
  Future<BootstrapData> bootstrap() async => bootstrapData;

  @override
  Future<List<SerialPortData>> serialPorts() async => const [];

  @override
  Future<OpResult> saveConnection(ConnectionData data) async {
    savedConnection = data;
    return const OpResult(ok: true, id: 'c1');
  }

  @override
  Future<OpResult> setConnectionPassword(String id, String password) async {
    setPasswordCalls.add((id, password));
    return const OpResult(ok: true);
  }
}

BootstrapData _bootstrap(ConnectionData connection) {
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
    connections: [connection],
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

  testWidgets('editing a saved SSH password uses the dedicated setter', (
    tester,
  ) async {
    final existing = newConnection('ssh').copyWith(
      id: 'c1',
      name: 'Box',
      sshHost: 'example.com',
      sshUser: 'alice',
      hasSshPassword: true,
    );
    final bridge = _FakeBridge(_bootstrap(existing));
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

    expect(
      find.text(l10n.t('credential_saved_keep_empty_hint')),
      findsOneWidget,
    );
    final passwordField = find.descendant(
      of: find.ancestor(
        of: find.text(l10n.t('dialog_password')),
        matching: find.byType(LabeledField),
      ),
      matching: find.byType(TextField),
    );
    expect(passwordField, findsOneWidget);
    await tester.enterText(passwordField, 'new-secret');
    await tester.tap(find.widgetWithText(FilledButton, l10n.t('save')));
    await tester.pumpAndSettle();

    expect(bridge.savedConnection, isNotNull);
    expect(bridge.savedConnection!.sshPassword, isNull);
    expect(bridge.savedConnection!.hasSshPassword, isTrue);
    expect(bridge.setPasswordCalls, [('c1', 'new-secret')]);
  });

  testWidgets('advanced sections start collapsed and narrow layout fits', (
    tester,
  ) async {
    final existing = newConnection(
      'ssh',
    ).copyWith(id: 'c1', name: 'Box', sshHost: 'example.com', sshUser: 'alice');
    final bridge = _FakeBridge(_bootstrap(existing));
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.bootstrapData,
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    tester.view.physicalSize = const Size(380, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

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
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(AppDialogFrame), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(find.text(l10n.t('dialog_env_add')), findsNothing);

    await tester.ensureVisible(find.text(l10n.t('dialog_env_vars')));
    await tester.pump();
    await tester.tap(find.text(l10n.t('dialog_env_vars')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text(l10n.t('dialog_env_add')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.widgetWithText(TextButton, l10n.t('cancel')));
    await tester.pump(const Duration(milliseconds: 250));
  });
  testWidgets('saving a connection allows an empty name', (tester) async {
    final existing = newConnection(
      'ssh',
    ).copyWith(id: 'c1', name: 'Box', sshHost: 'example.com', sshUser: 'alice');
    final bridge = _FakeBridge(_bootstrap(existing));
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

    final nameField = find.descendant(
      of: find.ancestor(
        of: find.text(l10n.t('dialog_name')),
        matching: find.byType(LabeledField),
      ),
      matching: find.byType(TextField),
    );
    expect(nameField, findsOneWidget);
    await tester.enterText(nameField, '');
    await tester.tap(find.widgetWithText(FilledButton, l10n.t('save')));
    await tester.pumpAndSettle();

    expect(bridge.savedConnection, isNotNull);
    expect(bridge.savedConnection!.name, isEmpty);
  });
}
