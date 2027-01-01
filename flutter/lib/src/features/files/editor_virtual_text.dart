/// Chunked UTF-16 text store for the virtual editor page.
///
/// Typical keystrokes split/replace only the touched chunk, avoiding an
/// O(page size) string copy on every edit. The full String is materialized
/// lazily for explicit operations such as search, copy, save or leaving
/// virtual mode.
class EditorVirtualText {
  final List<String> _chunks = [];
  int _length = 0;
  int _version = 0;
  String? _cached;

  int get length => _length;
  int get version => _version;
  bool get isEmpty => _length == 0;

  void setText(String text) {
    _chunks
      ..clear()
      ..add(text);
    _length = text.length;
    _cached = text;
    _version++;
  }

  String get text {
    final cached = _cached;
    if (cached != null) return cached;
    final joined = _chunks.join();
    _chunks
      ..clear()
      ..add(joined);
    _cached = joined;
    return joined;
  }

  String substring(int start, int end) {
    final from = start.clamp(0, _length);
    final to = end.clamp(from, _length);
    if (from >= to) return '';
    final out = StringBuffer();
    var cursor = 0;
    for (final chunk in _chunks) {
      final chunkStart = cursor;
      final chunkEnd = cursor + chunk.length;
      cursor = chunkEnd;
      if (chunkEnd <= from) continue;
      if (chunkStart >= to) break;
      final localStart = from > chunkStart ? from - chunkStart : 0;
      final localEnd = to < chunkEnd ? to - chunkStart : chunk.length;
      if (localEnd > localStart) {
        out.write(chunk.substring(localStart, localEnd));
      }
    }
    return out.toString();
  }

  int codeUnitAt(int index) {
    var cursor = 0;
    for (final chunk in _chunks) {
      final next = cursor + chunk.length;
      if (index < next) return chunk.codeUnitAt(index - cursor);
      cursor = next;
    }
    throw RangeError.index(index, this, 'index', null, _length);
  }

  void replaceRange(int start, int end, String replacement) {
    final from = start.clamp(0, _length);
    final to = end.clamp(from, _length);
    if (from == to && replacement.isEmpty) return;
    final next = <String>[];
    var cursor = 0;
    var inserted = false;
    var handledEnd = false;
    for (var i = 0; i < _chunks.length; i++) {
      final chunk = _chunks[i];
      final chunkStart = cursor;
      final chunkEnd = cursor + chunk.length;
      cursor = chunkEnd;
      if (chunkEnd <= from) {
        next.add(chunk);
        continue;
      }
      if (chunkStart >= to && handledEnd) {
        next.add(chunk);
        continue;
      }
      if (chunkStart >= to) {
        if (!inserted) {
          if (replacement.isNotEmpty) next.add(replacement);
          inserted = true;
        }
        next.add(chunk);
        for (var j = i + 1; j < _chunks.length; j++) {
          next.add(_chunks[j]);
        }
        handledEnd = true;
        break;
      }
      if (!inserted) {
        if (from > chunkStart) {
          next.add(chunk.substring(0, from - chunkStart));
        }
        if (replacement.isNotEmpty) next.add(replacement);
        inserted = true;
      }
      if (to < chunkEnd) {
        next.add(chunk.substring((to - chunkStart).clamp(0, chunk.length)));
        for (var j = i + 1; j < _chunks.length; j++) {
          next.add(_chunks[j]);
        }
        handledEnd = true;
        break;
      }
    }
    if (!inserted && replacement.isNotEmpty) next.add(replacement);
    if (next.isEmpty && _length == 0 && replacement.isEmpty) {
      // Keep at least one empty chunk so substring/codeUnitAt remain simple.
    }
    _chunks
      ..clear()
      ..addAll(next);
    _length += replacement.length - (to - from);
    _version++;
    _cached = null;
    if (_chunks.length > 512) {
      final joined = _chunks.join();
      _chunks
        ..clear()
        ..add(joined);
      _cached = joined;
    }
  }
}
