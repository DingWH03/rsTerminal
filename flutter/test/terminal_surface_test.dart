import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/app/app.dart';
import 'package:rsterm/src/app/app_shortcuts.dart';
import 'package:rsterm/src/app/bridge.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/app/client_memory_stats.dart';
import 'package:rsterm/src/app/models.dart';
import 'package:rsterm/src/app/theme.dart';
import 'package:rsterm/src/features/terminal/terminal_image_budget.dart';
import 'package:rsterm/src/features/terminal/terminal_input.dart';
import 'package:rsterm/src/features/terminal/terminal_page.dart';
import 'package:rsterm/src/features/terminal/terminal_surface.dart';
import 'package:rsterm/src/rust/api/types.dart';

import 'test_support.dart';

class _TerminalBridge extends Bridge {
  _TerminalBridge(this.frame);

  TerminalFrame frame;
  final List<List<int>> sentBytes = [];
  final List<(String, String)> pasted = [];
  final List<String> sentText = [];
  final List<int> scrollOffsets = [];
  final List<(int, int, int, bool, bool)> sentMouse = [];
  int selectionCalls = 0;
  bool? lastRectangular;
  int? lastSelectionStartCol;
  int? lastSelectionEndCol;
  final List<int> requestedImages = [];

  @override
  Future<TerminalFrame?> terminalFrameAsync(String id) async => frame;

  @override
  Future<Uint8List?> terminalImageAsync(String id, int imageId) async {
    requestedImages.add(imageId);
    return images[imageId];
  }

  final Map<int, Uint8List> images = {};

  @override
  void sendBytes(String id, Uint8List bytes) {
    sentBytes.add(bytes.toList());
    onUserInput?.call();
  }

  @override
  void sendText(String id, String text) {
    sentText.add(text);
  }

  @override
  Future<void> paste(String id, String text) async {
    pasted.add((id, text));
  }

  @override
  Future<void> resize(String id, int rows, int cols) async {}

  @override
  Future<void> setTerminalCellPixels(String id, int width, int height) async {}

  @override
  int scroll(String id, int offset) {
    scrollOffsets.add(offset);
    return offset;
  }

  @override
  void sendMouse(
    String id,
    int button,
    int col,
    int row,
    bool release,
    bool motion,
    int pixelX,
    int pixelY,
  ) {
    sentMouse.add((button, col, row, release, motion));
  }

  @override
  void sendWheel(String id, int delta) {}

  @override
  Future<String> selectionText(
    String id,
    int startLine,
    int startCol,
    int endLine,
    int endCol, {
    bool rectangular = false,
  }) async {
    selectionCalls++;
    lastRectangular = rectangular;
    lastSelectionStartCol = startCol;
    lastSelectionEndCol = endCol;
    return 'hello';
  }
}

class _AsyncFrameBridge extends _TerminalBridge {
  _AsyncFrameBridge(super.frame);

  final List<Completer<TerminalFrame?>> pending = [];
  int asyncCalls = 0;

  @override
  Future<TerminalFrame?> terminalFrameAsync(String id) {
    asyncCalls++;
    final completer = Completer<TerminalFrame?>();
    pending.add(completer);
    return completer.future;
  }
}

TerminalFrame _frame({
  BigInt? revision,
  BigInt? clipboardSeq,
  String clipboardText = '',
  bool mouseReporting = false,
  bool mouseReportDrag = false,
  bool mouseReportMotion = false,
  int scrollOffset = 0,
  int maxScrollOffset = 0,
  List<TerminalImageData> images = const [],
  List<TerminalBidiRowData> bidiRows = const [],
}) {
  const rows = 3;
  const cols = 20;
  return TerminalFrame(
    sessionId: 's1',
    revision: revision ?? BigInt.zero,
    rows: rows,
    cols: cols,
    cursorRow: 0,
    cursorCol: 5,
    cursorVisible: true,
    scrollOffset: scrollOffset,
    maxScrollOffset: maxScrollOffset,
    viewportStart: 0,
    alternateScreen: false,
    bracketedPaste: false,
    mouseReporting: mouseReporting,
    mouseReportClicks: mouseReporting,
    mouseReportDrag: mouseReportDrag,
    mouseReportMotion: mouseReportMotion,
    mouseEncoding: 0,
    focusReporting: false,
    appCursorKeys: false,
    appKeypad: false,
    modifyOtherKeys: 0,
    kittyKeyboard: 0,
    cursorStyle: 0,
    pointerShape: '',
    notificationSeq: BigInt.zero,
    notificationTitle: '',
    notificationBody: '',
    title: 'test',
    cwd: '/tmp',
    bellSeq: BigInt.zero,
    clipboardSeq: clipboardSeq ?? BigInt.zero,
    clipboardText: clipboardText,
    cursorColor: null,
    cells: List.generate(rows * cols, (index) {
      final code = index < 5 ? 'hello'.codeUnitAt(index) : 32;
      return TerminalCellData(
        code: code,
        fg: 0xffeeeeee,
        bg: 0xff111111,
        flags: 0,
        grapheme: 0,
        underlineColor: 0,
      );
    }),
    links: const [],
    clusters: const [],
    images: images,
    bidiRows: bidiRows,
  );
}

BootstrapData _bootstrap({
  bool confirmCopy = true,
  bool confirmPaste = true,
  bool statusBar = true,
  String inputMode = 'pointer',
  String keyboardMode = 'special',
}) {
  final profile = newProfile().copyWith(
    isDefault: true,
    keyboardMode: keyboardMode,
  );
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
      inputMode: inputMode,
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
      terminalStatusBar: statusBar,
      terminalAutoHighlight: true,
      terminalConfirmCopy: confirmCopy,
      terminalConfirmPaste: confirmPaste,
      fileDragMode: 'copy',
      paneAccentColors: Uint32List(0),
      functionPaneWidth: null,
      configDir: '/tmp',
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

  testWidgets('terminal sends hardware input and copies the mouse selection', (
    tester,
  ) async {
    final bridge = _TerminalBridge(_frame());
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(),
      l10n: l10n,
      runtimeTicker: false,
    );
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

    final surfaceController = TerminalSurfaceController();
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          controller: controller,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 640,
                height: 240,
                child: TerminalSurface(
                  sessionId: 's1',
                  surfaceController: surfaceController,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final rect = tester.getRect(find.byType(TerminalSurface));
    final gesture = await tester.startGesture(
      rect.topLeft + const Offset(12, 12),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(rect.topLeft + const Offset(150, 12));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(bridge.selectionCalls, greaterThan(0));
    expect(surfaceController.hasSelection, isTrue);

    expect(await surfaceController.copyToClipboard(), isTrue);
    expect(clipboardText, 'hello');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    final rectDrag = await tester.startGesture(
      rect.topLeft + const Offset(20, 12),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await rectDrag.moveTo(rect.topLeft + const Offset(100, 40));
    await tester.pump();
    await rectDrag.up();
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    expect(bridge.lastRectangular, isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(bridge.sentBytes, isNotEmpty);
    expect(bridge.sentBytes.last, [1]);

    final bytesBeforeShortcut = bridge.sentBytes.length;
    final selectionsBeforeShortcut = bridge.selectionCalls;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(bridge.sentBytes.length, bytesBeforeShortcut);
    expect(bridge.selectionCalls, selectionsBeforeShortcut + 1);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.backspace);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(bridge.sentBytes.last, [0x7f]);

    bridge.scrollOffsets.clear();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(bridge.scrollOffsets, isNotEmpty);
    bridge.scrollOffsets.clear();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(bridge.scrollOffsets, isNotEmpty);

    final shortcutOwner = Object();
    var nextSessionCalls = 0;
    var prevSessionCalls = 0;
    AppShortcutRegistry.instance.applyOverrides(const {});
    AppShortcutRegistry.instance.setGlobalHandlers(shortcutOwner, {
      'app.nextSession': () => nextSessionCalls++,
      'app.prevSession': () => prevSessionCalls++,
    });
    addTearDown(() {
      AppShortcutRegistry.instance.clearGlobalHandlers(shortcutOwner);
      AppShortcutRegistry.instance.applyOverrides(const {});
    });
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(nextSessionCalls, 1);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(prevSessionCalls, 1);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(nextSessionCalls, 2);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(prevSessionCalls, 2);

    surfaceController.sendVirtualText('a', const TerminalModifiers());
    await tester.pump();
    expect(bridge.sentText.last, 'a');
    surfaceController.sendVirtualText(
      'b',
      const TerminalModifiers(shift: true),
    );
    await tester.pump();
    expect(bridge.sentBytes.last, [0x42]);
    surfaceController.sendVirtualKey(
      LogicalKeyboardKey.arrowUp,
      const TerminalModifiers(ctrl: true),
    );
    await tester.pump();
    expect(bridge.sentBytes.last, [0x1b, 0x5b, ...'1;5A'.codeUnits]);

    final markedBefore = tester.testTextInput.log
        .where((call) => call.method == 'TextInput.setMarkedTextRect')
        .length;
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'zhong',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      ),
    );
    await tester.pump();
    expect(find.text('zhong'), findsOneWidget);
    final transformCall = tester.testTextInput.log
        .where((call) => call.method == 'TextInput.setEditableSizeAndTransform')
        .last;
    final transform = (transformCall.arguments as Map)['transform'] as List;
    expect(transform[0], isNot(0));
    final markedCalls = tester.testTextInput.log
        .where((call) => call.method == 'TextInput.setMarkedTextRect')
        .toList();
    expect(markedCalls.length, greaterThanOrEqualTo(markedBefore + 2));
    final markedArgs = markedCalls.last.arguments as Map;
    expect(markedArgs['x'] as num, greaterThan(0));
    expect(markedArgs['y'] as num, greaterThanOrEqualTo(0));
    // The preedit overlay tracks the terminal cursor instead of the center.
    final surfaceRect = tester.getRect(find.byType(TerminalSurface));
    final previewRect = tester.getRect(find.text('zhong'));
    expect(previewRect.left, lessThan(surfaceRect.center.dx));
    expect(previewRect.top, lessThan(surfaceRect.center.dy));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '中',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump();
    expect(find.text('zhong'), findsNothing);
    expect(bridge.sentText.last, '中');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('async terminal frame polling coalesces in-flight updates', (
    tester,
  ) async {
    final bridge = _AsyncFrameBridge(_frame());
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(),
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    final surfaceController = TerminalSurfaceController();
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          controller: controller,
          child: Scaffold(
            body: SizedBox(
              width: 640,
              height: 240,
              child: TerminalSurface(
                sessionId: 's1',
                surfaceController: surfaceController,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    controller.terminalRevisions['s1'] = 1;
    controller.terminalPulse.value++;
    await tester.pump();
    expect(bridge.asyncCalls, 1);

    controller.terminalRevisions['s1'] = 2;
    controller.terminalPulse.value++;
    await tester.pump();
    expect(bridge.asyncCalls, 1, reason: 'in-flight fetch should be reused');

    bridge.pending.first.complete(_frame(revision: BigInt.one));
    await tester.pump();
    expect(bridge.asyncCalls, 2);

    bridge.pending.last.complete(_frame(revision: BigInt.two));
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('osc 52 clipboard writes respect the copy confirmation switch', (
    tester,
  ) async {
    final bridge = _TerminalBridge(_frame());
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(confirmCopy: false, statusBar: false),
      l10n: l10n,
      runtimeTicker: false,
    );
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

    final surfaceController = TerminalSurfaceController();
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          controller: controller,
          child: Scaffold(
            body: SizedBox(
              width: 640,
              height: 240,
              child: TerminalSurface(
                sessionId: 's1',
                surfaceController: surfaceController,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    bridge.frame = _frame(
      revision: BigInt.one,
      clipboardSeq: BigInt.one,
      clipboardText: 'from osc 52',
    );
    controller.terminalRevisions['s1'] = 1;
    controller.terminalPulse.value++;
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.byType(AlertDialog), findsNothing);
    expect(clipboardText, 'from osc 52');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('osc 52 clipboard writes confirm by default', (tester) async {
    final bridge = _TerminalBridge(_frame());
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(confirmCopy: true, statusBar: false),
      l10n: l10n,
      runtimeTicker: false,
    );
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

    final surfaceController = TerminalSurfaceController();
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          controller: controller,
          child: Scaffold(
            body: SizedBox(
              width: 640,
              height: 240,
              child: TerminalSurface(
                sessionId: 's1',
                surfaceController: surfaceController,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    bridge.frame = _frame(
      revision: BigInt.one,
      clipboardSeq: BigInt.one,
      clipboardText: 'confirm me',
    );
    controller.terminalRevisions['s1'] = 1;
    controller.terminalPulse.value++;
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(clipboardText, isNull);
    await tester.tap(find.text(l10n.t('terminal_clipboard_confirm')));
    await tester.pumpAndSettle();
    expect(clipboardText, 'confirm me');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('multiline paste confirmation respects the paste switch', (
    tester,
  ) async {
    final bridge = _TerminalBridge(_frame());
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(confirmPaste: false, statusBar: false),
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    controller.sessions = [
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

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        return {'text': 'echo 1\necho 2'};
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          controller: controller,
          child: const Scaffold(body: TerminalPage(sessionId: 's1')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    tester.widget<TerminalSurface>(find.byType(TerminalSurface)).onPaste!();
    await tester.pump();
    await tester.pump();

    expect(find.byType(AlertDialog), findsNothing);
    expect(bridge.pasted.single.$1, 's1');
    expect(bridge.pasted.single.$2, 'echo 1\necho 2');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('multiline paste confirmation can be accepted', (tester) async {
    final bridge = _TerminalBridge(_frame());
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(confirmPaste: true, statusBar: false),
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    controller.sessions = [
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

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        return {'text': 'echo 1\necho 2'};
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          controller: controller,
          child: const Scaffold(body: TerminalPage(sessionId: 's1')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    tester.widget<TerminalSurface>(find.byType(TerminalSurface)).onPaste!();
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(bridge.pasted, isEmpty);
    await tester.tap(find.text(l10n.t('terminal_paste_multiline_confirm')));
    await tester.pumpAndSettle();
    expect(bridge.pasted.single.$2, 'echo 1\necho 2');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('dark terminal status bar fills width and matches terminal bg', (
    tester,
  ) async {
    final bridge = _TerminalBridge(_frame());
    final controller =
        AppController(
            bridge: bridge,
            bootstrap: _bootstrap(),
            l10n: l10n,
            runtimeTicker: false,
          )
          ..sessions = [
            const SessionInfo(
              id: 's1',
              number: 1,
              kind: 'terminal',
              label: 'Local',
              name: 'Local',
              connType: 'local',
              state: 'connected',
              unread: 0,
              ports: [],
              activePort: 0,
              title: 'Local',
            ),
          ];
    addTearDown(controller.dispose);
    await tester.binding.setSurfaceSize(const Size(800, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.dark),
        home: AppScope(
          controller: controller,
          child: const Scaffold(
            body: SizedBox(
              width: 800,
              height: 360,
              child: TerminalPage(sessionId: 's1'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final pageRect = tester.getRect(find.byType(TerminalPage));
    final barRect = tester.getRect(
      find.byKey(const ValueKey('terminal-status-bar')),
    );
    expect(barRect.width, closeTo(pageRect.width, 0.01));
    expect(barRect.left, closeTo(pageRect.left, 0.01));
    expect(barRect.right, closeTo(pageRect.right, 0.01));
    final container = tester.widget<Container>(
      find.byKey(const ValueKey('terminal-status-bar')),
    );
    final decoration = container.decoration! as BoxDecoration;
    final profile = controller.profileById(null)!;
    final terminalBg = Color(profile.theme.bg);
    expect(decoration.color, terminalBg);
    final scheme = Theme.of(tester.element(find.byType(TerminalPage)))
        .colorScheme;
    expect(decoration.color, isNot(scheme.surfaceContainerLow));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'full virtual keyboard suppresses system IME until special layout',
    (tester) async {
      final bridge = _TerminalBridge(_frame());
      final controller =
          AppController(
              bridge: bridge,
              bootstrap: _bootstrap(inputMode: 'touch', keyboardMode: 'full'),
              l10n: l10n,
              runtimeTicker: false,
            )
            ..sessions = [
              const SessionInfo(
                id: 's1',
                number: 1,
                kind: 'terminal',
                label: 'Local',
                name: 'Local',
                connType: 'local',
                state: 'connected',
                unread: 0,
                ports: [],
                activePort: 0,
                title: 'Local',
              ),
            ];
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(const Size(400, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: AppScope(
            controller: controller,
            child: const Scaffold(
              body: SizedBox(
                width: 400,
                height: 520,
                child: TerminalPage(sessionId: 's1'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        tester
            .widget<TerminalSurface>(find.byType(TerminalSurface))
            .suppressSystemIme,
        isFalse,
      );
      controller.toggleVirtualKeyboard();
      await tester.pump();
      expect(
        tester
            .widget<TerminalSurface>(find.byType(TerminalSurface))
            .suppressSystemIme,
        isTrue,
      );

      final input = tester.testTextInput;
      final showsBefore = input.log
          .where((call) => call.method == 'TextInput.show')
          .length;
      await tester.tapAt(tester.getCenter(find.byType(TerminalSurface)));
      await tester.pump(const Duration(milliseconds: 120));
      final showsAfter = input.log
          .where((call) => call.method == 'TextInput.show')
          .length;
      expect(
        showsAfter,
        showsBefore,
        reason: 'full on-screen keyboard must not open the system IME',
      );

      // Suppressing the system IME must not block hardware keyboard input:
      // printable keys and special keys are still encoded directly.
      bridge.sentBytes.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      expect(bridge.sentBytes.last, [0x61]);
      bridge.sentBytes.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.backspace);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(bridge.sentBytes.last, [0x7f]);

      await tester.tap(find.byTooltip(l10n.t('settings_keyboard_special')));
      await tester.pump();
      await tester.pump();
      expect(
        tester
            .widget<TerminalSurface>(find.byType(TerminalSurface))
            .suppressSystemIme,
        isFalse,
      );
      await tester.tap(find.byTooltip(l10n.t('settings_keyboard_full')));
      await tester.pump();
      expect(
        tester
            .widget<TerminalSurface>(find.byType(TerminalSurface))
            .suppressSystemIme,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'mouse reporting captures right click and shift right opens terminal menu',
    (tester) async {
      final bridge = _TerminalBridge(
        _frame(mouseReporting: true, mouseReportDrag: true),
      );
      final controller = AppController(
        bridge: bridge,
        bootstrap: _bootstrap(),
        l10n: l10n,
        runtimeTicker: false,
      );
      addTearDown(controller.dispose);
      final surfaceController = TerminalSurfaceController();
      await tester.pumpWidget(
        MaterialApp(
          home: AppScope(
            controller: controller,
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 640,
                  height: 240,
                  child: TerminalSurface(
                    sessionId: 's1',
                    surfaceController: surfaceController,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final rect = tester.getRect(find.byType(TerminalSurface));

      final right = await tester.startGesture(
        rect.topLeft + const Offset(80, 30),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      await right.up();
      await tester.pumpAndSettle();
      expect(bridge.sentMouse.any((m) => m.$1 == 2 && !m.$4), isTrue);

      bridge.sentMouse.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      final shifted = await tester.startGesture(
        rect.topLeft + const Offset(80, 30),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      await shifted.up();
      await tester.pumpAndSettle();
      expect(bridge.sentMouse, isEmpty);
      expect(find.text('Paste'), findsOneWidget);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    },
  );

  testWidgets('shift drag overrides mouse reporting for local selection', (
    tester,
  ) async {
    final bridge = _TerminalBridge(
      _frame(mouseReporting: true, mouseReportDrag: true),
    );
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(),
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    final surfaceController = TerminalSurfaceController();
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          controller: controller,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 640,
                height: 240,
                child: TerminalSurface(
                  sessionId: 's1',
                  surfaceController: surfaceController,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final rect = tester.getRect(find.byType(TerminalSurface));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    final gesture = await tester.startGesture(
      rect.topLeft + const Offset(12, 12),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(rect.topLeft + const Offset(150, 12));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(bridge.sentMouse, isEmpty);
    expect(bridge.selectionCalls, greaterThan(0));
    expect(surfaceController.hasSelection, isTrue);
  });

  testWidgets(
    'bidi rows map mouse selection to logical columns but keep raw mouse reports',
    (tester) async {
      final visualToLogical = List<int>.filled(20, 19);
      final logicalToVisual = List<int>.filled(20, 19);
      final bidiRow = TerminalBidiRowData(
        row: 0,
        visualToLogical: Uint32List.fromList(visualToLogical),
        logicalToVisual: Uint32List.fromList(logicalToVisual),
        runs: const [
          TerminalBidiRunData(startCol: 0, cols: 20, visualCol: 0, level: 1),
        ],
      );
      final bridge = _TerminalBridge(_frame(bidiRows: [bidiRow]));
      final controller = AppController(
        bridge: bridge,
        bootstrap: _bootstrap(),
        l10n: l10n,
        runtimeTicker: false,
      );
      addTearDown(controller.dispose);
      final surfaceController = TerminalSurfaceController();
      await tester.pumpWidget(
        MaterialApp(
          home: AppScope(
            controller: controller,
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 640,
                  height: 240,
                  child: TerminalSurface(
                    sessionId: 's1',
                    surfaceController: surfaceController,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final rect = tester.getRect(find.byType(TerminalSurface));
      final gesture = await tester.startGesture(
        rect.topLeft + const Offset(12, 12),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await gesture.moveTo(rect.topLeft + const Offset(150, 12));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(bridge.selectionCalls, greaterThan(0));
      expect(bridge.lastSelectionStartCol, 19);
      expect(bridge.lastSelectionEndCol, 19);

      // Mouse reporting still uses the raw visual grid coordinate, not the
      // logical mapping.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      final mouseBridge = _TerminalBridge(
        _frame(
          mouseReporting: true,
          mouseReportDrag: true,
          bidiRows: [bidiRow],
        ),
      );
      final mouseController = AppController(
        bridge: mouseBridge,
        bootstrap: _bootstrap(),
        l10n: l10n,
        runtimeTicker: false,
      );
      addTearDown(mouseController.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AppScope(
            controller: mouseController,
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 640,
                  height: 240,
                  child: TerminalSurface(
                    sessionId: 's1',
                    surfaceController: TerminalSurfaceController(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final right = await tester.startGesture(
        rect.topLeft + const Offset(80, 30),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump();
      await right.up();
      await tester.pumpAndSettle();
      final sent = mouseBridge.sentMouse.where((m) => m.$1 == 2).toList();
      expect(sent, isNotEmpty);
      expect(sent.first.$2, isNot(19));
      expect(sent.first.$2, greaterThanOrEqualTo(0));
    },
  );

  testWidgets(
    'terminal glyph layout cache stays bounded and clears on unmount',
    (tester) async {
      debugTerminalGlyphCacheClear();
      addTearDown(debugTerminalGlyphCacheClear);
      ClientMemoryDiagnostics.reset();
      addTearDown(ClientMemoryDiagnostics.reset);
      final bridge = _TerminalBridge(_frame());
      final controller = AppController(
        bridge: bridge,
        bootstrap: _bootstrap(),
        l10n: l10n,
        runtimeTicker: false,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AppScope(
            controller: controller,
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 640,
                  height: 240,
                  child: TerminalSurface(
                    sessionId: 's1',
                    surfaceController: TerminalSurfaceController(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(debugTerminalGlyphCacheWeight(), lessThanOrEqualTo(1 << 20));
      expect(debugTerminalGlyphCacheEntries(), lessThanOrEqualTo(1024));
      expect(
        ClientMemoryDiagnostics.glyphCacheEntries,
        debugTerminalGlyphCacheEntries(),
      );
      expect(
        ClientMemoryDiagnostics.glyphCacheWeight,
        debugTerminalGlyphCacheWeight(),
      );
      debugTerminalGlyphCacheClear();
      expect(debugTerminalGlyphCacheEntries(), 0);
      expect(ClientMemoryDiagnostics.glyphCacheEntries, 0);
      expect(ClientMemoryDiagnostics.glyphCacheWeight, 0);
    },
  );

  testWidgets(
    'terminal fetches content-addressed images once and caches them',
    (tester) async {
      TerminalImagePixelBudget.configure(
        maxPixels: TerminalImagePixelBudget.defaultMaxPixels,
        reset: true,
      );
      addTearDown(() {
        TerminalImagePixelBudget.configure(
          maxPixels: TerminalImagePixelBudget.defaultMaxPixels,
          reset: true,
        );
      });
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      final bridge = _TerminalBridge(
        _frame(
          images: const [
            TerminalImageData(
              id: 1,
              imageId: 7,
              row: 0,
              col: 0,
              cols: 1,
              rows: 1,
            ),
            TerminalImageData(
              id: 2,
              imageId: 7,
              row: 1,
              col: 1,
              cols: 1,
              rows: 1,
            ),
          ],
        ),
      )..images[7] = png;
      final controller = AppController(
        bridge: bridge,
        bootstrap: _bootstrap(),
        l10n: l10n,
        runtimeTicker: false,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: AppScope(
            controller: controller,
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 640,
                  height: 240,
                  child: TerminalSurface(
                    sessionId: 's1',
                    surfaceController: TerminalSurfaceController(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(bridge.requestedImages.where((id) => id == 7).length, 1);
      expect(TerminalImagePixelBudget.usedPixels, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
      expect(TerminalImagePixelBudget.usedPixels, 0);
    },
  );

  testWidgets('terminal scrollbar thickens on mouse hover and touch drag', (
    tester,
  ) async {
    final bridge = _TerminalBridge(_frame(maxScrollOffset: 100));
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(),
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 640,
                height: 240,
                child: TerminalSurface(
                  sessionId: 's1',
                  surfaceController: TerminalSurfaceController(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final thumb = find.byKey(const ValueKey('terminal-scrollbar-thumb'));
    expect(thumb, findsOneWidget);
    expect(tester.getSize(thumb).width, 5.0);
    final rect = tester.getRect(find.byType(TerminalSurface));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset(rect.left + 40, rect.top + 30));
    addTearDown(mouse.removePointer);
    await tester.pump();
    await mouse.moveTo(Offset(rect.right - 4, rect.top + 30));
    await tester.pump();
    expect(tester.getSize(thumb).width, 7.0);

    await mouse.moveTo(Offset(rect.left + 40, rect.top + 30));
    await tester.pump();
    expect(tester.getSize(thumb).width, 5.0);

    final drag = await tester.startGesture(
      Offset(rect.right - 4, rect.top + 80),
    );
    await tester.pump();
    await drag.moveBy(const Offset(0, 24));
    await tester.pump();
    expect(tester.getSize(thumb).width, 7.0);
    await drag.up();
    await tester.pump();
    expect(tester.getSize(thumb).width, 5.0);

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('touch selection handles expose a larger target and knob', (
    tester,
  ) async {
    final bridge = _TerminalBridge(_frame());
    final controller = AppController(
      bridge: bridge,
      bootstrap: _bootstrap(inputMode: 'touch'),
      l10n: l10n,
      runtimeTicker: false,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 640,
                height: 240,
                child: TerminalSurface(
                  sessionId: 's1',
                  surfaceController: TerminalSurfaceController(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final rect = tester.getRect(find.byType(TerminalSurface));
    await tester.longPressAt(rect.topLeft + const Offset(12, 12));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    final startHandle = find.byKey(
      const ValueKey('terminal-selection-start-handle'),
    );
    final startKnob = find.byKey(
      const ValueKey('terminal-selection-start-knob'),
    );
    expect(startHandle, findsOneWidget);
    expect(startKnob, findsOneWidget);
    expect(tester.getSize(startHandle), const Size(48, 48));
    expect(tester.getSize(startKnob), const Size(22, 22));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
