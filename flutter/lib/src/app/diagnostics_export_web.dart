import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'diagnostics_format.dart' show diagnosticsFileName;

/// Downloads a diagnostics bundle through the browser download flow.
Future<String> exportDiagnosticsText(
  String text, {
  required String configDir,
  DateTime? now,
}) async {
  final name = diagnosticsFileName(now);
  final blob = web.Blob(
    [text.toJS].toJS,
    web.BlobPropertyBag(type: 'text/plain;charset=utf-8'),
  );
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = name;
  anchor.click();
  web.URL.revokeObjectURL(url);
  return name;
}
