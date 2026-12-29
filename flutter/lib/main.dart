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
    final engine = createEngine();
    final bootstrap = engine.bootstrap();
    if (bootstrap.appVersion.isEmpty) {
      throw StateError('smoke test bootstrap returned empty version');
    }
    stdout.writeln('RSTERM_SMOKE_OK');
    exit(0);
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
  await desktopWindow.init();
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
