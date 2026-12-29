/// Filename used for exported diagnostics bundles.
String diagnosticsFileName([DateTime? now]) {
  final t = (now ?? DateTime.now()).toUtc();
  String two(int value) => value.toString().padLeft(2, '0');
  return 'rsterm-diagnostics-'
      '${t.year}${two(t.month)}${two(t.day)}-'
      '${two(t.hour)}${two(t.minute)}${two(t.second)}.txt';
}
