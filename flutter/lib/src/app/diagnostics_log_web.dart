/// Browsers cannot read server log files; web diagnostics stay environment-only.
Future<String?> readDiagnosticsLogTail(
  String configDir, {
  int maxLines = 160,
  int maxBytes = 16384,
}) async => null;
