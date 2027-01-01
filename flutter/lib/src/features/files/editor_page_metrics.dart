import 'dart:collection';

/// Incremental UTF-16 line-start and display-column index for one editor page.
///
/// Page load scans once; subsequent local edits update only affected lines so
/// per-keystroke Dart work no longer scans the full 2 MiB page text.
class EditorPageMetrics {
  final List<int> _starts = [0];
  final List<int> _columns = [0];
  final SplayTreeMap<int, int> _columnCounts = SplayTreeMap<int, int>();

  /// Merged affected-line code units scanned by the last [applyEdit].
  int lastEditScannedCodeUnits = 0;

  List<int> get lineStarts => _starts;
  int get lineCount => _starts.length;
  int get newlines => _starts.length - 1;
  int get maxColumns =>
      _columnCounts.isEmpty ? 0 : (_columnCounts.lastKey() ?? 0);

  void reset(String text) {
    _starts
      ..clear()
      ..add(0);
    _columns.clear();
    _columnCounts.clear();
    var column = 0;
    for (var i = 0; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      if (code == 10) {
        _columns.add(column);
        _addColumnCount(column);
        column = 0;
        _starts.add(i + 1);
      } else if (code == 9) {
        column += 4 - (column % 4);
      } else if (code != 13) {
        column += code > 0x7f ? 2 : 1;
      }
    }
    _columns.add(column);
    _addColumnCount(column);
  }

  int lineIndexForOffset(int offset) {
    if (_starts.isEmpty) return 0;
    final clamped = offset.clamp(0, _lineEndOffset(_starts.length - 1));
    var lo = 0;
    var hi = _starts.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_starts[mid] <= clamped) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return (lo - 1).clamp(0, _starts.length - 1);
  }

  int lineStart(int line) => _starts[line.clamp(0, _starts.length - 1)];

  int lineEnd(int line, int textLength) {
    final index = line.clamp(0, _starts.length - 1);
    if (index + 1 < _starts.length) return _starts[index + 1] - 1;
    return textLength;
  }

  int _lineEndOffset(int line) {
    if (line + 1 < _starts.length) return _starts[line + 1] - 1;
    return _starts[line];
  }

  void _addColumnCount(int column) {
    _columnCounts[column] = (_columnCounts[column] ?? 0) + 1;
  }

  void _removeColumnCount(int column) {
    final next = (_columnCounts[column] ?? 0) - 1;
    if (next <= 0) {
      _columnCounts.remove(column);
    } else {
      _columnCounts[column] = next;
    }
  }

  /// Apply a UTF-16 edit to [oldText] and update only affected line metadata.
  /// Returns the number of new/updated lines replacing the affected old lines.
  int applyEdit(String oldText, int start, int end, String replacement) {
    final oldLength = oldText.length;
    final clampedStart = start.clamp(0, oldLength);
    final clampedEnd = end.clamp(clampedStart, oldLength);
    final startLine = lineIndexForOffset(clampedStart);
    final endLine = lineIndexForOffset(clampedEnd);
    final segmentStart = _starts[startLine];
    final segmentEnd = endLine + 1 < _starts.length
        ? _starts[endLine + 1]
        : oldLength;
    return applyEditWithSegments(
      clampedStart,
      clampedEnd,
      replacement,
      oldText.substring(segmentStart, clampedStart),
      oldText.substring(clampedEnd, segmentEnd),
      oldLength,
    );
  }

  /// Apply an edit when the caller already extracted the affected-line prefix
  /// and suffix (for example from a chunked virtual text store).
  int applyEditWithSegments(
    int start,
    int end,
    String replacement,
    String prefix,
    String suffix,
    int oldLength,
  ) {
    final clampedStart = start.clamp(0, oldLength);
    final clampedEnd = end.clamp(clampedStart, oldLength);
    final startLine = lineIndexForOffset(clampedStart);
    final endLine = lineIndexForOffset(clampedEnd);
    final segmentStart = _starts[startLine];
    final merged = '$prefix$replacement$suffix';
    lastEditScannedCodeUnits = merged.length;
    final endsWithNewline = merged.endsWith('\n');
    final hasFollowingLine = endLine + 1 < _starts.length;

    final newStarts = <int>[segmentStart];
    final newColumns = <int>[];
    var column = 0;
    for (var i = 0; i < merged.length; i++) {
      final code = merged.codeUnitAt(i);
      if (code == 10) {
        newColumns.add(column);
        column = 0;
        newStarts.add(segmentStart + i + 1);
      } else if (code == 9) {
        column += 4 - (column % 4);
      } else if (code != 13) {
        column += code > 0x7f ? 2 : 1;
      }
    }
    newColumns.add(column);

    // A trailing newline in the merged segment produces the start of the
    // following old line; keep that line's existing metadata instead.
    if (endsWithNewline && hasFollowingLine) {
      newStarts.removeLast();
      newColumns.removeLast();
    }

    for (var i = startLine; i <= endLine; i++) {
      _removeColumnCount(_columns[i]);
    }
    for (final col in newColumns) {
      _addColumnCount(col);
    }
    _starts.replaceRange(startLine, endLine + 1, newStarts);
    _columns.replaceRange(startLine, endLine + 1, newColumns);

    final delta = replacement.length - (clampedEnd - clampedStart);
    if (startLine + newStarts.length < _starts.length) {
      for (var i = startLine + newStarts.length; i < _starts.length; i++) {
        _starts[i] += delta;
      }
    }
    return newStarts.length;
  }
}
