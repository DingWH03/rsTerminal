import '../rust/api/types.dart';
import 'app_controller.dart';
import 'diagnostics_export.dart';
import 'diagnostics_format.dart';
import 'diagnostics_log.dart';
import 'diagnostics_path.dart';
import 'platform_info.dart';

export 'diagnostics_format.dart';
export 'diagnostics_path.dart';

/// Builds the plain-text diagnostics bundle shown/copied from Settings → About.
///
/// Pure helper for tests and export: callers pass the current runtime
/// projection plus an optional already-redacted log tail.
String buildDiagnosticsText({
  required String appVersion,
  required String platform,
  required String configDir,
  required String homeDir,
  required String defaultShell,
  required AppCapabilities capabilities,
  required PrefsData prefs,
  required bool dbEncrypted,
  required bool remoteBridge,
  String? logTail,
  DateTime? generatedAt,
}) {
  final now = (generatedAt ?? DateTime.now()).toUtc().toIso8601String();
  final buffer = StringBuffer()
    ..writeln('RsTerminal diagnostics')
    ..writeln('Generated (UTC): $now')
    ..writeln('Version: ${appVersion.trim().isEmpty ? 'unknown' : appVersion}')
    ..writeln('Platform: $platform')
    ..writeln('Remote bridge: $remoteBridge')
    ..writeln('Config directory: $configDir')
    ..writeln('Home directory: $homeDir')
    ..writeln('Default shell: $defaultShell')
    ..writeln('Log file: ${diagnosticsLogFile(configDir)}')
    ..writeln('Database file: ${_join(configDir, 'app.db')}')
    ..writeln('Database encrypted: $dbEncrypted')
    ..writeln('Capabilities:')
    ..writeln('  local_terminal=${capabilities.localTerminal}')
    ..writeln('  ssh=${capabilities.ssh}')
    ..writeln('  serial=${capabilities.serial}')
    ..writeln('  ble=${capabilities.ble}')
    ..writeln('Preferences:')
    ..writeln('  language=${prefs.language}')
    ..writeln('  ui_theme=${prefs.uiTheme}')
    ..writeln('  input_mode=${prefs.inputMode}')
    ..writeln('  monitor_remote_files=${prefs.monitorRemoteFiles}')
    ..writeln('  check_updates=${prefs.checkUpdates}')
    ..writeln('  update_check_prompted=${prefs.updateCheckPrompted}')
    ..writeln('  text_open_mode=${prefs.textOpenMode}')
    ..writeln('  terminal_status_bar=${prefs.terminalStatusBar}')
    ..writeln('  file_view_mode=${prefs.fileViewMode}')
    ..writeln('  file_pane_layout=${prefs.filePaneLayout}');
  final tail = logTail?.trim();
  if (tail != null && tail.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('--- Recent log excerpt (secrets redacted) ---')
      ..writeln(redactDiagnosticSecrets(tail));
  } else if (appIsWeb) {
    buffer
      ..writeln()
      ..writeln('--- No log excerpt in web browser builds ---')
      ..writeln(
        'Browser diagnostics do not read server log files; inspect the '
        'server log directory configured by RSTERM_LOG_DIR on the server.',
      );
  } else {
    buffer
      ..writeln()
      ..writeln('--- No readable log excerpt ---');
  }
  return buffer.toString();
}

/// Collects diagnostics from the current controller, including a redacted log
/// excerpt when the platform exposes the local log file.
Future<String> collectDiagnostics(AppController controller) async {
  final logTail = await readDiagnosticsLogTail(controller.configDir);
  return buildDiagnosticsText(
    appVersion: controller.appVersion,
    platform: controller.capabilities.platform,
    configDir: controller.configDir,
    homeDir: controller.homeDir,
    defaultShell: controller.defaultShell,
    capabilities: controller.capabilities,
    prefs: controller.prefs,
    dbEncrypted: controller.databaseEncrypted,
    remoteBridge: controller.bridge.isRemote,
    logTail: logTail,
  );
}

/// Export diagnostics to a local file (native) or browser download (web).
Future<String> exportDiagnostics(AppController controller) async {
  final text = await collectDiagnostics(controller);
  return exportDiagnosticsText(text, configDir: controller.configDir);
}

String _join(String root, String first, [String? second]) {
  if (root.trim().isEmpty) return '';
  final sep = appPathSeparator;
  final normalized = root.endsWith(sep) ? root : '$root$sep';
  return second == null ? '$normalized$first' : '$normalized$first$sep$second';
}
