part of 'text_editor_dialog.dart';

// ignore_for_file: invalid_use_of_protected_member

/// Backend syntax-highlight synchronization and display application.
///
/// Rust tokenizes each page on a worker thread; Flutter only keeps an
/// accumulated span cache for the current page and asks for visible ranges.
extension _TextEditorHighlight on _TextEditorDocumentState {
  void _scheduleHighlightRequest({
    Duration delay = const Duration(milliseconds: 30),
  }) {
    if (!mounted) return;
    _highlightRequestTimer?.cancel();
    _highlightRequestTimer = Timer(delay, () {
      _highlightRequestTimer = null;
      if (mounted) unawaited(_requestHighlight());
    });
  }

  void _scheduleHighlightPoll() {
    if (!mounted || _highlightPollTimer != null) return;
    final delayMs = math.min(120 * (1 << math.min(_highlightPollFailures, 3)), 1000);
    _highlightPollTimer = Timer(Duration(milliseconds: delayMs), () {
      _highlightPollTimer = null;
      if (mounted && !_highlightComplete) unawaited(_requestHighlight());
    });
  }

  void _resetHighlightState() {
    _highlightEpoch++;
    _highlightRequestTimer?.cancel();
    _highlightRequestTimer = null;
    _highlightPollTimer?.cancel();
    _highlightPollTimer = null;
    _highlightSyncTimer?.cancel();
    _highlightSyncTimer = null;
    _searchHighlightSyncTimer?.cancel();
    _searchHighlightSyncTimer = null;
    _highlightRequestQueued = false;
    _highlightPollFailures = 0;
    _highlightSpans = const [];
    _highlightRevision = null;
    _highlightComplete = false;
    _highlightTruncated = false;
    _searchHighlightRequest++;
    _searchHighlightBaseKey = null;
    _searchHighlightTextRef = null;
    _searchHighlightRequestedKey = null;
    _searchHighlightRequestedTextRef = null;
    _searchHighlightRanges = const [];
    _controller.setSearchHighlights(
      ranges: const [],
      current: null,
      highlightColor: Colors.transparent,
      currentColor: Colors.transparent,
    );
    _applySyntaxTokensToController();
  }

  void _scheduleHighlightPageSync() {
    if (!mounted) return;
    _highlightSyncTimer?.cancel();
    _highlightSyncTimer = Timer(const Duration(milliseconds: 160), () {
      _highlightSyncTimer = null;
      if (mounted) unawaited(_syncPageForHighlight());
    });
  }

  Future<void> _syncPageForHighlight() async {
    if (!mounted || _loadingPage) return;
    final ok = await _flushPageEdits();
    if (!mounted || !ok) return;
    _scheduleHighlightRequest(delay: Duration.zero);
  }

  Future<void> _requestHighlight() async {
    if (!mounted || _loadingPage) return;
    if (_highlightRequestInFlight) {
      _highlightRequestQueued = true;
      return;
    }
    final pageIndex = _pageIndex;
    final epoch = _highlightEpoch;
    // Reserve the request slot before awaiting page sync so two callers cannot
    // both pass the check and race their responses into the same span cache.
    _highlightRequestInFlight = true;
    try {
      if (!await _flushPageEdits()) return;
      if (!mounted || epoch != _highlightEpoch || pageIndex != _pageIndex) {
        return;
      }
      final fullLength = _fullTextLength;
      if (fullLength == 0) {
        final truncatedChanged = _highlightTruncated;
        _highlightTruncated = false;
        _highlightPollFailures = 0;
        if (_highlightSpans.isNotEmpty) {
          _highlightSpans = const [];
          _applySyntaxTokensToController();
        }
        _highlightComplete = true;
        if (truncatedChanged && mounted) setState(() {});
        return;
      }
      final int start;
      final int end;
      if (_virtualMode) {
        start = _windowStartOffset;
        end = start + _controller.text.length;
      } else {
        start = 0;
        end = fullLength;
      }
      if (end <= start) return;
      final res = await AppScope.of(context).bridge.filesTextHighlight(
        widget.sessionId,
        _data.editId,
        pageIndex,
        start,
        end,
      );
      if (!mounted || epoch != _highlightEpoch || pageIndex != _pageIndex) {
        return;
      }
      if (res.error != null) {
        _highlightPollFailures++;
        if (_highlightPollFailures <= 5) _scheduleHighlightPoll();
        return;
      }
      if (_highlightRevision != null && res.revision < _highlightRevision!) {
        return;
      }
      _highlightPollFailures = 0;
      _highlightRevision = res.revision;
      _highlightComplete = res.complete;
      final truncatedChanged = _highlightTruncated != res.truncated;
      _highlightTruncated = res.truncated;
      _replaceHighlightRange(start, end, res.spans);
      _applySyntaxTokensToController();
      if (truncatedChanged && mounted) setState(() {});
      if (!res.complete) _scheduleHighlightPoll();
    } catch (_) {
      // Transient transport failures retry with bounded backoff, then wait for
      // the next edit/scroll to trigger another attempt.
      _highlightPollFailures++;
      if (_highlightPollFailures <= 5) _scheduleHighlightPoll();
    } finally {
      _highlightRequestInFlight = false;
      if (_highlightRequestQueued && mounted) {
        _highlightRequestQueued = false;
        _scheduleHighlightRequest(delay: Duration.zero);
      }
    }
  }

  int _firstSpanEndingAfter(int offset) {
    var lo = 0;
    var hi = _highlightSpans.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_highlightSpans[mid].end <= offset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  int _firstSpanStartingAtOrAfter(int offset, int from) {
    var lo = from;
    var hi = _highlightSpans.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_highlightSpans[mid].start < offset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  bool _sameSpanRange(
    List<TextHighlightSpanData> a,
    int start,
    List<TextHighlightSpanData> b,
  ) {
    for (var i = 0; i < b.length; i++) {
      final left = a[start + i];
      final right = b[i];
      if (left.start != right.start ||
          left.end != right.end ||
          left.kind != right.kind) {
        return false;
      }
    }
    return true;
  }

  void _replaceHighlightRange(
    int start,
    int end,
    List<TextHighlightSpanData> incoming,
  ) {
    final first = _firstSpanEndingAfter(start);
    final last = _firstSpanStartingAtOrAfter(end, first);
    if (last - first == incoming.length &&
        _sameSpanRange(_highlightSpans, first, incoming)) {
      return;
    }
    final next = <TextHighlightSpanData>[];
    next.addAll(_highlightSpans.take(first));
    next.addAll(incoming);
    next.addAll(_highlightSpans.skip(last));
    _highlightSpans = next;
  }

  /// Shift cached spans after a local edit, dropping only the edited range;
  /// untouched highlighted regions stay visible until the backend updates.
  void _applyLocalEditToHighlightSpans(
    int editStart,
    int oldEditEnd,
    int insertedLength,
  ) {
    if (_highlightSpans.isEmpty) return;
    final delta = insertedLength - (oldEditEnd - editStart);
    final next = <TextHighlightSpanData>[];
    for (final span in _highlightSpans) {
      if (span.end <= editStart) {
        next.add(span);
      } else if (span.start >= oldEditEnd) {
        final start = span.start + delta;
        final end = span.end + delta;
        if (start >= 0 && end > start) {
          next.add(
            TextHighlightSpanData(start: start, end: end, kind: span.kind),
          );
        }
      }
      // Spans overlapping the edited range are dropped until the backend
      // returns fresh tokens for that range.
    }
    _highlightSpans = next;
    _applySyntaxTokensToController();
  }

  void _applySyntaxTokensToController() {
    final text = _controller.text;
    final windowStart = _virtualMode ? _windowStartOffset : 0;
    final windowEnd = windowStart + text.length;
    final tokens = <SyntaxToken>[];
    var index = _firstSpanEndingAfter(windowStart);
    while (index < _highlightSpans.length) {
      final span = _highlightSpans[index++];
      if (span.start >= windowEnd) break;
      final kind = syntaxTokenKindFromName(span.kind);
      if (kind == null) continue;
      final start = math.max(span.start, windowStart) - windowStart;
      final end = math.min(span.end, windowEnd) - windowStart;
      if (end > start) tokens.add(SyntaxToken(start, end, kind));
    }
    final previousSuppress = _suppressTextSync;
    _suppressTextSync = true;
    _controller.setSyntaxTokens(tokens);
    _suppressTextSync = previousSuppress;
  }
}
