part of 'terminal_surface.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Pointer, keyboard, selection and zoom gesture handlers.
extension _TerminalSurfaceGestures on _TerminalSurfaceState {
  Widget _handle({
    required Key key,
    required Key knobKey,
    required double left,
    required double top,
    required ValueChanged<Offset> onDrag,
  }) {
    return Positioned(
      left: left,
      top: top,
      width: _kTerminalSelectionHandleHitSize,
      height: _kTerminalSelectionHandleHitSize,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => _hideIme(),
        onPanUpdate: (details) => onDrag(details.globalPosition),
        onPanEnd: (_) => _updateSelectionText(),
        child: Center(
          child: Container(
            key: knobKey,
            width: _kTerminalSelectionHandleKnobSize,
            height: _kTerminalSelectionHandleKnobSize,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2),
              boxShadow: const [
                BoxShadow(color: Colors.black26, blurRadius: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _dragHandle(
    Offset global,
    TerminalFrame f,
    _CellMetrics metrics, {
    required bool isStart,
  }) {
    final box = _surfaceKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final local = box.globalToLocal(global);
    final cell = _cellAt(local, f, metrics);
    if (cell == null) return;
    setState(() {
      if (isStart) {
        _anchor = cell;
      } else {
        _cursor = cell;
      }
    });
    _updateSelectionText();
    _syncSelectionToolbar();
  }

  (CellPos, CellPos)? get _selectionRange {
    final a = _anchor;
    final b = _cursor;
    if (a == null || b == null) return null;
    if (a.line < b.line || (a.line == b.line && a.col <= b.col)) {
      return (a, b);
    }
    return (b, a);
  }

  CellPos? _cellAt(
    Offset pos,
    TerminalFrame f,
    _CellMetrics metrics, {
    bool rawVisual = false,
  }) {
    if (metrics.width <= 0 || metrics.height <= 0) return null;
    final visualCol = (pos.dx / metrics.width).floor().clamp(0, f.cols - 1);
    final row = (pos.dy / metrics.height).floor().clamp(0, f.rows - 1);
    final col = rawVisual ? visualCol : f.logicalColForVisual(row, visualCol);
    return CellPos(f.viewportStart + row, col);
  }

  bool get _shiftDown => HardwareKeyboard.instance.isShiftPressed;

  bool _capturesMouse(TerminalFrame f) => f.mouseReporting && !_shiftDown;

  void _sendMouseAt(
    TerminalFrame f,
    int baseButton,
    Offset localPos, {
    bool release = false,
    bool motion = false,
  }) {
    final metrics = _lastMetrics;
    final profile = _profile();
    if (metrics == null && profile == null) return;
    final cell = _cellAt(
      localPos,
      f,
      metrics ?? _CellMetrics.measure(profile!, _zoom, _fontFamily),
      rawVisual: true,
    );
    if (cell == null) return;
    _lastMouseLocal = localPos;
    _controller.bridge.sendMouse(
      widget.sessionId,
      _mouseButton(baseButton),
      cell.col,
      cell.line - f.viewportStart,
      release,
      motion,
      localPos.dx.round(),
      localPos.dy.round(),
    );
  }

  void _onPointerDown(PointerDownEvent event, TerminalFrame f) {
    if (!_capturesMouse(f)) return;
    if ((event.buttons & kSecondaryMouseButton) != 0) {
      _rightMouseDown = true;
      _sendMouseAt(f, 2, event.localPosition);
    } else if ((event.buttons & kMiddleMouseButton) != 0) {
      _middleMouseDown = true;
      _sendMouseAt(f, 1, event.localPosition);
    }
  }

  void _onPointerUp(PointerUpEvent event, TerminalFrame f) {
    if (_rightMouseDown) {
      _rightMouseDown = false;
      _sendMouseAt(f, 2, event.localPosition, release: true);
    }
    if (_middleMouseDown) {
      _middleMouseDown = false;
      _sendMouseAt(f, 1, event.localPosition, release: true);
    }
  }

  void _onPointerCancel(TerminalFrame f) {
    if (_rightMouseDown) {
      _rightMouseDown = false;
      _sendMouseAt(f, 2, _lastMouseLocal, release: true);
    }
    if (_middleMouseDown) {
      _middleMouseDown = false;
      _sendMouseAt(f, 1, _lastMouseLocal, release: true);
    }
    if (_mouseDown) {
      _mouseDown = false;
      _sendMouseAt(f, 0, _lastMouseLocal, release: true);
    }
  }

  void _onPointerHover(PointerHoverEvent event, TerminalFrame f) {
    if (!f.mouseReportMotion || !_capturesMouse(f)) return;
    final metrics = _lastMetrics;
    if (metrics == null) return;
    final cell = _cellAt(event.localPosition, f, metrics, rawVisual: true);
    if (cell == null || cell == _lastHoverCell) return;
    _lastHoverCell = cell;
    _sendMouseAt(f, 3, event.localPosition, motion: true);
  }

  void _onPointerExit() {
    _lastHoverCell = null;
  }

  void _scrollTerminal(
    TerminalFrame f,
    int direction, {
    int steps = 1,
    int? col,
    int? row,
    int? pixelX,
    int? pixelY,
  }) {
    if (steps <= 0 || direction == 0) return;
    if (f.mouseReporting && !_shiftDown) {
      final button = direction > 0 ? 64 : 65; // wheel up / wheel down
      final c = (col ?? 0).clamp(0, math.max(0, f.cols - 1)).toInt();
      final r = (row ?? 0).clamp(0, math.max(0, f.rows - 1)).toInt();
      for (var i = 0; i < steps; i++) {
        // Send real cell coordinates: TUIs such as opencode use the pointer
        // position to decide which pane receives the wheel event.
        _controller.bridge.sendMouse(
          widget.sessionId,
          _mouseButton(button),
          c,
          r,
          false,
          false,
          pixelX ?? (c + 1) * 8,
          pixelY ?? (r + 1) * 16,
        );
      }
    } else if (f.alternateScreen) {
      // Positive direction = wheel up. Alternate-screen TUIs read cursor
      // up/down keys; sending them in reverse made Vim move the cursor the
      // wrong way.
      final seq = direction > 0
          ? [0x1b, 0x5b, 0x41] // up
          : [0x1b, 0x5b, 0x42]; // down
      final bytes = Uint8List.fromList(seq);
      for (var i = 0; i < steps; i++) {
        _controller.bridge.sendBytes(widget.sessionId, bytes);
      }
    } else {
      final current = _frame ?? f;
      final next = (current.scrollOffset + direction * steps).clamp(
        0,
        current.maxScrollOffset,
      );
      _controller.bridge.scroll(widget.sessionId, next);
    }
    _poll(force: true);
  }

  void _onWheel(
    PointerScrollEvent event,
    TerminalFrame f,
    _CellMetrics metrics,
  ) {
    final delta = event.scrollDelta.dy;
    if (delta == 0) return;
    final col = metrics.width > 0
        ? (event.localPosition.dx / metrics.width).floor()
        : 0;
    final row = metrics.height > 0
        ? (event.localPosition.dy / metrics.height).floor()
        : 0;
    _scrollTerminal(
      f,
      delta > 0 ? -1 : 1,
      steps: 3,
      col: col,
      row: row,
      pixelX: event.localPosition.dx.round(),
      pixelY: event.localPosition.dy.round(),
    );
  }

  void _handleTouchScroll(double dy, TerminalFrame f, _CellMetrics metrics) {
    if (!_touchScrolling || dy == 0 || metrics.height <= 0) return;
    _touchScrollAccumulator += dy / metrics.height;
    final steps = _touchScrollAccumulator.truncate();
    if (steps == 0) return;
    _touchScrollAccumulator -= steps;
    // Finger drag down reveals earlier scrollback (logical wheel-up).
    _scrollTerminal(f, steps > 0 ? 1 : -1, steps: steps.abs());
  }

  int _mouseButton(int base) {
    final keyboard = HardwareKeyboard.instance;
    var b = base;
    if (keyboard.isShiftPressed) b |= 4;
    if (keyboard.isAltPressed) b |= 8;
    if (keyboard.isControlPressed) b |= 16;
    return b;
  }

  void _setZoom(double next) {
    setState(() {
      _zoom = next.clamp(
        _TerminalSurfaceState._minZoom,
        _TerminalSurfaceState._maxZoom,
      );
      _zoomLabelUntil = DateTime.now().add(const Duration(milliseconds: 900));
    });
    _scheduleLabelClear();
    _scheduleImeWindowRectUpdate();
  }

  /// Workspace-scoped shortcuts. The central registry consumes mapped chords;
  /// everything else returns false and is encoded for the terminal.
  bool _handleWorkspaceShortcut(KeyEvent event, TerminalFrame f) {
    return AppShortcutRegistry.instance.handle(event, ShortcutScope.terminal, (
      action,
    ) {
      switch (action) {
        case 'terminal.copy':
          widget.onCopy?.call();
          return true;
        case 'terminal.paste':
          widget.onPaste?.call();
          return true;
        case 'terminal.selectAll':
          _selectAll(f);
          return true;
        case 'terminal.find':
          widget.onFind?.call();
          return true;
        case 'terminal.findNext':
          if (!_controller.terminalSearchVisible) return false;
          widget.onFindNext?.call();
          return true;
        case 'terminal.findPrev':
          if (!_controller.terminalSearchVisible) return false;
          widget.onFindPrev?.call();
          return true;
        case 'terminal.scrollPageUp':
          _scrollTerminal(
            f,
            1,
            steps: math.max(1, f.rows > 1 ? f.rows - 1 : 1),
          );
          return true;
        case 'terminal.scrollPageDown':
          _scrollTerminal(
            f,
            -1,
            steps: math.max(1, f.rows > 1 ? f.rows - 1 : 1),
          );
          return true;
        case 'terminal.zoomIn':
          _setZoom(_zoom * 1.1);
          return true;
        case 'terminal.zoomOut':
          _setZoom(_zoom / 1.1);
          return true;
        case 'terminal.zoomReset':
          _setZoom(1.0);
          return true;
        default:
          return false;
      }
    });
  }

  void _sendVirtualSpecialKey(
    LogicalKeyboardKey key,
    TerminalModifiers modifiers,
  ) {
    final frame = _frame;
    final decision = _input.handleVirtualSpecialKey(
      key,
      modifiers: modifiers,
      appCursorKeys: frame?.appCursorKeys ?? false,
      imeAttached: _imeConnection?.attached == true,
      appKeypad: frame?.appKeypad ?? false,
      kittyKeyboard: frame?.kittyKeyboard ?? 0,
    );
    if (decision.bytes != null) {
      _controller.bridge.sendBytes(widget.sessionId, decision.bytes!);
      _scrollToLiveIfNeeded();
    }
    if (decision.resetIme) _resetImeState();
    _focus.requestFocus();
  }

  void _sendVirtualText(String text, TerminalModifiers modifiers) {
    final change = _input.handleVirtualText(
      text,
      modifiers: modifiers,
      imeAttached: _imeConnection?.attached == true,
    );
    if (change.bytes != null) {
      _controller.bridge.sendBytes(widget.sessionId, change.bytes!);
      _scrollToLiveIfNeeded();
    } else if (change.text != null) {
      _controller.bridge.sendText(widget.sessionId, change.text!);
      _scrollToLiveIfNeeded();
    }
    if (change.resetIme) _resetImeState();
    _focus.requestFocus();
  }

  void _scrollToLiveIfNeeded() {
    if ((_frame?.scrollOffset ?? 0) != 0) {
      _controller.bridge.scroll(widget.sessionId, 0);
    }
  }

  KeyEventResult _onKey(KeyEvent event, TerminalFrame f) {
    final modifiers = TerminalModifiers.capture(HardwareKeyboard.instance);
    if (!modifiers.altGr && _handleWorkspaceShortcut(event, f)) {
      return KeyEventResult.handled;
    }
    final session = _controller.sessionById(widget.sessionId);
    if (session != null && isSessionDisconnected(session)) {
      if (event is KeyDownEvent || event is KeyRepeatEvent) {
        if (event is KeyDownEvent && modifiers.plain) {
          if (event.logicalKey == LogicalKeyboardKey.keyR) {
            unawaited(_controller.reconnect(widget.sessionId));
          } else if (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter) {
            unawaited(_controller.closeSession(widget.sessionId));
          }
        }
      }
      return KeyEventResult.handled;
    }
    final decision = _input.handleKey(
      event,
      modifiers: modifiers,
      appCursorKeys: f.appCursorKeys,
      imeAttached: _imeConnection?.attached == true,
      appKeypad: f.appKeypad,
      modifyOtherKeys: f.modifyOtherKeys,
      kittyKeyboard: f.kittyKeyboard,
    );
    if (decision.ensureIme) _showIme();
    if (decision.bytes != null) {
      _controller.bridge.sendBytes(widget.sessionId, decision.bytes!);
      _scrollToLiveIfNeeded();
    }
    if (decision.resetIme) _resetImeState();
    return decision.result;
  }

  void _onTapDown(Offset pos, TerminalFrame f, _CellMetrics metrics) {
    _focus.requestFocus();
    _removeSelectionToolbar();
    if (_touchUi) {
      setState(() {
        _anchor = null;
        _cursor = null;
        _showHandles = false;
      });
      _clearSelectionText();
    }
    final cell = _cellAt(pos, f, metrics);
    if (cell == null) return;
    _lastTapCell = cell;
    final keyboard = HardwareKeyboard.instance;
    if (_capturesMouse(f)) {
      _mouseDown = true;
      _sendMouseAt(f, 0, pos);
      return;
    }
    if (_touchUi) return;
    final extend = keyboard.isShiftPressed && _anchor != null;
    setState(() {
      _rectSelecting = false;
      if (extend) {
        _cursor = cell;
        _showHandles = false;
      } else {
        // A plain click must not create a single-cell selection; dragging,
        // shift-clicking or double-clicking are the explicit selection gestures.
        _anchor = null;
        _cursor = null;
        _showHandles = false;
      }
    });
    if (extend) {
      _updateSelectionText();
    } else {
      _clearSelectionText();
      _removeSelectionToolbar();
    }
  }

  TerminalLinkData? _linkAt(Offset pos, TerminalFrame f, _CellMetrics metrics) {
    if (f.links.isEmpty || metrics.width <= 0 || metrics.height <= 0) {
      return null;
    }
    final visualCol = (pos.dx / metrics.width).floor().clamp(0, f.cols - 1);
    final row = (pos.dy / metrics.height).floor();
    for (final link in f.links) {
      if (link.row != row) continue;
      for (final span in f.visualSpansForLogicalSpan(
        row,
        link.col,
        link.length,
      )) {
        final (from, to) = span;
        if (visualCol >= from && visualCol <= to) return link;
      }
    }
    return null;
  }

  void _onTapUp(Offset pos, TerminalFrame f, _CellMetrics metrics) {
    _showIme();
    if (!_capturesMouse(f)) {
      final link = _linkAt(pos, f, metrics);
      if (link != null) {
        widget.onOpenLink?.call(link.url);
        return;
      }
    }
    if (!_capturesMouse(f) || !_mouseDown) return;
    _mouseDown = false;
    _sendMouseAt(f, 0, pos, release: true);
  }

  void _onScaleStart(
    ScaleStartDetails details,
    TerminalFrame f,
    _CellMetrics metrics,
  ) {
    _focus.requestFocus();
    _touchScrollAccumulator = 0;
    _touchGesture =
        details.kind == PointerDeviceKind.touch ||
        details.kind == PointerDeviceKind.stylus;
    _touchScrolling = false;
    if (details.pointerCount >= 2) {
      _zoomBase = _zoom;
      return;
    }
    if (_touchGesture) {
      // Single-finger touch drag scrolls the terminal instead of selecting.
      _touchScrolling = true;
      return;
    }
    final cell = _cellAt(details.localFocalPoint, f, metrics);
    if (cell == null) return;
    if (_capturesMouse(f)) {
      if (!_mouseDown) {
        _mouseDown = true;
        _sendMouseAt(f, 0, details.localFocalPoint);
      }
      return;
    }
    final keyboard = HardwareKeyboard.instance;
    final shift = keyboard.isShiftPressed;
    setState(() {
      if (shift && _anchor != null) {
        _cursor = cell;
      } else if (_showHandles) {
        // Dragging inside a touch selection extends the cursor.
        _cursor = cell;
      } else {
        _anchor = cell;
        _cursor = cell;
        _rectSelecting = !_touchUi && keyboard.isAltPressed;
      }
    });
  }

  void _onScaleUpdate(
    ScaleUpdateDetails details,
    TerminalFrame f,
    _CellMetrics metrics,
  ) {
    if (details.pointerCount >= 2) {
      final next = (_zoomBase * details.scale).clamp(
        _TerminalSurfaceState._minZoom,
        _TerminalSurfaceState._maxZoom,
      );
      if ((next - _zoom).abs() > 0.005) {
        setState(() => _zoom = next);
        _zoomLabelUntil = DateTime.now().add(const Duration(milliseconds: 900));
        _scheduleLabelClear();
      }
      return;
    }
    if (_touchScrolling) {
      _handleTouchScroll(details.focalPointDelta.dy, f, metrics);
      return;
    }
    final cell = _cellAt(details.localFocalPoint, f, metrics);
    if (cell == null) return;
    if (_capturesMouse(f)) {
      if (!(f.mouseReportDrag || f.mouseReportMotion)) return;
      final rawCell = _cellAt(
        details.localFocalPoint,
        f,
        metrics,
        rawVisual: true,
      );
      if (rawCell == null || (rawCell == _lastHoverCell && !_mouseDown)) return;
      _lastHoverCell = rawCell;
      _sendMouseAt(f, 0, details.localFocalPoint, motion: true);
      return;
    }
    setState(() => _cursor = cell);
    _updateSelectionText();
  }

  void _onScaleEnd(TerminalFrame f) {
    final wasTouchGesture = _touchGesture;
    _touchGesture = false;
    _touchScrolling = false;
    _touchScrollAccumulator = 0;
    if (wasTouchGesture) {
      if (_mouseDown) {
        _mouseDown = false;
        _sendMouseAt(f, 0, _lastMouseLocal, release: true);
      }
      return;
    }
    if (_mouseDown) {
      _mouseDown = false;
      _sendMouseAt(f, 0, _lastMouseLocal, release: true);
    }
    if (_touchUi && !_showHandles && _selectionRange != null) {
      final range = _selectionRange!;
      if (range.$1 != range.$2) {
        setState(() => _showHandles = true);
      }
    }
    _updateSelectionText();
    _syncSelectionToolbar();
  }

  void _clearSelectionText() {
    _selectionTextRequest++;
    widget.surfaceController._setSelectionPending(false);
    widget.surfaceController._set('');
  }

  Future<String> _fetchSelectionText() async {
    final range = _selectionRange;
    if (range == null) return '';
    return _controller.bridge.selectionText(
      widget.sessionId,
      range.$1.line,
      range.$1.col,
      range.$2.line,
      range.$2.col,
      rectangular: _rectSelecting,
    );
  }

  void _updateSelectionText() {
    final range = _selectionRange;
    final request = ++_selectionTextRequest;
    if (range == null) {
      widget.surfaceController._setSelectionPending(false);
      widget.surfaceController._set('');
      _removeSelectionToolbar();
      return;
    }
    widget.surfaceController._setSelectionPending(true);
    unawaited(_refreshSelectionText(range, request));
  }

  Future<void> _refreshSelectionText(
    (CellPos, CellPos) range,
    int request,
  ) async {
    String text;
    try {
      text = await _controller.bridge.selectionText(
        widget.sessionId,
        range.$1.line,
        range.$1.col,
        range.$2.line,
        range.$2.col,
        rectangular: _rectSelecting,
      );
    } catch (_) {
      if (!mounted || request != _selectionTextRequest) return;
      widget.surfaceController._setSelectionPending(false);
      widget.surfaceController._set('');
      return;
    }
    if (!mounted || request != _selectionTextRequest) return;
    widget.surfaceController._set(text);
    if (_selectionToolbarEntry != null) {
      _selectionToolbarEntry?.markNeedsBuild();
    }
  }

  bool _isWordChar(int code) {
    if (code == 0 || code == 32) return false;
    if (code >= 0x30 && code <= 0x39) return true;
    if (code >= 0x41 && code <= 0x5a) return true;
    if (code >= 0x61 && code <= 0x7a) return true;
    if (code > 0x7f) return true; // CJK and other printable text
    const extra = r'_-./\~@#$%^&*+=:[]{}?!"';
    return extra.contains(String.fromCharCode(code));
  }

  int _codeAt(TerminalFrame f, int row, int col) {
    final index = row * f.cols + col;
    if (index < 0 || index >= f.cells.length) return 0;
    final code = f.cellCodeAt(index);
    return code == 0 ? 32 : code;
  }

  void _selectWord(CellPos cell, TerminalFrame f, {bool touch = false}) {
    final row = cell.line - f.viewportStart;
    if (row < 0 || row >= f.rows) return;
    var start = cell.col.clamp(0, f.cols - 1);
    var end = start;
    if (_isWordChar(_codeAt(f, row, start))) {
      while (start > 0 && _isWordChar(_codeAt(f, row, start - 1))) {
        start--;
      }
      while (end < f.cols - 1 && _isWordChar(_codeAt(f, row, end + 1))) {
        end++;
      }
    }
    setState(() {
      _anchor = CellPos(cell.line, start);
      _cursor = CellPos(cell.line, end);
      _showHandles = touch;
      _rectSelecting = false;
    });
    _updateSelectionText();
    _syncSelectionToolbar();
  }

  void _selectAll(TerminalFrame f, {bool touch = false}) {
    if (f.rows <= 0) return;
    setState(() {
      _anchor = CellPos(f.viewportStart, 0);
      _cursor = CellPos(f.viewportStart + f.rows - 1, f.cols - 1);
      _showHandles = touch;
      _rectSelecting = false;
    });
    _updateSelectionText();
    _syncSelectionToolbar();
  }

  void _clearSelection() {
    _removeSelectionToolbar();
    setState(() {
      _anchor = null;
      _cursor = null;
      _showHandles = false;
      _rectSelecting = false;
    });
    _clearSelectionText();
  }

  Future<void> _showContextMenu(Offset globalPosition) async {
    final hasSelection = _selectionRange != null;
    final l10n = _controller.l10n;
    final result = await showAnchoredMenuAt(
      context,
      globalPosition: globalPosition,
      menuWidth: 180,
      entries: [
        AnchoredMenuItem(
          label: l10n.t('copy'),
          icon: Icons.copy,
          enabled: hasSelection,
          onSelected: () {},
        ),
        AnchoredMenuItem(
          label: l10n.t('paste'),
          icon: Icons.content_paste,
          onSelected: () {},
        ),
        AnchoredMenuItem(
          label: l10n.t('select_all'),
          icon: Icons.select_all,
          onSelected: () {},
        ),
        AnchoredMenuItem(
          label: l10n.t('clear_selection'),
          icon: Icons.clear,
          enabled: hasSelection,
          onSelected: () {},
        ),
      ],
    );
    if (!mounted || result == null) return;
    switch (result) {
      case 0:
        widget.onCopy?.call();
      case 1:
        widget.onPaste?.call();
      case 2:
        final f = _frame;
        if (f != null) _selectAll(f);
      case 3:
        _clearSelection();
    }
  }
}
