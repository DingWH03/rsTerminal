import 'dart:io';

import 'diagnostics_format.dart' show diagnosticsFileName;
import 'platform_info.dart';

/// Writes a diagnostics bundle next to the app config and returns its path.
///
/// On Unix the directory is restricted to 0700 and the file to 0600. A unique
/// filename is chosen without overwriting an existing export, even when two
/// exports happen within the same second.
Future<String> exportDiagnosticsText(
  String text, {
  required String configDir,
  DateTime? now,
}) async {
  final root = configDir.trim().isNotEmpty
      ? Directory(configDir.trim())
      : Directory.systemTemp;
  final dir = Directory('${root.path}${appPathSeparator}diagnostics');
  await dir.create(recursive: true);
  await _restrictPermissions(dir.path, '700');
  final base = diagnosticsFileName(now);
  final stem = base.endsWith('.txt')
      ? base.substring(0, base.length - 4)
      : base;
  for (var sequence = 0; sequence < 1000; sequence++) {
    final name = sequence == 0 ? base : '$stem-$sequence.txt';
    final file = File('${dir.path}$appPathSeparator$name');
    try {
      await file.create(exclusive: true);
    } on FileSystemException {
      if (await file.exists()) continue;
      rethrow;
    }
    await _restrictPermissions(file.path, '600');
    await file.writeAsString(text, flush: true);
    return file.path;
  }
  throw const FileSystemException(
    'Could not allocate a unique diagnostics file',
  );
}

Future<void> _restrictPermissions(String path, String mode) async {
  if (Platform.isWindows) return;
  final result = await Process.run('chmod', [mode, path]);
  if (result.exitCode != 0) {
    throw FileSystemException(
      'Could not restrict permissions on $path: ${result.stderr}',
      path,
    );
  }
}
