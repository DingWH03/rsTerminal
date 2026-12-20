import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'src/app/app.dart';
import 'src/app/app_controller.dart';
import 'src/app/bridge.dart';
import 'src/app/database_unlock.dart';
import 'src/app/l10n.dart';
import 'src/app/platform_services.dart';
import 'src/app/window_chrome.dart';
import 'src/rust/api/engine.dart';
import 'src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  NativePlatform.instance.init();
  await RustLib.init();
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
  final bootstrap = await bridge.bootstrap();
  final l10n = await L10n.load(bootstrap.prefs.language);
  final controller = AppController(
    bridge: bridge,
    bootstrap: bootstrap,
    l10n: l10n,
  );
  NativePlatform.instance.onNotificationExit = () {
    unawaited(controller.exitFromNotification());
  };
  runApp(AppScope(controller: controller, child: const RsTermApp()));
}
