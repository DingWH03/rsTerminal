import 'package:super_clipboard/super_clipboard.dart';

/// Bridges rsTerminal's local-file clipboard with the OS file clipboard.
class SystemFileClipboard {
  SystemFileClipboard._();

  static List<String> _lastPaths = const [];
  static bool _lastCut = false;

  static String _baseName(String path) => path.split(RegExp(r'[/\\]')).last;

  static List<String> _normalize(List<String> paths) {
    final out = paths.map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
    out.sort();
    return out;
  }

  /// True when the OS clipboard still matches the local file set we wrote
  /// last, so internal cut/copy state can be reused.
  static bool matchesLastWrite(List<String> paths) {
    final a = _normalize(paths);
    final b = _normalize(_lastPaths);
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool get lastWriteWasCut => _lastCut;

  static Future<void> writeFiles(
    List<String> paths, {
    required bool cut,
  }) async {
    if (paths.isEmpty) return;
    final clipboard = SystemClipboard.instance;
    if (clipboard == null) return;
    try {
      final items = <DataWriterItem>[];
      for (final path in paths) {
        final item = DataWriterItem(suggestedName: _baseName(path));
        item.add(Formats.fileUri(Uri.file(path)));
        items.add(item);
      }
      await clipboard.write(items);
      _lastPaths = List.unmodifiable(paths);
      _lastCut = cut;
    } catch (_) {
      // Clipboard access can be unavailable (for example headless sessions).
    }
  }

  static Future<List<String>> readFiles() async {
    final clipboard = SystemClipboard.instance;
    if (clipboard == null) return const [];
    try {
      final reader = await clipboard.read();
      final out = <String>[];
      for (final item in reader.items) {
        if (!item.canProvide(Formats.fileUri)) continue;
        final uri = await item.readValue<Uri>(Formats.fileUri);
        if (uri == null || !uri.isScheme('file')) continue;
        try {
          final path = uri.toFilePath();
          if (path.isNotEmpty && !out.contains(path)) out.add(path);
        } catch (_) {}
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}
