import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/app_shortcuts.dart';
import '../../app/platform_services.dart';
import '../../app/theme.dart';
import '../../rust/api/types.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/disconnected_overlay.dart';
import 'key_encoder.dart';
import 'virtual_keyboard.dart';
import 'terminal_fonts.dart';

part 'terminal_surface_widgets.dart';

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
  VoidCallback? _requestFocusCallback;
  VoidCallback? _showInputCallback;
  VoidCallback? _hideInputCallback;
  VoidCallback? _refreshCallback;

  bool get hasSelection => _hasSelection;

  /// Keeps the terminal's hardware focus without changing the soft keyboard.
  void requestFocus() => _requestFocusCallback?.call();

  /// Shows the platform text input method (software keyboard on Android).
  void showInput() => _showInputCallback?.call();

  /// Hides the platform text input method.
  void hideInput() => _hideInputCallback?.call();

  /// Requests an immediate frame refresh from the Rust core.
  void refresh() => _refreshCallback?.call();

  Object? _surfaceOwner;

  void _bindSurface(
    Object owner, {
    required VoidCallback requestFocus,
    required VoidCallback showInput,
    required VoidCallback hideInput,
    required VoidCallback refresh,
  }) {
    _surfaceOwner = owner;
    _requestFocusCallback = requestFocus;
    _showInputCallback = showInput;
    _hideInputCallback = hideInput;
    _refreshCallback = refresh;
  }

  void _unbindSurface(Object owner) {
    if (!identical(_surfaceOwner, owner)) return;
    _surfaceOwner = null;
    _requestFocusCallback = null;
    _showInputCallback = null;
    _hideInputCallback = null;
    _refreshCallback = null;
  }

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
    this.modifiers,
  });

  final String sessionId;
  final TerminalSurfaceController surfaceController;
  final VoidCallback? onCopy;
  final VoidCallback? onPaste;
  final VoidCallback? onSelectAll;
  final TerminalModifierState? modifiers;

  @override
  State<TerminalSurface> createState() => _TerminalSurfaceState();
}

class _TerminalSurfaceState extends State<TerminalSurface>
    with TextInputClient {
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
  Timer? _blinkTimer;
  Timer? _retryTimer;
  Timer? _labelTimer;
  Timer? _bellTimer;
  bool _mouseDown = false;
  bool _showHandles = false;
  bool _bellFlash = false;
  double _zoom = 1.0;
  double _zoomBase = 1.0;
  DateTime? _sizeLabelUntil;
  String _sizeLabel = '';
  DateTime? _zoomLabelUntil;
  String _fontFamily = TerminalFonts.fallback;
  String _fontPath = '';
  TextInputConnection? _imeConnection;
  TextEditingValue _imeValue = TextEditingValue.empty;
  String _syncedImeText = '';
  bool _imeComposing = false;
  OverlayEntry? _selectionToolbarEntry;
  bool _touchGesture = false;
  bool _touchScrolling = false;
  double _touchScrollAccumulator = 0;
  int _lastControllerRevision = -1;
  AppController? _appController;
  ProfileData? _profileSnapshot;

  AppController get _controller => _appController ?? AppScope.of(context);

  bool get _touchUi =>
      NativePlatform.instance.isAndroid ||
      _controller.prefs.inputMode == 'touch';

  @override
  void initState() {
    super.initState();
    _focus.addListener(_handleFocusChange);
    widget.surfaceController._bindSurface(
      this,
      requestFocus: _focus.requestFocus,
      showInput: _showIme,
      hideInput: _hideIme,
      refresh: () {
        if (mounted) _poll(force: true);
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focus.requestFocus();
      _poll();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppScope.of(context);
    if (!identical(_appController, controller)) {
      _appController?.terminalPulse.removeListener(_handleTerminalPulse);
      _appController = controller;
      controller.terminalPulse.addListener(_handleTerminalPulse);
    }
    if (_frame == null) _loadInitialFrame(controller);
  }

  void _loadInitialFrame(AppController controller) {
    try {
      final frame = controller.bridge.terminalFrame(widget.sessionId);
      if (frame == null) return;
      _frame = frame;
      _lastRevision = frame.revision;
      _lastRows = frame.rows;
      _lastCols = frame.cols;
      _lastBellSeq = frame.bellSeq;
      _lastControllerRevision =
          controller.terminalRevisions[widget.sessionId] ?? 0;
    } catch (_) {}
  }

  @override
  void dispose() {
    _removeSelectionToolbar();
    widget.surfaceController._unbindSurface(this);
    _appController?.terminalPulse.removeListener(_handleTerminalPulse);
    _blinkTimer?.cancel();
    _retryTimer?.cancel();
    _labelTimer?.cancel();
    _bellTimer?.cancel();
    _focus.removeListener(_handleFocusChange);
    final ime = _imeConnection;
    _imeConnection = null;
    ime?.close();
    _focus.dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (!_focus.hasFocus) {
      _hideIme();
      return;
    }
    if (Platform.isWindows) _showIme();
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
    final startCol = startVisible ? range.$1.col : 0;
    final endCol = endVisible ? range.$2.col : frame.cols - 1;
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

  TextInputConnection _ensureImeConnection() {
    final existing = _imeConnection;
    if (existing != null && existing.attached) return existing;
    final connection = TextInput.attach(
      this,
      const TextInputConfiguration(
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
    _imeValue = TextEditingValue.empty;
    _syncedImeText = '';
    return connection;
  }

  bool get _supportsIme =>
      NativePlatform.instance.isAndroid || Platform.isWindows;

  void _showIme() {
    if (!_supportsIme) return;
    if (!_focus.hasFocus) _focus.requestFocus();
    _ensureImeConnection().show();
  }

  void _hideIme() {
    final connection = _imeConnection;
    _imeConnection = null;
    connection?.close();
    _imeValue = TextEditingValue.empty;
    _syncedImeText = '';
    _imeComposing = false;
  }

  void _resetImeState() {
    _imeValue = TextEditingValue.empty;
    _syncedImeText = '';
    _imeComposing = false;
    final connection = _imeConnection;
    if (connection != null && connection.attached) {
      connection.setEditingState(TextEditingValue.empty);
    }
  }

  @override
  TextEditingValue? get currentTextEditingValue => _imeValue;

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void updateEditingValue(TextEditingValue value) {
    _imeValue = value;
    _imeComposing = value.composing.isValid && !value.composing.isCollapsed;
    // Do not forward pinyin/CJK candidate composition until the IME commits it.
    if (_imeComposing) return;
    final next = value.text;
    final old = _syncedImeText;
    if (next == old) return;

    var prefix = 0;
    while (prefix < old.length &&
        prefix < next.length &&
        old.codeUnitAt(prefix) == next.codeUnitAt(prefix)) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < old.length - prefix &&
        suffix < next.length - prefix &&
        old.codeUnitAt(old.length - 1 - suffix) ==
            next.codeUnitAt(next.length - 1 - suffix)) {
      suffix++;
    }
    final removed = old.substring(prefix, old.length - suffix);
    var inserted = next.substring(prefix, next.length - suffix);
    if (Platform.isWindows) {
      // Enter is forwarded as a terminal CR from the hardware key path.
      inserted = inserted.replaceAll('\r', '').replaceAll('\n', '');
    }
    if (removed.isNotEmpty) {
      final count = removed.runes.length;
      _controller.bridge.sendBytes(
        widget.sessionId,
        Uint8List.fromList(List<int>.filled(count, 0x7f)),
      );
    }
    if (inserted.isNotEmpty) {
      final normalized = inserted
          .replaceAll('\r\n', '\r')
          .replaceAll('\n', '\r');
      final mods = widget.modifiers;
      if (mods != null && (mods.ctrl || mods.alt || mods.shift)) {
        final bytes = encodeTerminalText(
          normalized,
          ctrl: mods.ctrl,
          alt: mods.alt,
          shift: mods.shift,
        );
        if (bytes != null) {
          _controller.bridge.sendBytes(widget.sessionId, bytes);
        }
      } else {
        _controller.bridge.sendText(widget.sessionId, normalized);
      }
    }
    _syncedImeText = next;
    if (next.contains('\n') || next.contains('\r')) {
      _resetImeState();
    }
  }

  @override
  void performAction(TextInputAction action) {
    if (action == TextInputAction.none) return;
    if (Platform.isWindows) return;
    _controller.bridge.sendBytes(
      widget.sessionId,
      Uint8List.fromList(const [0x0d]),
    );
    _resetImeState();
  }

  @override
  void connectionClosed() {
    _imeConnection = null;
    _imeValue = TextEditingValue.empty;
    _syncedImeText = '';
  }

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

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

  void _poll({bool force = false}) {
    if (!mounted) return;
    if (_controller.taskSwitcherOpen && !force) return;
    final controllerRevision =
        _controller.terminalRevisions[widget.sessionId] ?? 0;
    final revisionChanged = controllerRevision != _lastControllerRevision;
    if (!force && _frame != null && !revisionChanged) return;
    final frame = _fetch();
    if (frame == null) {
      _scheduleRetry();
      return;
    }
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
    _scheduleLabelClear();
    _poll(force: true);
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final session = controller.sessionById(widget.sessionId);
    final profile = controller.profileById(session?.profileId);
    if (profile == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!identical(profile, _profileSnapshot)) {
      final hadProfile = _profileSnapshot != null;
      _profileSnapshot = profile;
      _syncBlinkTimer(profile);
      if (hadProfile) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _poll(force: true);
        });
      }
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
            child: Focus(
              focusNode: _focus,
              autofocus: true,
              onKeyEvent: (node, event) {
                _onKey(event, f);
                return KeyEventResult.handled;
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (details) =>
                    _onTapDown(details.localPosition, f, metrics),
                onTapUp: (details) =>
                    _onTapUp(details.localPosition, f, metrics),
                onTapCancel: () {
                  if (f.mouseReporting && _mouseDown) {
                    _mouseDown = false;
                    _controller.bridge.sendMouse(
                      widget.sessionId,
                      0,
                      0,
                      0,
                      true,
                      false,
                    );
                  }
                },
                onDoubleTapDown: (details) {
                  _lastTapCell = _cellAt(details.localPosition, f, metrics);
                },
                onDoubleTap: () {
                  final cell = _lastTapCell;
                  if (cell == null) return;
                  if (_touchUi) _hideIme();
                  _selectWord(cell, f, touch: _touchUi);
                },
                onScaleStart: (details) => _onScaleStart(details, f, metrics),
                onScaleUpdate: (details) => _onScaleUpdate(details, f, metrics),
                onScaleEnd: (_) => _onScaleEnd(f),
                onSecondaryTapDown: (details) =>
                    _showContextMenu(details.globalPosition),
                onLongPressStart: (details) {
                  _hideIme();
                  if (_touchUi) {
                    final cell = _cellAt(details.localPosition, f, metrics);
                    if (cell == null) return;
                    _selectWord(cell, f, touch: true);
                  } else {
                    _showContextMenu(details.globalPosition);
                  }
                },
                child: MouseRegion(
                  cursor: f.mouseReporting
                      ? SystemMouseCursors.precise
                      : SystemMouseCursors.text,
                  child: Stack(
                    key: _surfaceKey,
                    children: [
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: _TerminalPainter(
                              frame: f,
                              profile: profile,
                              metrics: metrics,
                              selection: selection,
                            ),
                          ),
                        ),
                      ),
                      if (f.cursorVisible)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: _TerminalCursorPainter(
                                  frame: f,
                                  profile: profile,
                                  metrics: metrics,
                                  cursorBlinkOn:
                                      DateTime.now().millisecondsSinceEpoch ~/
                                          530 %
                                          2 ==
                                      0,
                                ),
                              ),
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
                              _poll(force: true);
                            },
                          ),
                        ),
                      if (_showHandles && selection != null)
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
    const handleSize = 30.0;
    final maxLeft = math.max(0.0, f.cols * metrics.width - handleSize);
    final maxTop = math.max(0.0, f.rows * metrics.height - handleSize);
    if (startRow >= 0 && startRow < f.rows) {
      widgets.add(
        _handle(
          left: (selection.$1.col * metrics.width - handleSize / 2).clamp(
            0.0,
            maxLeft,
          ),
          top: ((startRow + 1) * metrics.height - handleSize / 2).clamp(
            0.0,
            maxTop,
          ),
          onDrag: (global) => _dragHandle(global, f, metrics, isStart: true),
        ),
      );
    }
    if (endRow >= 0 && endRow < f.rows) {
      widgets.add(
        _handle(
          left: ((selection.$2.col + 1) * metrics.width - handleSize / 2).clamp(
            0.0,
            maxLeft,
          ),
          top: ((endRow + 1) * metrics.height - handleSize / 2).clamp(
            0.0,
            maxTop,
          ),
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
      _zoom = next.clamp(_minZoom, _maxZoom);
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

  void _onKey(KeyEvent event, TerminalFrame f) {
    if (_handleWorkspaceShortcut(event, f)) return;
    final session = _controller.sessionById(widget.sessionId);
    if (session != null && isSessionDisconnected(session)) {
      if (event is KeyDownEvent || event is KeyRepeatEvent) {
        final keyboard = HardwareKeyboard.instance;
        final plain =
            !keyboard.isControlPressed &&
            !keyboard.isAltPressed &&
            !keyboard.isMetaPressed;
        if (plain && event.logicalKey == LogicalKeyboardKey.keyR) {
          unawaited(_controller.reconnect(widget.sessionId));
        } else if (plain &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
          unawaited(_controller.closeSession(widget.sessionId));
        }
      }
      return;
    }
    final keyboard = HardwareKeyboard.instance;
    final ctrl = keyboard.isControlPressed;
    final alt = keyboard.isAltPressed;
    final shift = keyboard.isShiftPressed;
    final meta = keyboard.isMetaPressed;
    if (Platform.isWindows &&
        (event is KeyDownEvent || event is KeyRepeatEvent)) {
      final key = event.logicalKey;
      final plain = !ctrl && !alt && !meta;
      if (_imeComposing && plain) return;
      if (plain && key == LogicalKeyboardKey.backspace) {
        // Let the attached text input remove composed buffer text; when the
        // buffer is empty fall through to the terminal DEL byte.
        if (_syncedImeText.isNotEmpty) return;
      }
      final character = event.character;
      if (plain &&
          character != null &&
          character.isNotEmpty &&
          character.codeUnitAt(0) >= 0x20) {
        _showIme();
        return;
      }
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
      if (Platform.isWindows &&
          event is KeyDownEvent &&
          (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
        _resetImeState();
      }
      if (f.scrollOffset != 0) {
        _controller.bridge.scroll(widget.sessionId, 0);
      }
    }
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

  void _onTapUp(Offset pos, TerminalFrame f, _CellMetrics metrics) {
    _showIme();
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
      final next = (_zoomBase * details.scale).clamp(_minZoom, _maxZoom);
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
