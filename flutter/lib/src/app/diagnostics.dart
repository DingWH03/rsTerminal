import '../rust/api/types.dart';
import 'app_controller.dart';
import 'diagnostics_export.dart';
import 'platform_info.dart';

export 'diagnostics_format.dart';

/// Builds the plain-text diagnostics bundle shown/copied from Settings → About.
///
/// Pure helper for tests and export: callers pass the current runtime
/// projection plus an optional already-redacted log tail from Rust.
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
  String? logFilePath,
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
    ..writeln('Log file: ${logFilePath?.trim() ?? ''}')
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
    ..writeln('  terminal_confirm_copy=${prefs.terminalConfirmCopy}')
    ..writeln('  terminal_confirm_paste=${prefs.terminalConfirmPaste}')
    ..writeln('  file_view_mode=${prefs.fileViewMode}')
    ..writeln('  file_pane_layout=${prefs.filePaneLayout}');
  final tail = logTail?.trim();
  if (tail != null && tail.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('--- Recent log excerpt (secrets redacted) ---')
      ..writeln(tail);
  } else {
    buffer
      ..writeln()
      ..writeln('--- No readable log excerpt ---');
  }
  return buffer.toString();
}

/// Collects diagnostics from the current controller, including the resolved
/// server/local log path and Rust-redacted bounded log excerpt.
Future<String> collectDiagnostics(AppController controller) async {
  final logPath = await controller.bridge.diagnosticsLogPath();
  final logTail = await controller.bridge.diagnosticsLogTail();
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
    logFilePath: logPath,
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
