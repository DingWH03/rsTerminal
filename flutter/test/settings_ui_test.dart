import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/app/app.dart';
import 'package:rsterm/src/app/bridge.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/app/shell.dart';
import 'package:rsterm/src/features/settings/settings_page.dart';
import 'package:rsterm/src/rust/api/types.dart';

import 'test_support.dart';

class _SettingsBridge extends Bridge {
  _SettingsBridge(this.data);

  final BootstrapData data;
  final List<PrefsData> savedPrefs = [];

  @override
  Future<OpResult> savePrefs(PrefsData prefs) async {
    savedPrefs.add(prefs);
    return const OpResult(ok: true);
  }

  @override
  Future<BootstrapData> bootstrap() async => data;

  @override
  Future<String?> diagnosticsLogPath() async => '/tmp/rsterm/logs/rsterm.log';

  @override
  Future<String?> diagnosticsLogTail({
    int maxLines = 160,
    int maxBytes = 16384,
  }) async => null;
}

BootstrapData _bootstrap({bool checkUpdates = true}) {
  final profile = newProfile().copyWith(isDefault: true);
  return BootstrapData(
    appVersion: '1.2.8',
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
      checkUpdates: checkUpdates,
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
      shortcuts: [],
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

  testWidgets(
    'settings tabs share the compact section layout without overflow',
    (tester) async {
      final bridge = _SettingsBridge(_bootstrap());
      final controller = AppController(
        bridge: bridge,
        bootstrap: bridge.data,
        l10n: l10n,
        runtimeTicker: false,
      );
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(const Size(1000, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        AppScope(
          controller: controller,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () => openSettings(context),
                    child: const Text('settings'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('settings'));
      await tester.pumpAndSettle();
      expect(
        find.text(l10n.t('settings_section_language_input')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.text(l10n.t('settings_tab_appearance')).first);
      await tester.pumpAndSettle();
      expect(find.text(l10n.t('settings_appearance_theme')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text(l10n.t('settings_tab_terminal')).first);
      await tester.pumpAndSettle();
      expect(find.text(l10n.t('settings_section_profiles')), findsOneWidget);
      expect(
        find.text(l10n.t('settings_terminal_confirm_copy')),
        findsOneWidget,
      );
      expect(
        find.text(l10n.t('settings_terminal_confirm_paste')),
        findsOneWidget,
      );

      await tester.tap(find.text(l10n.t('settings_tab_users')).first);
      await tester.pumpAndSettle();
      expect(find.text(l10n.t('settings_ssh_keys_title')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text(l10n.t('menu_about')).first);
      await tester.pumpAndSettle();
      expect(find.text(l10n.t('about_links_title')), findsOneWidget);
      expect(find.text(l10n.t('about_update_section')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.scrollUntilVisible(
        find.text(l10n.t('about_runtime')),
        160,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.t('about_runtime')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('sidebar tabs stay clickable during rapid switching', (
    tester,
  ) async {
    final bridge = _SettingsBridge(_bootstrap(checkUpdates: false));
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    tester.view.physicalSize = const Size(1000, 720);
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
    for (var round = 0; round < 3; round++) {
      for (final tab in [
        'connections',
        'commands',
        'files',
        'monitor',
        'home',
        'active',
      ]) {
        await tester.tap(find.byKey(ValueKey('sidebar-tab-$tab')));
        await tester.pump(const Duration(milliseconds: 20));
        expect(tester.takeException(), isNull, reason: 'tab $tab round $round');
      }
    }
    // A tiny mouse movement must still be treated as a tab click, not a
    // horizontal scroll drag (the old tabs lived in a horizontal ScrollView).
    final monitorCenter = tester.getCenter(
      find.byKey(const ValueKey('sidebar-tab-monitor')),
    );
    final gesture = await tester.startGesture(
      monitorCenter,
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(2, 0));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(l10n.t('sidebar_monitor_no_terminal')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('settings compact width fits without overflow', (tester) async {
    final bridge = _SettingsBridge(_bootstrap());
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    tester.view.physicalSize = const Size(390, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => openSettings(context),
                  child: const Text('settings'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('settings'));
    await tester.pumpAndSettle();
    expect(
      find.text(l10n.t('settings_section_language_input')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text(l10n.t('settings_tab_appearance')).first);
    await tester.pumpAndSettle();
    expect(find.text(l10n.t('settings_appearance_theme')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text(l10n.t('menu_about')).first);
    await tester.pumpAndSettle();
    expect(find.text(l10n.t('about_links_title')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('terminal behavior dialog switches persist preferences', (
    tester,
  ) async {
    final bridge = _SettingsBridge(_bootstrap());
    final controller = AppController(
      bridge: bridge,
      bootstrap: bridge.data,
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(1000, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () =>
                      openSettings(context, tab: SettingsTab.terminal),
                  child: const Text('settings'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('settings'));
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.t('settings_terminal_confirm_copy')));
    await tester.pumpAndSettle();
    expect(controller.prefs.terminalConfirmCopy, isFalse);
    expect(bridge.savedPrefs.last.terminalConfirmCopy, isFalse);
    expect(bridge.savedPrefs.last.terminalConfirmPaste, isTrue);

    await tester.tap(find.text(l10n.t('settings_terminal_confirm_paste')));
    await tester.pumpAndSettle();
    expect(controller.prefs.terminalConfirmPaste, isFalse);
    expect(bridge.savedPrefs.last.terminalConfirmPaste, isFalse);
    expect(tester.takeException(), isNull);
  });
}
