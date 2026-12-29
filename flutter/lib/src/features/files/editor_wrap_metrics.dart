import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

/// Per-logical-line wrapped row counts with a Fenwick tree for O(log n) top
/// lookup. Updating row counts for an edit never scans the page text.
class EditorWrapMetrics {
  final List<int> _rows = [];
  Int32List _tree = Int32List(1);
  double _width = 0;
  double _fontSize = 0;
  double _lineHeight = 0;
  int _version = 0;
  bool _configured = false;

  bool get isConfigured => _configured && _rows.isNotEmpty;
  int get lineCount => _rows.length;
  double get width => _width;
  double get fontSize => _fontSize;
  double get lineHeight => _lineHeight;
  int get version => _version;

  int get visualLines => _rows.isEmpty ? 0 : _prefixSum(_rows.length);

  bool matchesConfig(double width, double fontSize, double lineHeight) =>
      _configured &&
      _width == width &&
      _fontSize == fontSize &&
      _lineHeight == lineHeight;

  void invalidate() {
    _configured = false;
    _rows.clear();
    _tree = Int32List(1);
    _version++;
  }

  void rebuild(
    List<int> rows, {
    required double width,
    required double fontSize,
    required double lineHeight,
  }) {
    _rows
      ..clear()
      ..addAll(rows);
    _width = width;
    _fontSize = fontSize;
    _lineHeight = lineHeight;
    _configured = true;
    _buildTree();
    _version++;
  }

  void _buildTree() {
    final count = _rows.length;
    _tree = Int32List(count + 1);
    for (var i = 0; i < count; i++) {
      _tree[i + 1] += _rows[i];
      final parent = (i + 1) + ((i + 1) & -(i + 1));
      if (parent <= count) _tree[parent] += _tree[i + 1];
    }
  }

  int _prefixSum(int count) {
    var sum = 0;
    var index = count.clamp(0, _rows.length);
    while (index > 0) {
      sum += _tree[index];
      index -= index & -index;
    }
    return sum;
  }

  void _add(int index, int delta) {
    var i = index + 1;
    while (i < _tree.length) {
      _tree[i] += delta;
      i += i & -i;
    }
  }

  void updateLines(int startLine, int removedCount, List<int> newRows) {
    if (!_configured || startLine < 0 || startLine > _rows.length) {
      invalidate();
      return;
    }
    final clampedRemoved = removedCount.clamp(0, _rows.length - startLine);
    if (clampedRemoved == newRows.length) {
      for (var i = 0; i < newRows.length; i++) {
        final index = startLine + i;
        final delta = newRows[i] - _rows[index];
        if (delta != 0) {
          _rows[index] = newRows[i];
          _add(index, delta);
        }
      }
    } else {
      _rows.replaceRange(startLine, startLine + clampedRemoved, newRows);
      _buildTree();
    }
    _version++;
  }

  double topOf(int line) {
    if (_rows.isEmpty) return 0;
    if (line <= 0) return 0;
    if (line >= _rows.length) return visualLines * _lineHeight;
    return _prefixSum(line) * _lineHeight;
  }

  int rowsAt(int line) {
    if (line < 0 || line >= _rows.length) return 1;
    return _rows[line];
  }

  int lineForVisualOffset(double y) {
    if (_rows.isEmpty) return 0;
    final targetRows = _lineHeight > 0 ? (y / _lineHeight).floor() : 0;
    if (targetRows <= 0) return 0;
    var index = 0;
    var sum = 0;
    var bit = 1;
    while ((bit << 1) < _tree.length) {
      bit <<= 1;
    }
    for (; bit > 0; bit >>= 1) {
      final next = index + bit;
      if (next < _tree.length && sum + _tree[next] <= targetRows) {
        index = next;
        sum += _tree[next];
      }
    }
    return index.clamp(0, math.max(0, _rows.length - 1));
  }

  List<double> get lineTops => _WrapLineTopsView(this, _version);
}

class _WrapLineTopsView extends ListBase<double> {
  _WrapLineTopsView(this._metrics, this._version);

  final EditorWrapMetrics _metrics;
  final int _version;

  @override
  int get length => _metrics.lineCount;

  @override
  double operator [](int index) => _metrics.topOf(index);

  @override
  void operator []=(int index, double value) {
    throw UnsupportedError('Wrap line tops are read-only');
  }

  @override
  set length(int value) {
    throw UnsupportedError('Wrap line tops are read-only');
  }

  @override
  bool operator ==(Object other) =>
      other is _WrapLineTopsView &&
      identical(other._metrics, _metrics) &&
      other._version == _version;

  @override
  int get hashCode => Object.hash(identityHashCode(_metrics), _version);
}
