import 'dart:convert';
import 'dart:io';

import 'diagnostics_format.dart' show redactDiagnosticSecrets;
import 'platform_info.dart';

/// Reads the newest part of the active log file and redacts common secrets.
Future<String?> readDiagnosticsLogTail(
  String configDir, {
  int maxLines = 160,
  int maxBytes = 16384,
}) async {
  if (configDir.trim().isEmpty) return null;
  final sep = appPathSeparator;
  final file = File(
    '${configDir.trim()}${configDir.trim().endsWith(sep) ? '' : sep}'
    'logs${sep}rsterm.log',
  );
  try {
    if (!await file.exists()) return null;
    final length = await file.length();
    if (length <= 0) return null;
    final start = length > maxBytes ? length - maxBytes : 0;
    final raf = await file.open();
    try {
      await raf.setPosition(start);
      final bytes = await raf.read(length - start);
      var text = utf8.decode(bytes, allowMalformed: true);
      if (start > 0) {
        final firstBreak = text.indexOf('\n');
        if (firstBreak >= 0) text = text.substring(firstBreak + 1);
      }
      final lines = const LineSplitter().convert(text);
      final tail = lines.length > maxLines
          ? lines.sublist(lines.length - maxLines)
          : lines;
      return redactDiagnosticSecrets(tail.join('\n'));
    } finally {
      await raf.close();
    }
  } catch (_) {
    return null;
  }
}
