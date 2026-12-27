/// Masks common secret values that might appear in pasted log lines.
String redactDiagnosticSecrets(String input) {
  var out = input;
  out = out.replaceAllMapped(
    RegExp(
      r'\b(password|passwd|passphrase|token|secret|api[_-]?key|private[_-]?key)\b(\s*[:=]\s*|\s+)([^\s,;]+)',
      caseSensitive: false,
    ),
    (m) => '${m[1]}${m[2]}<redacted>',
  );
  out = out.replaceAllMapped(
    RegExp(r'\b(authorization)\s*:\s*[^\r\n]+', caseSensitive: false),
    (m) => '${m[1]}: <redacted>',
  );
  out = out.replaceAllMapped(
    RegExp(r'(--token\s+)(\S+)', caseSensitive: false),
    (m) => '${m[1]}<redacted>',
  );
  out = out.replaceAllMapped(
    RegExp(
      r'\b(RSTERM_WEB_TOKEN|RSTERM_DB_PASSWORD)=([^\s]+)',
      caseSensitive: false,
    ),
    (m) => '${m[1]}=<redacted>',
  );
  return out;
}

/// Filename used for exported diagnostics bundles.
String diagnosticsFileName([DateTime? now]) {
  final t = (now ?? DateTime.now()).toUtc();
  String two(int value) => value.toString().padLeft(2, '0');
  return 'rsterm-diagnostics-'
      '${t.year}${two(t.month)}${two(t.day)}-'
      '${two(t.hour)}${two(t.minute)}${two(t.second)}.txt';
}
