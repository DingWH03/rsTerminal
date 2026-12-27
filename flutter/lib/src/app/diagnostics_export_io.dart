import 'dart:io';

import 'diagnostics_format.dart' show diagnosticsFileName;
import 'platform_info.dart';

/// Writes a diagnostics bundle next to the app config and returns its path.
Future<String> exportDiagnosticsText(
  String text, {
  required String configDir,
}) async {
  final root = configDir.trim().isNotEmpty
      ? Directory(configDir.trim())
      : Directory.systemTemp;
  final dir = Directory('${root.path}${appPathSeparator}diagnostics');
  await dir.create(recursive: true);
  final file = File('${dir.path}$appPathSeparator${diagnosticsFileName()}');
  await file.writeAsString(text, flush: true);
  return file.path;
}
