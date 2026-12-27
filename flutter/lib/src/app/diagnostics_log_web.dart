/// Browsers cannot read server log files; web diagnostics stay environment-only
/// and the bundle explicitly notes that no server log excerpt is included.
Future<String?> readDiagnosticsLogTail(
  String configDir, {
  int maxLines = 160,
  int maxBytes = 16384,
  String? logDirOverride,
}) async => null;
