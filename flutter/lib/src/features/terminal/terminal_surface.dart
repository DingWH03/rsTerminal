import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/theme.dart';
import '../../rust/api/types.dart';
import 'key_encoder.dart';
import 'terminal_fonts.dart';

class CellPos {
  const CellPos(this.line, this.col);
  final int line;
  final int col;

  CellPos copyWith({int? line, int? col}) =>
      CellPos(line ?? this.line, col ?? this.col);

  @override
  bool operator ==(Object other) =>
      other is CellPos && other.line == line && other.col == col;

  @override
  int get hashCode => Object.hash(line, col);
}

class TerminalSurfaceController extends ChangeNotifier {
  String _selectionText = '';
  bool _hasSelection = false;

  bool get hasSelection => _hasSelection;

  Future<void> copyToClipboard() async {
    if (_selectionText.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: _selectionText));
    }
  }

  void _set(String text) {
    _selectionText = text;
    _hasSelection = text.isNotEmpty;
    notifyListeners();
  }
}

class TerminalSurface extends StatefulWidget {
  const TerminalSurface({
    super.key,
    required this.sessionId,
    required this.surfaceController,
    this.onCopy,
    this.onPaste,
    this.onSelectAll,
  });

  final String sessionId;
  final TerminalSurfaceController surfaceController;
  final VoidCallback? onCopy;
  final VoidCallback? onPaste;
  final VoidCallback? onSelectAll;

  @override
  State<TerminalSurface> createState() => _TerminalSurfaceState();
}

class _TerminalSurfaceState extends State<TerminalSurface> {
  static const _encoder = TerminalKeyEncoder();
  static const _minZoom = 0.6;
  static const _maxZoom = 2.5;

  final FocusNode _focus = FocusNode(debugLabel: 'terminal');
  final GlobalKey _surfaceKey = GlobalKey();
  TerminalFrame? _frame;
  BigInt? _lastRevision;
  BigInt? _lastBellSeq;
  int _lastRows = -1;
  int _lastCols = -1;
  CellPos? _anchor;
  CellPos? _cursor;
  CellPos? _lastTapCell;
  Timer? _timer;
  Timer? _bellTimer;
  bool _mouseDown = false;
  bool _showHandles = false;
  bool _bellFlash = false;
  double _zoom = 1.0;
  double _zoomBase = 1.0;
  DateTime? _sizeLabelUntil;
  String _sizeLabel = '';
  DateTime? _zoomLabelUntil;
  int _lastBlinkPhase = -1;
  String _fontFamily = TerminalFonts.fallback;
  String _fontPath = '';

  AppController get _controller => AppScope.of(context);

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 60), (_) => _poll());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focus.requestFocus();
      _poll();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _bellTimer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  TerminalFrame? _fetch() {
    try {
      return _controller.bridge.terminalFrame(widget.sessionId);
    } catch (_) {
      return null;
    }
  }

  ProfileData? _profile() {
    final session = _controller.sessionById(widget.sessionId);
    return _controller.profileById(session?.profileId);
  }

  void _poll() {
    if (!mounted) return;
    final frame = _fetch();
    if (frame == null) return;
    final profile = _profile();
    if (profile != null &&
        _lastBellSeq != null &&
        frame.bellSeq != _lastBellSeq) {
      _ringBell(profile);
    }
    _lastBellSeq = frame.bellSeq;

    final blinkPhase = DateTime.now().millisecondsSinceEpoch ~/ 530;
    if (frame.revision != _lastRevision || blinkPhase != _lastBlinkPhase) {
      setState(() {
        _lastRevision = frame.revision;
        _lastBlinkPhase = blinkPhase;
        _frame = frame;
        if (_frame!.rows != _lastRows || _frame!.cols != _lastCols) {
          _lastRows = _frame!.rows;
          _lastCols = _frame!.cols;
        }
      });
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
    _controller.bridge.resize(widget.sessionId, rows, cols);
    final now = DateTime.now();
    _sizeLabel = '$cols×$rows';
    _sizeLabelUntil = now.add(const Duration(milliseconds: 900));
    _poll();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final session = controller.sessionById(widget.sessionId);
    final profile = controller.profileById(session?.profileId);
    if (profile == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (profile.terminalFont != _fontPath) {
      _fontPath = profile.terminalFont;
      TerminalFonts.ensure(profile.terminalFont).then((family) {
        if (mounted && family != _fontFamily) {
          setState(() => _fontFamily = family);
        }
      });
    }
    final metrics = _CellMetrics.measure(profile, _zoom, _fontFamily);
    final frame = _frame;

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = math.max(
          1,
          (constraints.maxWidth / metrics.width).floor(),
        );
        final rows = math.max(
          1,
          (constraints.maxHeight / metrics.height).floor(),
        );
        if (cols != _lastCols || rows != _lastRows) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _applyResize(rows, cols);
          });
        }
        final f = frame;
        if (f == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final selection = _selectionRange;
        return Semantics(
          container: true,
          label: 'Terminal',
          child: Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) {
                _onWheel(event, f);
              }
            },
            child: KeyboardListener(
              focusNode: _focus,
              autofocus: true,
              onKeyEvent: (event) => _onKey(event, f),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (details) =>
                    _onTapDown(details.localPosition, f, metrics),
                onTapUp: (details) =>
                    _onTapUp(details.localPosition, f, metrics),
                onDoubleTapDown: (details) {
                  _lastTapCell = _cellAt(details.localPosition, f, metrics);
                },
                onDoubleTap: () {
                  final cell = _lastTapCell;
                  if (cell != null) _selectWord(cell, f);
                },
                onScaleStart: (details) => _onScaleStart(details, f, metrics),
                onScaleUpdate: (details) => _onScaleUpdate(details, f, metrics),
                onScaleEnd: (_) => _onScaleEnd(f),
                onSecondaryTapDown: (details) =>
                    _showContextMenu(details.globalPosition),
                onLongPressStart: (details) {
                  final cell = _cellAt(details.localPosition, f, metrics);
                  if (cell == null) return;
                  _selectWord(cell, f, touch: true);
                  _showContextMenu(details.globalPosition);
                },
                child: MouseRegion(
                  cursor: f.mouseReporting
                      ? SystemMouseCursors.precise
                      : SystemMouseCursors.text,
                  child: Stack(
                    key: _surfaceKey,
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _TerminalPainter(
                            frame: f,
                            profile: profile,
                            metrics: metrics,
                            selection: selection,
                            cursorBlinkOn:
                                DateTime.now().millisecondsSinceEpoch ~/
                                    530 %
                                    2 ==
                                0,
                          ),
                        ),
                      ),
                      if (_bellFlash)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: ColoredBox(
                              color: Color(profile.theme.fg)
                                  .withValues(alpha: .10),
                            ),
                          ),
                        ),
                      if (f.maxScrollOffset > 0)
                        Positioned(
                          right: 0,
                          top: 0,
                          bottom: 0,
                          width: 12,
                          child: _Scrollbar(
                            offset: f.scrollOffset,
                            maxOffset: f.maxScrollOffset,
                            rows: f.rows,
                            theme: profile.theme,
                            onChanged: (value) {
                              _controller.bridge.scroll(
                                widget.sessionId,
                                value,
                              );
                              _poll();
                            },
                          ),
                        ),
                      if (_showHandles &&
                          selection != null &&
                          !f.mouseReporting)
                        ..._buildHandles(f, metrics, selection),
                      if (_sizeLabelUntil != null &&
                          DateTime.now().isBefore(_sizeLabelUntil!))
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 10,
                          child: IgnorePointer(
                            child: Center(
                              child: _OverlayLabel(text: _sizeLabel),
                            ),
                          ),
                        ),
                      if (_zoomLabelUntil != null &&
                          DateTime.now().isBefore(_zoomLabelUntil!))
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 42,
                          child: IgnorePointer(
                            child: Center(
                              child: _OverlayLabel(
                                text: '${(_zoom * 100).round()}%',
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  List<Widget> _buildHandles(
    TerminalFrame f,
    _CellMetrics metrics,
    (CellPos, CellPos) selection,
  ) {
    final widgets = <Widget>[];
    final startRow = selection.$1.line - f.viewportStart;
    final endRow = selection.$2.line - f.viewportStart;
    if (startRow >= 0 && startRow < f.rows) {
      widgets.add(
        _handle(
          left: selection.$1.col * metrics.width - 10,
          top: (startRow + 1) * metrics.height - 10,
          onDrag: (global) => _dragHandle(global, f, metrics, isStart: true),
        ),
      );
    }
    if (endRow >= 0 && endRow < f.rows) {
      widgets.add(
        _handle(
          left: (selection.$2.col + 1) * metrics.width - 10,
          top: (endRow + 1) * metrics.height - 10,
          onDrag: (global) => _dragHandle(global, f, metrics, isStart: false),
        ),
      );
    }
    return widgets;
  }

  Widget _handle({
    required double left,
    required double top,
    required ValueChanged<Offset> onDrag,
  }) {
    return Positioned(
      left: left,
      top: top,
      width: 20,
      height: 20,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (details) => onDrag(details.globalPosition),
        onPanEnd: (_) => _updateSelectionText(),
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 1.5),
            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 3)],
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

  void _onWheel(PointerScrollEvent event, TerminalFrame f) {
    final delta = event.scrollDelta.dy;
    if (delta == 0) return;
    final direction = delta > 0 ? -1 : 1;
    if (f.mouseReporting) {
      _controller.bridge.sendWheel(widget.sessionId, direction * 3);
    } else if (f.alternateScreen) {
      final seq = direction > 0
          ? [0x1b, 0x5b, 0x42] // down
          : [0x1b, 0x5b, 0x41]; // up
      for (var i = 0; i < 3; i++) {
        _controller.bridge.sendBytes(widget.sessionId, Uint8List.fromList(seq));
      }
    } else {
      final next = (f.scrollOffset + direction * 3).clamp(0, f.maxScrollOffset);
      _controller.bridge.scroll(widget.sessionId, next);
    }
    _poll();
  }

  int _mouseButton(int base) {
    final keyboard = HardwareKeyboard.instance;
    var b = base;
    if (keyboard.isShiftPressed) b |= 4;
    if (keyboard.isAltPressed) b |= 8;
    if (keyboard.isControlPressed) b |= 16;
    return b;
  }

  void _onKey(KeyEvent event, TerminalFrame f) {
    final keyboard = HardwareKeyboard.instance;
    final ctrl = keyboard.isControlPressed;
    final alt = keyboard.isAltPressed;
    final shift = keyboard.isShiftPressed;
    if (ctrl && shift && event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.keyC) {
        widget.onCopy?.call();
        return;
      }
      if (event.logicalKey == LogicalKeyboardKey.keyV) {
        widget.onPaste?.call();
        return;
      }
      if (event.logicalKey == LogicalKeyboardKey.keyA) {
        _selectAll(f);
        return;
      }
    }
    if (ctrl &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.digit0) {
      setState(() {
        _zoom = 1.0;
        _zoomLabelUntil = DateTime.now().add(const Duration(milliseconds: 900));
      });
      return;
    }
    final bytes = _encoder.encode(
      event,
      appCursorKeys: f.appCursorKeys,
      ctrl: ctrl,
      alt: alt,
      shift: shift,
    );
    if (bytes != null) {
      _controller.bridge.sendBytes(widget.sessionId, bytes);
      if (f.scrollOffset != 0) {
        _controller.bridge.scroll(widget.sessionId, 0);
      }
    }
  }

  void _onTapDown(Offset pos, TerminalFrame f, _CellMetrics metrics) {
    _focus.requestFocus();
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
    setState(() {
      if (keyboard.isShiftPressed && _anchor != null) {
        _cursor = cell;
      } else {
        _anchor = cell;
        _cursor = cell;
        _showHandles = false;
      }
    });
    _updateSelectionText();
  }

  void _onTapUp(Offset pos, TerminalFrame f, _CellMetrics metrics) {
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
    if (details.pointerCount >= 2) {
      _zoomBase = _zoom;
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
      final next = (_zoomBase * details.scale).clamp(_minZoom, _maxZoom);
      if ((next - _zoom).abs() > 0.005) {
        setState(() => _zoom = next);
        _zoomLabelUntil = DateTime.now().add(const Duration(milliseconds: 900));
      }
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
    if (f.mouseReporting && _mouseDown) {
      _mouseDown = false;
      _controller.bridge.sendMouse(widget.sessionId, 0, 0, 0, true, false);
    }
    _updateSelectionText();
  }

  void _updateSelectionText() {
    final range = _selectionRange;
    if (range == null) {
      widget.surfaceController._set('');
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
  }

  void _selectAll(TerminalFrame f) {
    if (f.rows <= 0) return;
    setState(() {
      _anchor = CellPos(f.viewportStart, 0);
      _cursor = CellPos(f.viewportStart + f.rows - 1, f.cols - 1);
      _showHandles = false;
    });
    _updateSelectionText();
  }

  void _clearSelection() {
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
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final local = overlay.globalToLocal(globalPosition);
    final result = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        local.dx,
        local.dy,
        overlay.size.width - local.dx,
        overlay.size.height - local.dy,
      ),
      items: [
        PopupMenuItem(
          value: 'copy',
          enabled: hasSelection,
          child: Text(l10n.t('copy')),
        ),
        PopupMenuItem(value: 'paste', child: Text(l10n.t('paste'))),
        PopupMenuItem(value: 'select_all', child: Text(l10n.t('select_all'))),
        PopupMenuItem(
          value: 'clear',
          enabled: hasSelection,
          child: Text(l10n.t('clear_selection')),
        ),
      ],
    );
    if (!mounted || result == null) return;
    switch (result) {
      case 'copy':
        widget.onCopy?.call();
      case 'paste':
        widget.onPaste?.call();
      case 'select_all':
        final f = _frame;
        if (f != null) _selectAll(f);
      case 'clear':
        _clearSelection();
    }
  }
}

class _OverlayLabel extends StatelessWidget {
  const _OverlayLabel({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: .62),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontFamily: 'RsTerminalMono',
          ),
        ),
      ),
    );
  }
}

class _Scrollbar extends StatelessWidget {
  const _Scrollbar({
    required this.offset,
    required this.maxOffset,
    required this.rows,
    required this.theme,
    required this.onChanged,
  });

  final int offset;
  final int maxOffset;
  final int rows;
  final ThemeColors theme;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;
        final total = maxOffset + rows;
        final thumbH = math.max(24.0, h * rows / math.max(1, total));
        final top = (h - thumbH) * (1 - offset / math.max(1, maxOffset));
        void move(double y) {
          final value = ((1 - y / math.max(1, h)) * maxOffset).round();
          onChanged(value.clamp(0, maxOffset));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => move(d.localPosition.dy),
          onVerticalDragUpdate: (d) => move(d.localPosition.dy),
          child: Stack(
            children: [
              Positioned(
                right: 3,
                top: 0,
                bottom: 0,
                width: 3,
                child: ColoredBox(
                  color: Color(theme.scrollbarThumb).withValues(alpha: .16),
                ),
              ),
              Positioned(
                right: 2,
                top: top,
                width: 5,
                height: thumbH,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(theme.scrollbarThumb),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CellMetrics {
  const _CellMetrics(this.width, this.height, this.fontSize, this.fontFamily);
  final double width;
  final double height;
  final double fontSize;
  final String fontFamily;

  static _CellMetrics measure(
    ProfileData profile,
    double zoom,
    String fontFamily,
  ) {
    final fontSize = profile.fontSize * zoom;
    final style = TextStyle(
      fontFamily: fontFamily,
      fontSize: fontSize,
      height: 1,
    );
    final tp = TextPainter(
      text: TextSpan(text: 'M', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = math.max(1.0, tp.width * profile.cellWidthScale);
    final height = math.max(fontSize, fontSize * profile.lineSpacing * 1.28);
    return _CellMetrics(width, height, fontSize, fontFamily);
  }
}

class _TerminalPainter extends CustomPainter {
  _TerminalPainter({
    required this.frame,
    required this.profile,
    required this.metrics,
    required this.selection,
    required this.cursorBlinkOn,
  });

  final TerminalFrame frame;
  final ProfileData profile;
  final _CellMetrics metrics;
  final (CellPos, CellPos)? selection;
  final bool cursorBlinkOn;

  int _cellIndex(int row, int col) => row * frame.cols + col;

  @override
  void paint(Canvas canvas, Size size) {
    final theme = profile.theme;
    final bgPaint = Paint()..color = argb(theme.bg);
    canvas.drawRect(Offset.zero & size, bgPaint);

    _paintSelection(canvas);

    final regular = <String, TextPainter>{};
    for (var row = 0; row < frame.rows; row++) {
      final y = row * metrics.height;
      var col = 0;
      while (col < frame.cols) {
        final cell = _cellAt(row, col);
        if (cell == null) break;
        final cellBg = cell.bg;
        final runStart = col;
        col++;
        while (col < frame.cols) {
          final next = _cellAt(row, col);
          if (next == null || next.bg != cellBg) break;
          col++;
        }
        if (cellBg != theme.bg && cellBg != 0) {
          canvas.drawRect(
            Rect.fromLTWH(
              runStart * metrics.width,
              y,
              (col - runStart) * metrics.width,
              metrics.height,
            ),
            Paint()..color = Color(cellBg),
          );
        }
      }

      col = 0;
      while (col < frame.cols) {
        var cell = _cellAt(row, col);
        if (cell == null) break;
        if (cell.flags & 0x80 != 0) {
          col++;
          continue;
        }
        final fg = cell.fg;
        final flags = cell.flags & 0x7F;
        final start = col;
        final buffer = StringBuffer();
        while (col < frame.cols) {
          cell = _cellAt(row, col);
          if (cell == null) break;
          if (cell.flags & 0x80 != 0) {
            col++;
            continue;
          }
          if (cell.fg != fg || (cell.flags & 0x7F) != flags) break;
          final code = cell.code == 0 ? 32 : cell.code;
          buffer.writeCharCode(code);
          col++;
        }
        if (buffer.isEmpty) continue;
        final style = TextStyle(
          fontFamily: metrics.fontFamily,
          fontSize: metrics.fontSize,
          height: 1,
          color: Color(fg),
          fontWeight: flags & 1 != 0 ? FontWeight.w700 : FontWeight.w400,
          fontStyle: flags & 2 != 0 ? FontStyle.italic : FontStyle.normal,
          decoration: flags & 4 != 0
              ? TextDecoration.underline
              : (flags & 0x40 != 0 ? TextDecoration.lineThrough : null),
          decorationColor: Color(fg),
        );
        final key = '$fg|$flags|${metrics.fontSize}';
        final tp = regular.putIfAbsent(key, () {
          return TextPainter(
            text: TextSpan(text: '', style: style),
            textDirection: TextDirection.ltr,
          );
        });
        tp.text = TextSpan(text: buffer.toString(), style: style);
        tp.layout();
        final dx = start * metrics.width;
        final dy = y + (metrics.height - tp.height) / 2;
        tp.paint(canvas, Offset(dx, dy));
        if (flags & 4 != 0) {
          canvas.drawLine(
            Offset(dx, y + metrics.height * .84),
            Offset(dx + tp.width, y + metrics.height * .84),
            Paint()
              ..color = Color(fg)
              ..strokeWidth = 1,
          );
        }
        if (flags & 0x40 != 0) {
          canvas.drawLine(
            Offset(dx, y + metrics.height * .55),
            Offset(dx + tp.width, y + metrics.height * .55),
            Paint()
              ..color = Color(fg)
              ..strokeWidth = 1,
          );
        }
      }
    }

    _paintCursor(canvas, size);
  }

  TerminalCellData? _cellAt(int row, int col) {
    final index = _cellIndex(row, col);
    if (index < 0 || index >= frame.cells.length) return null;
    return frame.cells[index];
  }

  void _paintSelection(Canvas canvas) {
    final sel = selection;
    if (sel == null) return;
    final (start, end) = sel;
    final color = Color(profile.theme.selection);
    for (var row = 0; row < frame.rows; row++) {
      final line = frame.viewportStart + row;
      if (line < start.line || line > end.line) continue;
      final from = line == start.line ? start.col : 0;
      final to = line == end.line ? end.col : frame.cols - 1;
      if (to < from) continue;
      canvas.drawRect(
        Rect.fromLTWH(
          from * metrics.width,
          row * metrics.height,
          (to - from + 1) * metrics.width,
          metrics.height,
        ),
        Paint()..color = color,
      );
    }
  }

  void _paintCursor(Canvas canvas, Size size) {
    if (!frame.cursorVisible) return;
    final style = profile.cursorStyle;
    final blink = style.contains('blink');
    if (blink && !cursorBlinkOn) return;
    final row = frame.cursorRow;
    final col = frame.cursorCol;
    if (row < 0 || col < 0) return;
    final rect = Rect.fromLTWH(
      col * metrics.width,
      row * metrics.height,
      metrics.width,
      metrics.height,
    );
    final color = Color(profile.theme.cursor);
    if (style.startsWith('block')) {
      canvas.drawRect(rect, Paint()..color = color.withValues(alpha: .75));
    } else if (style.startsWith('underline')) {
      canvas.drawRect(
        Rect.fromLTWH(
          rect.left,
          rect.bottom - math.max(2, metrics.height * .08),
          rect.width,
          math.max(2, metrics.height * .08),
        ),
        Paint()..color = color,
      );
    } else {
      canvas.drawRect(
        Rect.fromLTWH(
          rect.left,
          rect.top,
          math.max(2, metrics.width * .12),
          rect.height,
        ),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TerminalPainter old) {
    return old.frame.revision != frame.revision ||
        old.selection != selection ||
        old.cursorBlinkOn != cursorBlinkOn ||
        old.metrics.width != metrics.width ||
        old.profile.cursorStyle != profile.cursorStyle;
  }
}
