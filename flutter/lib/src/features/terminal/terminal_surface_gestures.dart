part of 'terminal_surface.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

/// Pointer, keyboard, selection and zoom gesture handlers.
extension _TerminalSurfaceGestures on _TerminalSurfaceState {
  Widget _handle({
    required double left,
    required double top,
    required ValueChanged<Offset> onDrag,
  }) {
    return Positioned(
      left: left,
      top: top,
      width: 30,
      height: 30,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => _hideIme(),
        onPanUpdate: (details) => onDrag(details.globalPosition),
        onPanEnd: (_) => _updateSelectionText(),
        child: Center(
          child: Container(
            width: 15,
            height: 15,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 1.5),
              boxShadow: const [
                BoxShadow(color: Colors.black26, blurRadius: 3),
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

  CellPos? _cellAt(Offset pos, TerminalFrame f, _CellMetrics metrics) {
    if (metrics.width <= 0 || metrics.height <= 0) return null;
    final col = (pos.dx / metrics.width).floor().clamp(0, f.cols - 1);
    final row = (pos.dy / metrics.height).floor().clamp(0, f.rows - 1);
    return CellPos(f.viewportStart + row, col);
  }

  void _scrollTerminal(TerminalFrame f, int direction, {int steps = 1}) {
    if (steps <= 0 || direction == 0) return;
    if (f.mouseReporting) {
      for (var i = 0; i < steps; i++) {
        _controller.bridge.sendWheel(widget.sessionId, direction);
      }
    } else if (f.alternateScreen) {
      final seq = direction > 0
          ? [0x1b, 0x5b, 0x42] // down
          : [0x1b, 0x5b, 0x41]; // up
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

  void _onWheel(PointerScrollEvent event, TerminalFrame f) {
    final delta = event.scrollDelta.dy;
    if (delta == 0) return;
    _scrollTerminal(f, delta > 0 ? -1 : 1, steps: 3);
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

  KeyEventResult _onKey(KeyEvent event, TerminalFrame f) {
    final keyboard = HardwareKeyboard.instance;
    final ctrl = keyboard.isControlPressed;
    final alt = keyboard.isAltPressed;
    final shift = keyboard.isShiftPressed;
    final meta = keyboard.isMetaPressed;
    final altGr =
        keyboard.isLogicalKeyPressed(LogicalKeyboardKey.altGraph) ||
        (ctrl &&
            alt &&
            keyboard.isPhysicalKeyPressed(PhysicalKeyboardKey.altRight));
    if (!altGr && _handleWorkspaceShortcut(event, f)) {
      return KeyEventResult.handled;
    }
    final session = _controller.sessionById(widget.sessionId);
    if (session != null && isSessionDisconnected(session)) {
      if (event is KeyDownEvent || event is KeyRepeatEvent) {
        final plain = !ctrl && !alt && !meta;
        if (event is KeyDownEvent && plain) {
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
    if ((appIsLinux || appIsMacOS) &&
        event is KeyUpEvent &&
        _imeConnection?.attached == true) {
      // GTK/macOS input methods expect matching release events too.
      return KeyEventResult.ignored;
    }
    final keyDownOrRepeat = event is KeyDownEvent || event is KeyRepeatEvent;
    if (keyDownOrRepeat && _supportsIme) {
      final key = event.logicalKey;
      final plain = !ctrl && !alt && !meta;
      final usesImeBuffer = appIsWindows || appIsWeb;
      if (_hardwareIme &&
          plain &&
          usesImeBuffer &&
          key == LogicalKeyboardKey.backspace &&
          _syncedImeText.isNotEmpty) {
        // Windows/Web delete through the attached text input buffer; when the
        // buffer is empty fall through to the terminal DEL byte.
        _showIme();
        if (_imeConnection?.attached == true) return KeyEventResult.ignored;
      }
      if (_imeComposing && (plain || altGr)) {
        _showIme();
        return _imeConnection?.attached == true
            ? KeyEventResult.ignored
            : KeyEventResult.handled;
      }
      final character = event.character;
      if (_hardwareIme &&
          (plain || altGr) &&
          character != null &&
          character.isNotEmpty &&
          character.codeUnitAt(0) >= 0x20) {
        // Let the platform text input phase deliver printable text (including
        // Windows IME and AltGr compositions); returning handled here would
        // stop it before phase 3.
        _showIme();
        if (_imeConnection?.attached == true) return KeyEventResult.ignored;
      }
    }
    final bytes = _TerminalSurfaceState._encoder.encode(
      event,
      appCursorKeys: f.appCursorKeys,
      ctrl: ctrl,
      alt: alt,
      shift: shift,
      altGr: altGr,
    );
    if (bytes != null) {
      _controller.bridge.sendBytes(widget.sessionId, bytes);
      if (_hardwareIme && keyDownOrRepeat) {
        final hasImeState =
            _imeConnection?.attached == true &&
            (_syncedImeText.isNotEmpty ||
                _imeValue.text.isNotEmpty ||
                _imeComposing ||
                event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter);
        if (hasImeState) _resetImeState();
      }
      if (f.scrollOffset != 0) {
        _controller.bridge.scroll(widget.sessionId, 0);
      }
    }
    return KeyEventResult.handled;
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
      widget.surfaceController._set('');
    }
    final cell = _cellAt(pos, f, metrics);
    if (cell == null) return;
    _lastTapCell = cell;
    final keyboard = HardwareKeyboard.instance;
    if (f.mouseReporting) {
      _mouseDown = true;
      _controller.bridge.sendMouse(
        widget.sessionId,
        _mouseButton(0),
        cell.col,
        cell.line - f.viewportStart,
        false,
        false,
      );
      return;
    }
    if (_touchUi) return;
    final extend = keyboard.isShiftPressed && _anchor != null;
    setState(() {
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
      widget.surfaceController._set('');
      _removeSelectionToolbar();
    }
  }

  TerminalLinkData? _linkAt(Offset pos, TerminalFrame f, _CellMetrics metrics) {
    if (f.links.isEmpty || metrics.width <= 0 || metrics.height <= 0) {
      return null;
    }
    final col = (pos.dx / metrics.width).floor();
    final row = (pos.dy / metrics.height).floor();
    for (final link in f.links) {
      if (link.row == row && col >= link.col && col < link.col + link.length) {
        return link;
      }
    }
    return null;
  }

  void _onTapUp(Offset pos, TerminalFrame f, _CellMetrics metrics) {
    _showIme();
    if (!f.mouseReporting) {
      final link = _linkAt(pos, f, metrics);
      if (link != null) {
        widget.onOpenLink?.call(link.url);
        return;
      }
    }
    if (!f.mouseReporting || !_mouseDown) return;
    _mouseDown = false;
    final cell = _cellAt(pos, f, metrics);
    if (cell == null) return;
    _controller.bridge.sendMouse(
      widget.sessionId,
      _mouseButton(0),
      cell.col,
      cell.line - f.viewportStart,
      true,
      false,
    );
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
    if (f.mouseReporting) {
      if (!_mouseDown) {
        _mouseDown = true;
        _controller.bridge.sendMouse(
          widget.sessionId,
          _mouseButton(0),
          cell.col,
          cell.line - f.viewportStart,
          false,
          false,
        );
      }
      return;
    }
    final shift = HardwareKeyboard.instance.isShiftPressed;
    setState(() {
      if (shift && _anchor != null) {
        _cursor = cell;
      } else if (_showHandles) {
        // Dragging inside a touch selection extends the cursor.
        _cursor = cell;
      } else {
        _anchor = cell;
        _cursor = cell;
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
    if (f.mouseReporting) {
      _controller.bridge.sendMouse(
        widget.sessionId,
        _mouseButton(0),
        cell.col,
        cell.line - f.viewportStart,
        false,
        true,
      );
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
      if (f.mouseReporting && _mouseDown) {
        _mouseDown = false;
        _controller.bridge.sendMouse(widget.sessionId, 0, 0, 0, true, false);
      }
      return;
    }
    if (f.mouseReporting && _mouseDown) {
      _mouseDown = false;
      _controller.bridge.sendMouse(widget.sessionId, 0, 0, 0, true, false);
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

  void _updateSelectionText() {
    final range = _selectionRange;
    if (range == null) {
      widget.surfaceController._set('');
      _removeSelectionToolbar();
      return;
    }
    final text = _controller.bridge.selectionText(
      widget.sessionId,
      range.$1.line,
      range.$1.col,
      range.$2.line,
      range.$2.col,
    );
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
    final code = f.cells[index].code;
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
    });
    widget.surfaceController._set('');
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
