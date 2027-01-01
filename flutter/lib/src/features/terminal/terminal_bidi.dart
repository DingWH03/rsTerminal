import 'dart:math' as math;

import '../../rust/api/types.dart';

/// Visual/logical coordinate helpers backed by Rust's per-row BiDi layout.
///
/// Rows without RTL text have no [TerminalBidiRowData] and keep the direct
/// logical==visual column mapping. Logical selection/copy semantics stay in
/// Rust; these helpers only translate pointer/highlight coordinates.
extension TerminalFrameBidiAccess on TerminalFrame {
  TerminalBidiRowData? bidiRowAt(int visualRow) {
    if (bidiRows.isEmpty) return null;
    for (final row in bidiRows) {
      if (row.row == visualRow) return row;
    }
    return null;
  }

  int logicalColForVisual(int visualRow, int visualCol) {
    final maxCol = math.max(0, cols - 1);
    final clamped = visualCol.clamp(0, maxCol).toInt();
    final layout = bidiRowAt(visualRow);
    if (layout == null) return clamped;
    if (clamped < layout.visualToLogical.length) {
      return layout.visualToLogical[clamped].clamp(0, maxCol).toInt();
    }
    return clamped;
  }

  int visualColForLogical(int visualRow, int logicalCol) {
    final maxCol = math.max(0, cols - 1);
    final clamped = logicalCol.clamp(0, maxCol).toInt();
    final layout = bidiRowAt(visualRow);
    if (layout == null) return clamped;
    if (clamped < layout.logicalToVisual.length) {
      return layout.logicalToVisual[clamped].clamp(0, maxCol).toInt();
    }
    return clamped;
  }

  /// Map a logical column range [from, to] on one visual row into one or more
  /// contiguous visual column ranges. Returns inclusive `(start, end)` pairs.
  List<(int, int)> visualSpansForLogicalRange(int visualRow, int from, int to) {
    final maxCol = math.max(0, cols - 1);
    var start = from.clamp(0, maxCol).toInt();
    var end = to.clamp(0, maxCol).toInt();
    if (end < start) {
      final tmp = start;
      start = end;
      end = tmp;
    }
    final layout = bidiRowAt(visualRow);
    if (layout == null || layout.visualToLogical.isEmpty) {
      return [(start, end)];
    }
    final spans = <(int, int)>[];
    int? runStart;
    var runEnd = -1;
    for (var v = 0; v < cols; v++) {
      final logical = v < layout.visualToLogical.length
          ? layout.visualToLogical[v]
          : v;
      final selected = logical >= start && logical <= end;
      if (selected) {
        runStart ??= v;
        runEnd = v;
      } else if (runStart != null) {
        spans.add((runStart, runEnd));
        runStart = null;
      }
    }
    if (runStart != null) spans.add((runStart, runEnd));
    return spans;
  }

  /// Map a logical column range into visual spans; unlike selection this uses
  /// an exclusive upper bound (used by search/link lengths).
  List<(int, int)> visualSpansForLogicalSpan(
    int visualRow,
    int startCol,
    int length,
  ) {
    if (length <= 0) return const [];
    return visualSpansForLogicalRange(
      visualRow,
      startCol,
      startCol + length - 1,
    );
  }
}
