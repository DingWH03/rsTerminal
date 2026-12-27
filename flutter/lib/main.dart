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
  registerBundledLicenses();
  NativePlatform.instance.init();
  await RustLib.init();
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
    await EditorIpcServer.instance.start(controller);
  }
  NativePlatform.instance.onNotificationExit = () {
    unawaited(controller.exitFromNotification());
  };
  runApp(AppScope(controller: controller, child: const RsTermApp()));
}
