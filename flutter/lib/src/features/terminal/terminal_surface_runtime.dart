part of 'terminal_surface.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Terminal focus, blink timers, selection toolbar, polling, bell and resize handling.
extension _TerminalSurfaceRuntime on _TerminalSurfaceState {
  void _handleFocusChange() {
    final frame = _frame;
    if (frame != null && frame.focusReporting) {
      _controller.bridge.sendBytes(
        widget.sessionId,
        Uint8List.fromList(
          _focus.hasFocus ? const [0x1b, 0x5b, 0x49] : const [0x1b, 0x5b, 0x4f],
        ),
      );
    }
    if (!_focus.hasFocus) {
      _hideIme();
      return;
    }
    if (_hardwareIme) _showIme();
  }

  void _handleTerminalPulse() {
    if (mounted) _poll();
  }

  void _syncBlinkTimer(ProfileData profile) {
    if (!profile.cursorStyle.contains('blink')) {
      _blinkTimer?.cancel();
      _blinkTimer = null;
      return;
    }
    if (_blinkTimer != null) return;
    _scheduleBlink();
  }

  void _scheduleBlink() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final wait = 530 - (now % 530);
    _blinkTimer = Timer(Duration(milliseconds: wait + 8), () {
      _blinkTimer = null;
      if (!mounted) return;
      if (_profileSnapshot?.cursorStyle.contains('blink') != true) return;
      if (!_controller.taskSwitcherOpen) setState(() {});
      if (_selectionToolbarEntry != null) {
        _selectionToolbarEntry!.markNeedsBuild();
      }
      _scheduleBlink();
    });
  }

  void _scheduleRetry() {
    if (!mounted || _retryTimer != null) return;
    _retryTimer = Timer(const Duration(milliseconds: 60), () {
      _retryTimer = null;
      if (mounted) _poll();
    });
  }

  void _scheduleLabelClear() {
    _labelTimer?.cancel();
    _labelTimer = null;
    final now = DateTime.now();
    DateTime? earliest;
    for (final until in [_sizeLabelUntil, _zoomLabelUntil]) {
      if (until == null || !until.isAfter(now)) continue;
      if (earliest == null || until.isBefore(earliest)) earliest = until;
    }
    if (earliest == null) return;
    final wait = earliest.difference(now) + const Duration(milliseconds: 20);
    _labelTimer = Timer(wait, () {
      _labelTimer = null;
      if (!mounted) return;
      setState(() {});
      _scheduleLabelClear();
    });
  }

  void _removeSelectionToolbar() {
    final entry = _selectionToolbarEntry;
    _selectionToolbarEntry = null;
    if (entry != null && entry.mounted) {
      entry.remove();
    }
  }

  void _syncSelectionToolbar() {
    if (!_touchUi || !_showHandles || _selectionRange == null) {
      _removeSelectionToolbar();
      return;
    }
    final entry = _selectionToolbarEntry;
    if (entry != null) {
      if (entry.mounted) entry.markNeedsBuild();
      return;
    }
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final next = OverlayEntry(builder: _buildSelectionToolbar);
    _selectionToolbarEntry = next;
    overlay.insert(next);
  }

  TextSelectionToolbarAnchors? _selectionToolbarAnchors(
    TerminalFrame frame,
    ProfileData profile,
    (CellPos, CellPos) range,
  ) {
    final box = _surfaceKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final metrics = _CellMetrics.measure(profile, _zoom, _fontFamily);
    final startRow = range.$1.line - frame.viewportStart;
    final endRow = range.$2.line - frame.viewportStart;
    final firstRow = startRow.clamp(0, frame.rows - 1);
    final lastRow = endRow.clamp(0, frame.rows - 1);
    final startVisible = startRow >= 0 && startRow < frame.rows;
    final endVisible = endRow >= 0 && endRow < frame.rows;
    final startCol = startVisible
        ? frame.visualColForLogical(firstRow, range.$1.col)
        : 0;
    final endCol = endVisible
        ? frame.visualColForLogical(lastRow, range.$2.col)
        : frame.cols - 1;
    final left = (startCol * metrics.width).clamp(0.0, box.size.width);
    final right = ((endCol + 1) * metrics.width).clamp(0.0, box.size.width);
    final top = (firstRow * metrics.height).clamp(0.0, box.size.height);
    final bottom = ((lastRow + 1) * metrics.height).clamp(0.0, box.size.height);
    if (left >= right || top >= bottom) return null;
    final centerX = (left + right) / 2;
    return TextSelectionToolbarAnchors(
      primaryAnchor: box.localToGlobal(Offset(centerX, top)),
      secondaryAnchor: box.localToGlobal(Offset(centerX, bottom)),
    );
  }

  Widget _buildSelectionToolbar(BuildContext overlayContext) {
    if (!mounted || !_showHandles) return const SizedBox.shrink();
    final frame = _frame;
    final range = _selectionRange;
    if (frame == null || range == null) return const SizedBox.shrink();
    final controller = AppScope.of(overlayContext);
    final session = controller.sessionById(widget.sessionId);
    final profile = controller.profileById(session?.profileId);
    if (profile == null) return const SizedBox.shrink();
    final anchors = _selectionToolbarAnchors(frame, profile, range);
    if (anchors == null) return const SizedBox.shrink();
    final l10n = controller.l10n;
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: anchors,
      buttonItems: [
        ContextMenuButtonItem(
          label: l10n.t('copy'),
          onPressed: () {
            widget.onCopy?.call();
            _clearSelection();
          },
        ),
        ContextMenuButtonItem(
          label: l10n.t('paste'),
          onPressed: () {
            _removeSelectionToolbar();
            widget.onPaste?.call();
            _clearSelection();
          },
        ),
        ContextMenuButtonItem(
          label: l10n.t('select_all'),
          onPressed: () {
            _selectAll(frame, touch: true);
          },
        ),
        ContextMenuButtonItem(
          label: l10n.t('clear_selection'),
          onPressed: _clearSelection,
        ),
      ],
    );
  }

  TextInputConnection? _ensureImeConnection() {
    final existing = _imeConnection;
    if (existing != null && existing.attached) return existing;
    if (!mounted) return null;
    final viewId = View.maybeOf(context)?.viewId;
    if (viewId == null) return null;
    final connection = TextInput.attach(
      this,
      TextInputConfiguration(
        viewId: viewId,
        inputType: TextInputType.multiline,
        inputAction: TextInputAction.newline,
        autocorrect: false,
        enableSuggestions: false,
        enableInteractiveSelection: false,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
      ),
    );
    connection.setEditingState(TextEditingValue.empty);
    _imeConnection = connection;
    _input.resetImeState();
    _syncComposingPreview();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_imeConnection, connection)) {
        _updateImeWindowRect();
      }
    });
    return connection;
  }

  Offset? _imeCursorOffset(TerminalFrame frame, _CellMetrics metrics) {
    final row = frame.cursorRow;
    final col = frame.cursorCol;
    if (row < 0 || col < 0 || row >= frame.rows || col >= frame.cols) {
      return null;
    }
    return Offset(col * metrics.width, row * metrics.height);
  }

  Rect? _imeCursorLocalRect(RenderBox box) {
    final frame = _frame;
    final profile = _profile();
    if (frame == null || profile == null) return null;
    final metrics = _CellMetrics.measure(profile, _zoom, _fontFamily);
    final local = _imeCursorOffset(frame, metrics);
    if (local == null ||
        local.dx >= box.size.width ||
        local.dy >= box.size.height) {
      return null;
    }
    return Rect.fromLTWH(local.dx, local.dy, metrics.width, metrics.height);
  }

  Rect? _imePreviewLocalRect(RenderBox surfaceBox) {
    if (_composingPreview.value.isEmpty) return null;
    final previewBox =
        _imePreviewKey.currentContext?.findRenderObject() as RenderBox?;
    if (previewBox == null || !previewBox.hasSize || previewBox.size.isEmpty) {
      return null;
    }
    final topLeft = surfaceBox.globalToLocal(
      previewBox.localToGlobal(Offset.zero),
    );
    return topLeft & previewBox.size;
  }

  Rect _imeWindowAnchorRect(RenderBox box) {
    final preview = _imePreviewLocalRect(box);
    final cursor = _imeCursorLocalRect(box);
    if (_input.platform.isLinux && preview != null) {
      // GTK opens the candidate below the reported cursor point. Anchor it at
      // the preview's bottom edge in both layouts so the candidate always sits
      // between the preview and the terminal cursor instead of below the
      // cursor (bottom layout) or over the preview (top layout).
      return Rect.fromLTWH(preview.left, preview.bottom, 0, 0);
    }
    if (preview != null &&
        cursor != null &&
        preview.top >= cursor.bottom - 0.5) {
      // Top-of-terminal layout: cursor -> preview -> IME candidate. Anchor
      // the candidate beyond the preview's outer edge.
      return preview;
    }
    if (cursor != null) return cursor;
    if (preview != null) return preview;
    return Rect.fromCenter(
      center: box.size.center(Offset.zero),
      width: 64,
      height: 24,
    );
  }

  void _updateImeWindowRect({bool force = false}) {
    final connection = _imeConnection;
    if (connection == null || !connection.attached) return;
    final box = _surfaceKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    // Embedders map the composing/caret rect from client-local coordinates to
    // view coordinates with this matrix. Without it, Linux/Windows treat the
    // matrix as zero and pin the system IME window to the top-left corner.
    connection.setEditableSizeAndTransform(box.size, box.getTransformTo(null));
    final rect = _imeWindowAnchorRect(box);
    if (force) {
      // TextInputConnection caches the last rect. Linux ignores cursor rect
      // updates until preedit-start, so the pre-composition rect never reached
      // the input method. Send a temporary different rect to bypass the cache
      // and force the real rect to be delivered while composing.
      const reset = Rect.fromLTWH(0, 0, 0, 0);
      connection.setComposingRect(reset);
      if (_input.platform.isMacOS) connection.setCaretRect(reset);
    }
    connection.setComposingRect(rect);
    if (_input.platform.isMacOS) connection.setCaretRect(rect);
  }

  void _scheduleImeWindowRectUpdate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateImeWindowRect();
    });
  }

  ProfileData? _profile() {
    final session = _controller.sessionById(widget.sessionId);
    return _controller.profileById(session?.profileId);
  }

  void _poll({bool force = false}) {
    if (!mounted) return;
    if (_controller.taskSwitcherOpen && !force) return;
    if (_polling) {
      _pollPending = true;
      _pollPendingForce = _pollPendingForce || force;
      return;
    }
    final controllerRevision =
        _controller.terminalRevisions[widget.sessionId] ?? 0;
    final revisionChanged = controllerRevision != _lastControllerRevision;
    if (!force && _frame != null && !revisionChanged) return;
    unawaited(_pollAsync(force: force, controllerRevision: controllerRevision));
  }

  Future<void> _pollAsync({
    required bool force,
    required int controllerRevision,
  }) async {
    _polling = true;
    TerminalFrame? frame;
    try {
      frame = await _controller.bridge.terminalFrameAsync(widget.sessionId);
    } catch (_) {
      frame = null;
    } finally {
      _polling = false;
    }
    if (!mounted) return;
    if (frame == null) {
      _scheduleRetry();
    } else {
      _applyFetchedFrame(
        frame,
        force: force,
        controllerRevision: controllerRevision,
      );
    }
    if (_pollPending) {
      final nextForce = _pollPendingForce;
      _pollPending = false;
      _pollPendingForce = false;
      _poll(force: nextForce);
    }
  }

  void _applyFetchedFrame(
    TerminalFrame frame, {
    required bool force,
    required int controllerRevision,
  }) {
    _applyClipboard(frame);
    _applyNotification(frame);
    _retryTimer?.cancel();
    _retryTimer = null;
    final profile = _profile();
    if (profile != null &&
        _lastBellSeq != null &&
        frame.bellSeq != _lastBellSeq) {
      _ringBell(profile);
    }
    _lastBellSeq = frame.bellSeq;
    _lastControllerRevision = controllerRevision;

    final frameChanged = frame.revision != _lastRevision;
    if (frameChanged || force) {
      setState(() {
        if (frameChanged) {
          _lastRevision = frame.revision;
          _frame = frame;
          if (_frame!.rows != _lastRows || _frame!.cols != _lastCols) {
            _lastRows = _frame!.rows;
            _lastCols = _frame!.cols;
          }
        }
      });
      if (_selectionToolbarEntry != null) {
        _selectionToolbarEntry!.markNeedsBuild();
      }
      if (_imeConnection?.attached == true) {
        _updateImeWindowRect();
        _scheduleImeWindowRectUpdate();
      }
    }
    _syncTerminalImages(frame);
  }

  void _syncTerminalImages(TerminalFrame frame) {
    final ids = frame.images.map((image) => image.imageId).toSet();
    final removed = <int>{
      ..._terminalImages.keys,
      ..._terminalImageReservations.keys,
      ..._terminalImageDecodeTokens.keys,
      ..._terminalImagePixels.keys,
    }.where((id) => !ids.contains(id)).toList(growable: false);
    if (removed.isNotEmpty) {
      for (final id in removed) {
        final reservation = _terminalImageReservations.remove(id);
        if (reservation != null) {
          TerminalImagePixelBudget.release(reservation.$2);
        }
        _loadingImages.remove(id);
        _terminalImageDecodeTokens.remove(id);
        _terminalImageWidths.remove(id);
        _terminalImageRetries.remove(id);
      }
      setState(() {
        for (final id in removed) {
          _terminalImages.remove(id)?.dispose();
          final pixels = _terminalImagePixels.remove(id);
          if (pixels != null) TerminalImagePixelBudget.release(pixels);
        }
      });
    }
    _loadingImages.removeWhere((id) => !ids.contains(id));
    _terminalImageWidths.removeWhere((id, _) => !ids.contains(id));
    _terminalImageRetries.removeWhere((id, _) => !ids.contains(id));
    if (ids.isEmpty &&
        _loadingImages.isEmpty &&
        _terminalImageWidths.isEmpty &&
        _terminalImageRetries.isEmpty &&
        _terminalImages.isEmpty &&
        _terminalImagePixels.isEmpty &&
        _terminalImageReservations.isEmpty &&
        _terminalImageDecodeTokens.isEmpty) {
      return;
    }
    final profile = _profile();
    final metrics = profile == null
        ? null
        : _CellMetrics.measure(profile, _zoom, _fontFamily);
    final desiredWidths = <int, int>{};
    for (final image in frame.images) {
      final width = metrics == null
          ? 512
          : (image.cols * metrics.width).round().clamp(1, 2048);
      final previous = desiredWidths[image.imageId] ?? 0;
      if (width > previous) desiredWidths[image.imageId] = width;
    }
    for (final entry in desiredWidths.entries) {
      final id = entry.key;
      final targetWidth = entry.value;
      if (_loadingImages.contains(id)) continue;
      final loadedWidth = _terminalImageWidths[id];
      if (loadedWidth != null && loadedWidth >= targetWidth) continue;
      _loadingImages.add(id);
      unawaited(_decodeTerminalImage(id, targetWidth));
    }
  }

  static (int, int)? _pngDimensions(Uint8List bytes) {
    if (bytes.length < 24 ||
        bytes[0] != 0x89 ||
        bytes[1] != 0x50 ||
        bytes[2] != 0x4e ||
        bytes[3] != 0x47 ||
        bytes[12] != 0x49 ||
        bytes[13] != 0x48 ||
        bytes[14] != 0x44 ||
        bytes[15] != 0x52) {
      return null;
    }
    final data = ByteData.sublistView(bytes);
    final width = data.getUint32(16, Endian.big);
    final height = data.getUint32(20, Endian.big);
    if (width == 0 || height == 0) return null;
    return (width, height);
  }

  Future<void> _decodeTerminalImage(int imageId, int targetWidth) async {
    final sessionId = widget.sessionId;
    final token = ++_terminalImageDecodeSeq;
    _terminalImageDecodeTokens[imageId] = token;
    ui.Image? decoded;
    ui.Codec? codec;
    var reservedPixels = 0;
    var servedWidth = targetWidth;
    bool ownsReservation() {
      return mounted &&
          widget.sessionId == sessionId &&
          _terminalImageReservations[imageId]?.$1 == token;
    }

    void clearLoading() {
      if (_terminalImageDecodeTokens[imageId] == token) {
        _terminalImageDecodeTokens.remove(imageId);
        _loadingImages.remove(imageId);
      }
    }

    void abandonReservation() {
      final current = _terminalImageReservations[imageId];
      if (current != null && current.$1 == token) {
        _terminalImageReservations.remove(imageId);
        TerminalImagePixelBudget.release(current.$2);
      }
      reservedPixels = 0;
      clearLoading();
    }

    try {
      final bytes = await _controller.bridge.terminalImageAsync(
        sessionId,
        imageId,
      );
      if (!mounted || widget.sessionId != sessionId) {
        if (_terminalImageDecodeTokens[imageId] == token) {
          _terminalImageDecodeTokens.remove(imageId);
          _loadingImages.remove(imageId);
        }
        return;
      }
      if (bytes == null || bytes.isEmpty) {
        clearLoading();
        _scheduleImageRetry(imageId);
        return;
      }
      final dimensions = _pngDimensions(bytes);
      if (dimensions == null) {
        clearLoading();
        _scheduleImageRetry(imageId);
        return;
      }
      final (sourceWidth, sourceHeight) = dimensions;
      var candidateWidth = math.min(targetWidth, sourceWidth);
      int pixelsFor(int width) {
        final scaledHeight = math.max(
          1,
          (sourceHeight * (width / sourceWidth)).round(),
        );
        return width * scaledHeight;
      }

      // Shrink the decode target until the global decoded-pixel budget fits.
      while (candidateWidth > 16 &&
          pixelsFor(candidateWidth) > TerminalImagePixelBudget.maxPixels) {
        candidateWidth = math.max(16, candidateWidth ~/ 2);
      }
      var estimatedPixels = pixelsFor(candidateWidth);
      while (!TerminalImagePixelBudget.tryReserve(estimatedPixels)) {
        if (candidateWidth <= 16) {
          clearLoading();
          _scheduleImageRetry(imageId);
          return;
        }
        candidateWidth = math.max(16, candidateWidth ~/ 2);
        estimatedPixels = pixelsFor(candidateWidth);
      }
      reservedPixels = estimatedPixels;
      _terminalImageReservations[imageId] = (token, reservedPixels);
      servedWidth = candidateWidth >= math.min(targetWidth, sourceWidth)
          ? targetWidth
          : candidateWidth;
      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: candidateWidth,
      );
      final frame = await codec.getNextFrame();
      decoded = frame.image;
      if (!ownsReservation()) {
        throw StateError('stale image decode');
      }
      final actualWidth = frame.image.width;
      final actualHeight = frame.image.height;
      final actualPixels = math.max(1, actualWidth * actualHeight);
      if (actualPixels > reservedPixels) {
        final extra = actualPixels - reservedPixels;
        if (!TerminalImagePixelBudget.tryReserve(extra)) {
          throw StateError('image pixel budget exceeded');
        }
        reservedPixels = actualPixels;
        _terminalImageReservations[imageId] = (token, reservedPixels);
      } else if (actualPixels < reservedPixels) {
        TerminalImagePixelBudget.release(reservedPixels - actualPixels);
        reservedPixels = actualPixels;
        _terminalImageReservations[imageId] = (token, reservedPixels);
      }
    } catch (_) {
      decoded?.dispose();
      decoded = null;
    } finally {
      codec?.dispose();
    }
    final sameSession = mounted && widget.sessionId == sessionId;
    if (!sameSession) {
      decoded?.dispose();
      abandonReservation();
      return;
    }
    final owned = _terminalImageReservations[imageId]?.$1 == token;
    final stillPresent =
        _frame?.images.any((image) => image.imageId == imageId) ?? false;
    if (!owned || !stillPresent || decoded == null) {
      decoded?.dispose();
      abandonReservation();
      if (stillPresent) _scheduleImageRetry(imageId);
      return;
    }
    clearLoading();
    _terminalImageRetries.remove(imageId);
    setState(() {
      _terminalImageReservations.remove(imageId);
      final previousPixels = _terminalImagePixels.remove(imageId);
      if (previousPixels != null) {
        TerminalImagePixelBudget.release(previousPixels);
      }
      _terminalImages[imageId]?.dispose();
      _terminalImages[imageId] = decoded!;
      _terminalImagePixels[imageId] = reservedPixels;
      _terminalImageWidths[imageId] = servedWidth;
    });
  }

  void _scheduleImageRetry(int imageId) {
    final stillPresent =
        _frame?.images.any((image) => image.imageId == imageId) ?? false;
    if (!stillPresent) return;
    final attempts = (_terminalImageRetries[imageId] ?? 0) + 1;
    _terminalImageRetries[imageId] = attempts;
    if (attempts <= 2) {
      Future<void>.delayed(const Duration(milliseconds: 350), () {
        if (!mounted) return;
        final frame = _frame;
        if (frame != null) _syncTerminalImages(frame);
      });
    }
  }

  void _applyNotification(TerminalFrame frame) {
    if (_lastNotificationSeq == null) {
      _lastNotificationSeq = frame.notificationSeq;
      return;
    }
    if (frame.notificationSeq == _lastNotificationSeq) return;
    _lastNotificationSeq = frame.notificationSeq;
    final title = frame.notificationTitle.trim();
    final body = frame.notificationBody.trim();
    final message = title.isEmpty
        ? body
        : body.isEmpty
        ? title
        : '$title: $body';
    if (message.isNotEmpty && mounted) {
      showAppToast(context, message, kind: AppToastKind.info);
    }
  }

  void _ringBell(ProfileData profile) {
    final mode = profile.bell;
    final visual = mode == 'visual' || mode == 'both';
    final audible = mode == 'audible' || mode == 'both';
    if (audible) {
      SystemSound.play(SystemSoundType.alert).catchError((_) {});
    }
    if (visual) {
      _bellTimer?.cancel();
      setState(() => _bellFlash = true);
      _bellTimer = Timer(const Duration(milliseconds: 110), () {
        if (mounted) setState(() => _bellFlash = false);
      });
    }
  }

  void _applyResize(int rows, int cols) {
    if (rows == _lastRows && cols == _lastCols) return;
    _lastRows = rows;
    _lastCols = cols;
    final now = DateTime.now();
    _sizeLabel = '$cols×$rows';
    _sizeLabelUntil = now.add(const Duration(milliseconds: 900));
    _scheduleLabelClear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateImeWindowRect();
    });
    unawaited(_applyResizeAsync(rows, cols));
  }

  Future<void> _applyResizeAsync(int rows, int cols) async {
    try {
      await _controller.bridge.resize(widget.sessionId, rows, cols);
    } catch (_) {}
    if (!mounted) return;
    _poll(force: true);
  }
}
