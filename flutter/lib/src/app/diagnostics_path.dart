import 'platform_info.dart';

/// Directory where the Rust logger writes `rsterm.log`.
///
/// Mirrors `rsterm_logging::LogConfig::from_env`: `RSTERM_LOG_DIR` overrides
/// `<config>/logs` when set to a non-empty value.
String diagnosticsLogDirectory(String configDir, {String? logDirOverride}) {
  final override = logDirOverride ?? appEnvironment('RSTERM_LOG_DIR');
  final trimmed = override?.trim();
  if (trimmed != null && trimmed.isNotEmpty) return trimmed;
  final root = configDir.trim();
  if (root.isEmpty) return '';
  final sep = appPathSeparator;
  return root.endsWith(sep) ? '${root}logs' : '$root${sep}logs';
}

/// Full path of the active log file, or empty when no config directory exists.
String diagnosticsLogFile(String configDir, {String? logDirOverride}) {
  final dir = diagnosticsLogDirectory(
    configDir,
    logDirOverride: logDirOverride,
  );
  if (dir.isEmpty) return '';
  final sep = appPathSeparator;
  return dir.endsWith(sep) ? '${dir}rsterm.log' : '$dir${sep}rsterm.log';
}
