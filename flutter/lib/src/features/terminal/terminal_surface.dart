import 'dart:async';
import 'dart:typed_data';

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_shortcuts.dart';
import '../../app/client_memory_stats.dart';
import '../../app/platform_services.dart';
import '../../app/terminal_frame_wire.dart';
import '../../app/theme.dart';
import '../../rust/api/types.dart';
import '../../shared/anchored_menu.dart';
import '../../shared/app_toast.dart';
import '../../shared/disconnected_overlay.dart';
import 'terminal_bidi.dart';
import 'terminal_fonts.dart';
import 'terminal_glyph_layout.dart';
import 'terminal_image_budget.dart';
import 'terminal_lru_cache.dart';
import 'terminal_input.dart';
import 'virtual_keyboard.dart';

part 'terminal_surface_widgets.dart';

part 'terminal_surface_runtime.dart';
part 'terminal_surface_gestures.dart';

/// Touch selection handles: generous hit target with a clear visible knob.
const double _kTerminalSelectionHandleHitSize = 48.0;
const double _kTerminalSelectionHandleKnobSize = 22.0;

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
  bool _selectionPending = false;
  Future<String> Function()? _selectionTextFetcher;
  VoidCallback? _requestFocusCallback;
  VoidCallback? _showInputCallback;
  VoidCallback? _hideInputCallback;
  VoidCallback? _refreshCallback;
  void Function(LogicalKeyboardKey, TerminalModifiers)? _sendVirtualKeyCallback;
  void Function(String, TerminalModifiers)? _sendVirtualTextCallback;

  bool get hasSelection => _hasSelection || _selectionPending;

  /// Keeps the terminal's hardware focus without changing the soft keyboard.
  void requestFocus() => _requestFocusCallback?.call();

  /// Shows the platform text input method (software keyboard on Android).
  void showInput() => _showInputCallback?.call();

  /// Hides the platform text input method.
  void hideInput() => _hideInputCallback?.call();

  /// Requests an immediate frame refresh from the Rust core.
  void refresh() => _refreshCallback?.call();

  /// Routes a virtual-keyboard special key through the terminal input pipeline.
  void sendVirtualKey(LogicalKeyboardKey key, TerminalModifiers modifiers) {
    _sendVirtualKeyCallback?.call(key, modifiers);
  }

  /// Routes virtual-keyboard text through the terminal input pipeline.
  void sendVirtualText(String text, TerminalModifiers modifiers) {
    _sendVirtualTextCallback?.call(text, modifiers);
  }

  Object? _surfaceOwner;

  void _bindSurface(
    Object owner, {
    required VoidCallback requestFocus,
    required VoidCallback showInput,
    required VoidCallback hideInput,
    required VoidCallback refresh,
    required void Function(LogicalKeyboardKey, TerminalModifiers)
    sendVirtualKey,
    required void Function(String, TerminalModifiers) sendVirtualText,
    required Future<String> Function() selectionText,
  }) {
    _surfaceOwner = owner;
    _requestFocusCallback = requestFocus;
    _showInputCallback = showInput;
    _hideInputCallback = hideInput;
    _refreshCallback = refresh;
    _sendVirtualKeyCallback = sendVirtualKey;
    _sendVirtualTextCallback = sendVirtualText;
    _selectionTextFetcher = selectionText;
  }

  void _unbindSurface(Object owner) {
    if (!identical(_surfaceOwner, owner)) return;
    _surfaceOwner = null;
    _requestFocusCallback = null;
    _showInputCallback = null;
    _hideInputCallback = null;
    _refreshCallback = null;
    _sendVirtualKeyCallback = null;
    _sendVirtualTextCallback = null;
    _selectionTextFetcher = null;
    _selectionPending = false;
  }

  /// Resolves the current selection from the backend and writes it to the
  /// system clipboard. Returns false when no text could be copied.
  Future<bool> copyToClipboard() async {
    final fetcher = _selectionTextFetcher;
    String text;
    try {
      text = fetcher != null ? await fetcher() : _selectionText;
    } catch (_) {
      return false;
    }
    if (text.isEmpty) return false;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      return false;
    }
    _set(text);
    return true;
  }

  void _setSelectionPending(bool pending) {
    _selectionPending = pending;
  }

  void _set(String text) {
    _selectionText = text;
    _hasSelection = text.isNotEmpty;
    _selectionPending = false;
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
    this.onFind,
    this.onFindNext,
    this.onFindPrev,
    this.onOpenLink,
    this.searchMatches = const [],
    this.searchCurrentIndex = 0,
    this.modifiers,
    this.suppressSystemIme = false,
  });

  final String sessionId;
  final TerminalSurfaceController surfaceController;
  final VoidCallback? onCopy;
  final VoidCallback? onPaste;
  final VoidCallback? onSelectAll;
  final VoidCallback? onFind;
  final VoidCallback? onFindNext;
  final VoidCallback? onFindPrev;
  final void Function(String url)? onOpenLink;
  final List<TextSearchMatchData> searchMatches;
  final int searchCurrentIndex;
  final TerminalModifierState? modifiers;

  /// Keeps the platform IME closed while the compact full on-screen keyboard
  /// replaces it (mobile/touch layouts).
  final bool suppressSystemIme;

  @override
  State<TerminalSurface> createState() => _TerminalSurfaceState();
}

class _TerminalSurfaceState extends State<TerminalSurface>
    with TextInputClient {
  static const _minZoom = 0.6;
  static const _maxZoom = 2.5;

  final TerminalInputController _input = TerminalInputController(
    platform: TerminalInputPlatform.current(),
  );
  final FocusNode _focus = FocusNode(debugLabel: 'terminal');
  final GlobalKey _surfaceKey = GlobalKey();
  TerminalFrame? _frame;
  BigInt? _lastRevision;
  BigInt? _lastBellSeq;
  BigInt _lastClipboardSeq = BigInt.zero;
  bool _clipboardInitialized = false;
  int _lastRows = -1;
  int _lastCols = -1;
  CellPos? _anchor;
  CellPos? _cursor;
  CellPos? _lastTapCell;
  Timer? _blinkTimer;
  Timer? _retryTimer;
  bool _polling = false;
  bool _pollPending = false;
  bool _pollPendingForce = false;
  Timer? _labelTimer;
  Timer? _bellTimer;
  bool _mouseDown = false;
  bool _rightMouseDown = false;
  bool _middleMouseDown = false;
  Offset _lastMouseLocal = Offset.zero;
  CellPos? _lastHoverCell;
  bool _rectSelecting = false;
  _CellMetrics? _lastMetrics;
  int _lastCellPixelWidth = 0;
  int _lastCellPixelHeight = 0;
  BigInt? _lastNotificationSeq;
  final Map<int, ui.Image> _terminalImages = {};
  final Map<int, int> _terminalImagePixels = {};

  /// In-flight decode reservations: imageId -> (decode token, reserved pixels).
  final Map<int, (int, int)> _terminalImageReservations = {};
  final Map<int, int> _terminalImageDecodeTokens = {};
  int _terminalImageDecodeSeq = 0;
  final Map<int, int> _terminalImageWidths = {};
  final Map<int, int> _terminalImageRetries = {};
  final Set<int> _loadingImages = {};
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
  final ValueNotifier<String> _composingPreview = ValueNotifier<String>('');
  final GlobalKey _imePreviewKey = GlobalKey();
  OverlayEntry? _selectionToolbarEntry;
  bool _touchGesture = false;
  bool _touchScrolling = false;
  double _touchScrollAccumulator = 0;
  int _selectionTextRequest = 0;
  int _lastControllerRevision = -1;
  AppController? _appController;
  ProfileData? _profileSnapshot;
  bool? _autoHighlightSnapshot;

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
      sendVirtualKey: _sendVirtualSpecialKey,
      sendVirtualText: _sendVirtualText,
      selectionText: _fetchSelectionText,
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
    if (_frame == null) _poll();
  }

  @override
  void didUpdateWidget(covariant TerminalSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.suppressSystemIme && !oldWidget.suppressSystemIme) {
      _hideIme();
    }
    if (oldWidget.sessionId != widget.sessionId) {
      for (final reservation in _terminalImageReservations.values) {
        TerminalImagePixelBudget.release(reservation.$2);
      }
      _terminalImageReservations.clear();
      _terminalImageDecodeTokens.clear();
      for (final pixels in _terminalImagePixels.values) {
        TerminalImagePixelBudget.release(pixels);
      }
      for (final image in _terminalImages.values) {
        image.dispose();
      }
      _terminalImages.clear();
      _terminalImagePixels.clear();
      _terminalImageWidths.clear();
      _terminalImageRetries.clear();
      _loadingImages.clear();
      _frame = null;
      _lastRevision = null;
      _lastNotificationSeq = null;
    }
  }

  void _applyClipboard(TerminalFrame frame) {
    if (!_clipboardInitialized) {
      _clipboardInitialized = true;
      _lastClipboardSeq = frame.clipboardSeq;
      return;
    }
    if (frame.clipboardSeq == _lastClipboardSeq) return;
    _lastClipboardSeq = frame.clipboardSeq;
    final text = frame.clipboardText;
    if (text.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_requestClipboardWrite(text));
    });
  }

  Future<void> _requestClipboardWrite(String text) async {
    if (!mounted) return;
    final controller = AppScope.of(context);
    if (!controller.prefs.terminalConfirmCopy) {
      await Clipboard.setData(ClipboardData(text: text)).catchError((_) {});
      return;
    }
    final l10n = controller.l10n;
    final preview = text.length > 220 ? '${text.substring(0, 220)}…' : text;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.t('terminal_clipboard_request_title')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.t('terminal_clipboard_request_body')),
              const SizedBox(height: 8),
              Container(
                constraints: const BoxConstraints(maxHeight: 160),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest
                      .withValues(alpha: .5),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    preview,
                    style: const TextStyle(
                      fontFamily: 'RsTerminalMono',
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.t('terminal_clipboard_confirm')),
          ),
        ],
      ),
    );
    if (accepted == true) {
      await Clipboard.setData(ClipboardData(text: text)).catchError((_) {});
    }
  }

  @override
  void dispose() {
    for (final reservation in _terminalImageReservations.values) {
      TerminalImagePixelBudget.release(reservation.$2);
    }
    _terminalImageReservations.clear();
    _terminalImageDecodeTokens.clear();
    for (final pixels in _terminalImagePixels.values) {
      TerminalImagePixelBudget.release(pixels);
    }
    for (final image in _terminalImages.values) {
      image.dispose();
    }
    _terminalImages.clear();
    _terminalImagePixels.clear();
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
    _composingPreview.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _supportsIme => _input.platform.supportsIme;

  /// Desktop-like text input where Enter/Backspace are handled through the
  /// hardware key path while printable text comes from [updateEditingValue].
  bool get _hardwareIme => _input.platform.hardwareIme;

  void _showIme() {
    if (widget.suppressSystemIme || !_supportsIme || !mounted) return;
    if (!_focus.hasFocus) _focus.requestFocus();
    _ensureImeConnection()?.show();
    _updateImeWindowRect();
  }

  void _hideIme() {
    final connection = _imeConnection;
    _imeConnection = null;
    connection?.close();
    _input.resetImeState();
    _syncComposingPreview();
  }

  void _resetImeState() {
    _input.resetImeState();
    _syncComposingPreview();
    final connection = _imeConnection;
    if (connection != null && connection.attached) {
      connection.setEditingState(TextEditingValue.empty);
    }
  }

  void _syncComposingPreview() {
    final next = _input.composingText;
    if (_composingPreview.value != next) {
      _composingPreview.value = next;
    }
  }

  @override
  TextEditingValue? get currentTextEditingValue =>
      _input.currentTextEditingValue;

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void updateEditingValue(TextEditingValue value) {
    final mods = widget.modifiers;
    final change = _input.handleEditingValue(
      value,
      modifiers: mods == null
          ? const TerminalModifiers()
          : TerminalModifiers(
              ctrl: mods.ctrl,
              alt: mods.alt,
              shift: mods.shift,
            ),
    );
    final wasComposing = _composingPreview.value.isNotEmpty;
    _syncComposingPreview();
    final composing = _composingPreview.value.isNotEmpty;
    if (composing || wasComposing) {
      _updateImeWindowRect(force: composing && !wasComposing);
      _scheduleImeWindowRectUpdate();
    }
    if (change.deletedRunes > 0) {
      _controller.bridge.sendBytes(
        widget.sessionId,
        Uint8List.fromList(
          List<int>.filled(change.deletedRunes, 0x7f, growable: false),
        ),
      );
    }
    if (change.bytes != null) {
      _controller.bridge.sendBytes(widget.sessionId, change.bytes!);
    } else if (change.text != null) {
      _controller.bridge.sendText(widget.sessionId, change.text!);
    }
    if (change.resetIme) _resetImeState();
  }

  @override
  void performAction(TextInputAction action) {
    final change = _input.handleTextInputAction(action);
    if (change.bytes != null) {
      _controller.bridge.sendBytes(widget.sessionId, change.bytes!);
    }
    if (change.resetIme) _resetImeState();
  }

  @override
  void connectionClosed() {
    _imeConnection = null;
    _input.resetImeState();
    _syncComposingPreview();
  }

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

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
    final autoHighlight = controller.prefs.terminalAutoHighlight;
    if (_autoHighlightSnapshot != null &&
        _autoHighlightSnapshot != autoHighlight) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _poll(force: true);
      });
    }
    _autoHighlightSnapshot = autoHighlight;
    if (profile.terminalFont != _fontPath) {
      _fontPath = profile.terminalFont;
      TerminalFonts.ensure(profile.terminalFont).then((family) {
        if (mounted && family != _fontFamily) {
          _TerminalGlyphCache.clear();
          setState(() => _fontFamily = family);
          _scheduleImeWindowRectUpdate();
        }
      });
    }
    final metrics = _CellMetrics.measure(profile, _zoom, _fontFamily);
    _scheduleCellPixelSync(context, metrics);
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
                _onWheel(event, f, metrics);
              }
            },
            onPointerDown: (event) {
              _lastMetrics = metrics;
              _onPointerDown(event, f);
            },
            onPointerUp: (event) => _onPointerUp(event, f),
            onPointerCancel: (_) => _onPointerCancel(f),
            child: Focus(
              focusNode: _focus,
              autofocus: true,
              onKeyEvent: (node, event) => _onKey(event, f),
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
                      0,
                      0,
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
                onSecondaryTapDown: (details) {
                  if (f.mouseReporting && !_shiftDown) return;
                  _showContextMenu(details.globalPosition);
                },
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
                  cursor: _cursorFor(f),
                  onHover: (event) {
                    _lastMetrics = metrics;
                    _onPointerHover(event, f);
                  },
                  onExit: (_) => _onPointerExit(),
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
                              rectangularSelection: _rectSelecting,
                              searchMatches: widget.searchMatches,
                              searchCurrentIndex: widget.searchCurrentIndex,
                              images: Map<int, ui.Image>.unmodifiable(
                                _terminalImages,
                              ),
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
                      ValueListenableBuilder<String>(
                        valueListenable: _composingPreview,
                        builder: (context, text, _) {
                          if (text.isEmpty || !_hardwareIme) {
                            return const SizedBox.shrink();
                          }
                          final scheme = Theme.of(context).colorScheme;
                          return Positioned.fill(
                            child: IgnorePointer(
                              child: CustomSingleChildLayout(
                                delegate: _ImePreviewLayout(
                                  anchor: _imeCursorOffset(f, metrics),
                                  cellHeight: metrics.height,
                                ),
                                child: ConstrainedBox(
                                  key: _imePreviewKey,
                                  constraints: const BoxConstraints(
                                    maxWidth: 420,
                                  ),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainerHigh
                                          .withValues(alpha: .96),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: scheme.primary.withValues(
                                          alpha: .45,
                                        ),
                                      ),
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Colors.black26,
                                          blurRadius: 12,
                                          offset: Offset(0, 4),
                                        ),
                                      ],
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 8,
                                      ),
                                      child: Text(
                                        text,
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontFamily: 'RsTerminalMono',
                                          fontFamilyFallback:
                                              appFontFamilyFallback,
                                          fontSize: 14,
                                          height: 1.3,
                                          color: scheme.onSurface,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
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

  void _scheduleCellPixelSync(BuildContext context, _CellMetrics metrics) {
    final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
    final width = (metrics.width * dpr).round().clamp(1, 10000);
    final height = (metrics.height * dpr).round().clamp(1, 10000);
    if (width == _lastCellPixelWidth && height == _lastCellPixelHeight) {
      return;
    }
    _lastCellPixelWidth = width;
    _lastCellPixelHeight = height;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        _controller.bridge.setTerminalCellPixels(
          widget.sessionId,
          width,
          height,
        ),
      );
    });
  }

  MouseCursor _cursorFor(TerminalFrame f) {
    final shape = f.pointerShape.trim().toLowerCase();
    switch (shape) {
      case 'pointer':
      case 'hand':
        return SystemMouseCursors.click;
      case 'text':
      case 'ibeam':
        return SystemMouseCursors.text;
      case 'wait':
      case 'busy':
        return SystemMouseCursors.wait;
      case 'progress':
        return SystemMouseCursors.progress;
      case 'crosshair':
      case 'cross':
        return SystemMouseCursors.precise;
      case 'help':
        return SystemMouseCursors.help;
      case 'move':
        return SystemMouseCursors.move;
      case 'grab':
        return SystemMouseCursors.grab;
      case 'grabbing':
        return SystemMouseCursors.grabbing;
      case 'not-allowed':
      case 'no-drop':
      case 'forbidden':
        return SystemMouseCursors.forbidden;
      case 'cell':
        return SystemMouseCursors.cell;
      case 'context-menu':
        return SystemMouseCursors.contextMenu;
      case 'vertical-text':
        return SystemMouseCursors.verticalText;
      default:
        return f.mouseReporting
            ? SystemMouseCursors.precise
            : SystemMouseCursors.text;
    }
  }

  List<Widget> _buildHandles(
    TerminalFrame f,
    _CellMetrics metrics,
    (CellPos, CellPos) selection,
  ) {
    final widgets = <Widget>[];
    final startRow = selection.$1.line - f.viewportStart;
    final endRow = selection.$2.line - f.viewportStart;
    const handleSize = _kTerminalSelectionHandleHitSize;
    final maxLeft = math.max(0.0, f.cols * metrics.width - handleSize);
    final maxTop = math.max(0.0, f.rows * metrics.height - handleSize);
    if (startRow >= 0 && startRow < f.rows) {
      final startCol = f.visualColForLogical(startRow, selection.$1.col);
      widgets.add(
        _handle(
          key: const ValueKey('terminal-selection-start-handle'),
          knobKey: const ValueKey('terminal-selection-start-knob'),
          left: (startCol * metrics.width - handleSize / 2).clamp(0.0, maxLeft),
          top: ((startRow + 1) * metrics.height - handleSize / 2).clamp(
            0.0,
            maxTop,
          ),
          onDrag: (global) => _dragHandle(global, f, metrics, isStart: true),
        ),
      );
    }
    if (endRow >= 0 && endRow < f.rows) {
      final endCol = f.visualColForLogical(endRow, selection.$2.col);
      widgets.add(
        _handle(
          key: const ValueKey('terminal-selection-end-handle'),
          knobKey: const ValueKey('terminal-selection-end-knob'),
          left: ((endCol + 1) * metrics.width - handleSize / 2).clamp(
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
}
