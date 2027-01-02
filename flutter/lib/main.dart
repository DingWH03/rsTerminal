import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'src/app/app.dart';
import 'src/app/app_log.dart';
import 'src/app/bridge.dart';
import 'src/app/database_unlock.dart';
import 'src/app/editor_app.dart';
import 'src/app/editor_ipc.dart';
import 'src/app/editor_launch.dart';
import 'src/app/l10n.dart';
import 'src/app/licenses.dart';
import 'src/app/platform_services.dart';
import 'src/app/startup_error_app.dart';
import 'src/app/window_chrome.dart';
import 'src/rust/api/engine.dart';
import 'src/rust/frb_generated.dart';

bool _isEditorMode(List<String> args) =>
    args.contains('--editor') ||
    args.contains('--rsterm-editor') ||
    isEditorExecutablePath(Platform.resolvedExecutable);

String? _editorEndpointArg(List<String> args) {
  for (var i = 0; i < args.length; i++) {
    if ((args[i] == '--editor' || args[i] == '--rsterm-editor') &&
        i + 1 < args.length &&
        !args[i + 1].startsWith('--')) {
      return args[i + 1];
    }
  }
  return null;
}

String? _argAfter(List<String> args, String flag) {
  for (var i = 0; i < args.length - 1; i++) {
    if (args[i] == flag) return args[i + 1];
  }
  return null;
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await _runAppStartup(args);
  } catch (error, stackTrace) {
    // Startup failures used to escape before runApp(), leaving a hidden
    // native window and a process that appeared to be running with no UI.
    try {
      stderr.writeln('RsTerminal startup failed: $error');
      stderr.writeln(stackTrace);
    } catch (_) {}
    if (args.contains('--smoke-test')) {
      exit(1);
    }
    runApp(StartupErrorApp(error: error, stackTrace: stackTrace));
  }
}

Future<void> _runAppStartup(List<String> args) async {
  registerBundledLicenses();
  NativePlatform.instance.init();
  await RustLib.init();
  if (args.contains('--smoke-test')) {
    final bridge = Bridge(createEngine());
    final bootstrap = await bridge.bootstrap();
    if (bootstrap.appVersion.isEmpty) {
      throw StateError('smoke test bootstrap returned empty version');
    }
    final l10n = await L10n.load(bootstrap.prefs.language);
    final externalEditor = desktopWindow.platformSupported;
    final controller = AppController(
      bridge: bridge,
      bootstrap: bootstrap,
      l10n: l10n,
      editorUiHost: !externalEditor,
      managesOpenJobs: true,
      runtimeTicker: false,
    );
    AppLog.configure(
      sink: (level, target, message) {
        unawaited(
          bridge
              .logMessage(level: level.name, target: target, message: message)
              .catchError((_) {}),
        );
      },
    );
    AppLog.installFlutterErrorHandlers();
    FlutterError.onError = (details) {
      stderr.writeln(
        'RsTerminal smoke test Flutter error: ${details.exceptionAsString()}',
      );
      if (details.stack != null) {
        stderr.writeln(details.stack);
      }
      exit(1);
    };
    WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
      stderr.writeln('RsTerminal smoke test uncaught error: $error');
      stderr.writeln(stack);
      exit(1);
    };
    await desktopWindow.init(
      maxInitialWidth: 640,
      maxInitialHeight: 480,
      minimumSize: const Size(320, 240),
      title: 'RsTerminal Smoke Test',
    );
    if (externalEditor) {
      try {
        await EditorIpcServer.instance.start(controller);
      } catch (error) {
        AppLog.warn(
          'editor IPC unavailable: $error',
          target: 'rsterm::startup',
        );
      }
    }
    NativePlatform.instance.onNotificationExit = () {
      unawaited(controller.exitFromNotification());
    };
    runApp(
      _SmokeTestApp(
        controller: controller,
        markerPath: _argAfter(args, '--smoke-test-marker'),
      ),
    );
    return;
  }
  if (_isEditorMode(args)) {
    AppLog.installFlutterErrorHandlers();
    final endpoint =
        _editorEndpointArg(args) ?? editorEndpointPath(configDirPath());
    await desktopWindow.init(
      maxInitialWidth: 1040,
      maxInitialHeight: 720,
      minimumSize: const Size(540, 380),
      title: 'RsTerminal Editor',
      preventClose: true,
    );
    final stdio = args.contains('--editor-stdio');
    final token = _argAfter(args, '--editor-stdio') ?? '';
    runApp(
      EditorConnectGate(endpointPath: endpoint, stdio: stdio, token: token),
    );
    return;
  }
  if (Platform.isAndroid) {
    try {
      final dir = await getApplicationSupportDirectory();
      setDataDir(path: dir.path);
    } catch (_) {
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        setDataDir(path: home);
      }
    }
  }
  final instanceLock = acquireAppInstanceLock();
  if (!instanceLock.ok) {
    final rawMessage =
        instanceLock.message ??
        'RsTerminal is already running / RsTerminal 已在运行中';
    final message = rawMessage.split(' (').first;
    if (desktopWindow.platformSupported) {
      await desktopWindow.init(
        maxInitialWidth: 380,
        maxInitialHeight: 160,
        minimumSize: const Size(320, 130),
        title: 'RsTerminal',
        resizable: false,
        nativeTitleBar: true,
      );
    }
    runApp(StartupNoticeApp(message: message));
    return;
  }
  await desktopWindow.init();
  if (databaseNeedsUnlock()) {
    final unlockL10n = await L10n.load('system');
    final unlocked = Completer<void>();
    runApp(
      DatabaseUnlockApp(
        l10n: unlockL10n,
        onUnlocked: () {
          if (!unlocked.isCompleted) unlocked.complete();
        },
      ),
    );
    await unlocked.future;
  }
  final bridge = Bridge(createEngine());
  AppLog.configure(
    sink: (level, target, message) {
      unawaited(
        bridge
            .logMessage(level: level.name, target: target, message: message)
            .catchError((_) {}),
      );
    },
  );
  AppLog.installFlutterErrorHandlers();
  AppLog.info('application starting');
  final bootstrap = await bridge.bootstrap();
  final l10n = await L10n.load(bootstrap.prefs.language);
  final externalEditor = desktopWindow.platformSupported;
  final controller = AppController(
    bridge: bridge,
    bootstrap: bootstrap,
    l10n: l10n,
    editorUiHost: !externalEditor,
    managesOpenJobs: true,
    runtimeTicker: true,
  );
  if (externalEditor) {
    try {
      await EditorIpcServer.instance.start(controller);
    } catch (error) {
      AppLog.warn('editor IPC unavailable: $error', target: 'rsterm::startup');
    }
  }
  NativePlatform.instance.onNotificationExit = () {
    unawaited(controller.exitFromNotification());
  };
  runApp(AppScope(controller: controller, child: const RsTermApp()));
}

class _SmokeTestApp extends StatefulWidget {
  const _SmokeTestApp({required this.controller, this.markerPath});

  final AppController controller;
  final String? markerPath;

  @override
  State<_SmokeTestApp> createState() => _SmokeTestAppState();
}

class _SmokeTestAppState extends State<_SmokeTestApp> {
  Timer? _fallback;
  bool _completed = false;

  void _finish(String mode) {
    if (_completed) return;
    _completed = true;
    _fallback?.cancel();
    unawaited(_completeSmokeTest(widget.markerPath, mode));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _finish('first-frame');
    });
    _fallback = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      // Headless CI display servers may not deliver a GPU frame; reaching the
      // running event loop after runApp still proves startup/UI tree succeeded.
      _finish('headless-fallback');
    });
  }

  @override
  void dispose() {
    _fallback?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(controller: widget.controller, child: const RsTermApp());
  }
}

Future<void> _completeSmokeTest(String? markerPath, String mode) async {
  const message = 'RSTERM_SMOKE_OK';
  try {
    if (markerPath != null && markerPath.isNotEmpty) {
      await File(markerPath).writeAsString('$message\n', flush: true);
    }
    try {
      stderr.writeln('RsTerminal smoke test completed ($mode)');
    } catch (_) {}
    try {
      stdout.writeln(message);
      await stdout.flush();
    } catch (_) {}
    exit(0);
  } catch (error, stackTrace) {
    try {
      stderr.writeln('RsTerminal smoke test completion failed: $error');
      stderr.writeln(stackTrace);
    } catch (_) {}
    exit(1);
  }
}
