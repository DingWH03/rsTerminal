/// Masks common secret values that might appear in pasted log lines.
String redactDiagnosticSecrets(String input) {
  var out = input;

  // PEM/PGP/OpenSSH private key blocks, including a truncated log tail where
  // the END marker was cut off.
  out = out.replaceAll(
    RegExp(
      r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----|$)',
      caseSensitive: false,
    ),
    '<redacted private key>',
  );

  // Authorization header (including Proxy-Authorization).
  out = out.replaceAllMapped(
    RegExp(
      r'(^|[^A-Za-z0-9_])((?:proxy[-_])?authorization)([ \t]*:[ \t]*)[^\r\n]*',
      caseSensitive: false,
      multiLine: true,
    ),
    (m) => '${m[1]}${m[2]}${m[3]}<redacted>',
  );

  // Assignment-style secrets: env vars with prefixes (SSH_PASSWORD,
  // ANDROID_KEY_PASSWORD, GPG_PASSPHRASE, MY_SECRET), JSON/YAML keys, quoted
  // values, multi-word values and CLI flags such as `--token=...`.
  // Redact the whole remainder of the line so quoted/multi-word values and
  // trailing fragments cannot leak.
  out = out.replaceAllMapped(
    RegExp(
      r'''(^|[^A-Za-z0-9_])([A-Za-z0-9_.-]*(?:password|passwd|passphrase|token|secret|api[_-]?key|private[_-]?key|access[_-]?key|credential))(["']?[ \t]*(?::=|[:=])[ \t]*|[ \t]+)[^\r\n]*''',
      caseSensitive: false,
      multiLine: true,
    ),
    (m) => '${m[1]}${m[2]}${m[3]}<redacted>',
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
