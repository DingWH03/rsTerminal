import 'dart:io';

import 'package:flutter/services.dart';

/// Loads a terminal font from an explicit file path and exposes a stable
/// Flutter family name. Empty paths fall back to the bundled DejaVu Mono.
class TerminalFonts {
  static const fallback = 'RsTerminalMono';
  static final Map<String, String> _loaded = {};

  static String familyFor(String path) {
    if (path.isEmpty) return fallback;
    return _loaded[path] ?? fallback;
  }

  static Future<String> ensure(String path) async {
    if (path.isEmpty || _loaded.containsKey(path)) return familyFor(path);
    try {
      final file = File(path);
      if (!await file.exists()) return fallback;
      final bytes = await file.readAsBytes();
      final family = 'RsTerminalCustom${path.hashCode.abs()}';
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
      _loaded[path] = family;
      return family;
    } catch (_) {
      return fallback;
    }
  }
}
