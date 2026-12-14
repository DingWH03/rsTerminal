// ignore_for_file: prefer_initializing_formals
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/services.dart';

/// Minimal loader for the existing rust-i18n YAML resources.
///
/// The Rust project already ships complete `en.yml` / `zh-CN.yml` files.
/// Reusing them keeps Flutter and the legacy egui UI text-identical without a
/// second translation catalogue.
class L10n {
  L10n({
    required Map<String, String> en,
    required Map<String, String> zh,
    required this.language,
  }) : _en = en,
       _zh = zh;

  final Map<String, String> _en;
  final Map<String, String> _zh;

  /// `system`, `zh_cn`, or `en`.
  final String language;

  bool get isZh {
    if (language == 'zh_cn') return true;
    if (language == 'en') return false;
    final code = PlatformDispatcher.instance.locale.languageCode;
    return code.toLowerCase() == 'zh';
  }

  L10n withLanguage(String next) => L10n(en: _en, zh: _zh, language: next);

  String t(String key, [Map<String, Object?> args = const {}]) {
    var value = (isZh ? _zh[key] : _en[key]) ?? _en[key] ?? key;
    for (final entry in args.entries) {
      value = value.replaceAll('%{${entry.key}}', '${entry.value}');
    }
    return value;
  }

  static Future<L10n> load(String language) async {
    final en = await _loadAsset('assets/locales/en.yml');
    final zh = await _loadAsset('assets/locales/zh-CN.yml');
    return L10n(en: en, zh: zh, language: language);
  }

  static Future<Map<String, String>> _loadAsset(String path) async {
    final raw = await rootBundle.loadString(path);
    final out = <String, String>{};
    final line = RegExp(r'^([A-Za-z0-9_]+):\s*"(.*)"\s*$');
    for (final text in const LineSplitter().convert(raw)) {
      final trimmed = text.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final m = line.firstMatch(trimmed);
      if (m == null) continue;
      final key = m.group(1)!;
      var value = m.group(2)!;
      value = value
          .replaceAll(r'\"', '"')
          .replaceAll(r'\\', r'\')
          .replaceAll(r'\n', '\n');
      out[key] = value;
    }
    return out;
  }
}
