import 'dart:typed_data';

import 'package:super_clipboard/super_clipboard.dart';

import '../../app/platform_info.dart';

/// Windows Explorer uses the `Preferred DropEffect` clipboard format to tell
/// whether a file clipboard payload is a copy (1) or a cut/move (2).
const int _dropEffectCopy = 1;
const int _dropEffectMove = 2;

Future<Uint8List?> _decodePreferredDropEffect(
  PlatformDataProvider provider,
  PlatformFormat format,
) async {
  final value = await provider.getData(format);
  if (value is Uint8List) return value;
  if (value is List<int>) return Uint8List.fromList(value);
  return null;
}

Object? _encodePreferredDropEffect(Uint8List value, PlatformFormat format) =>
    value;

const _preferredDropEffect = SimpleValueFormat<Uint8List>(
  windows: SimplePlatformCodec<Uint8List>(
    formats: ['Preferred DropEffect'],
    onDecode: _decodePreferredDropEffect,
    onEncode: _encodePreferredDropEffect,
  ),
);

Uint8List _dropEffectBytes(bool cut) {
  final bytes = Uint8List(4);
  ByteData.sublistView(bytes)
      .setUint32(0, cut ? _dropEffectMove : _dropEffectCopy, Endian.little);
  return bytes;
}

bool _isCutDropEffect(Uint8List? data) {
  if (data == null || data.length < 4) return false;
  final value = ByteData.sublistView(data).getUint32(0, Endian.little);
  return (value & _dropEffectMove) != 0;
}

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
      final effect = appIsWindows ? _dropEffectBytes(cut) : null;
      final items = <DataWriterItem>[];
      for (final path in paths) {
        final item = DataWriterItem(suggestedName: _baseName(path));
        item.add(Formats.fileUri(Uri.file(path)));
        if (effect != null) {
          item.add(_preferredDropEffect(effect));
        }
        items.add(item);
      }
      await clipboard.write(items);
      _lastPaths = List.unmodifiable(paths);
      _lastCut = cut;
    } catch (_) {
      // Clipboard access can be unavailable (for example headless sessions).
    }
  }

  static Future<({List<String> paths, bool cut})> readFilesWithCut() async {
    final clipboard = SystemClipboard.instance;
    if (clipboard == null) return (paths: const <String>[], cut: false);
    try {
      final reader = await clipboard.read();
      final out = <String>[];
      var cut = false;
      if (appIsWindows && reader.canProvide(_preferredDropEffect)) {
        try {
          final effect = await reader.readValue<Uint8List>(
            _preferredDropEffect,
          );
          cut = _isCutDropEffect(effect);
        } catch (_) {}
      }
      for (final item in reader.items) {
        if (!item.canProvide(Formats.fileUri)) continue;
        final uri = await item.readValue<Uri>(Formats.fileUri);
        if (uri == null || !uri.isScheme('file')) continue;
        try {
          final path = uri.toFilePath();
          if (path.isNotEmpty && !out.contains(path)) out.add(path);
        } catch (_) {}
      }
      return (paths: out, cut: cut && out.isNotEmpty);
    } catch (_) {
      return (paths: const <String>[], cut: false);
    }
  }

  static Future<List<String>> readFiles() async =>
      (await readFilesWithCut()).paths;
}
