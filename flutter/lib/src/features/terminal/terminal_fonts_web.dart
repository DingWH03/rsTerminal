class TerminalFonts {
  static const fallback = 'RsTerminalMono';

  static String familyFor(String path) => fallback;

  static Future<String> ensure(String path) async => fallback;
}
