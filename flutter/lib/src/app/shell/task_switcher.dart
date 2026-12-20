part of '../shell.dart';

const Duration _kSwitcherEnterDuration = Duration(milliseconds: 250);
const Duration _kSwitcherReverseDuration = Duration(milliseconds: 190);

enum _SwitcherPhase { idle, entering, open, dismissing, expanding }

class _SwitcherWorkspaceClipper extends CustomClipper<Path> {
  const _SwitcherWorkspaceClipper(this.rect, this.radius);

  final Rect rect;
  final double radius;

  @override
  Path getClip(Size size) {
    return Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
  }

  @override
  bool shouldReclip(covariant _SwitcherWorkspaceClipper old) {
    return old.rect != rect || old.radius != radius;
  }
}

class _SwitcherGridLayout {
  const _SwitcherGridLayout({
    required this.width,
    required this.height,
    required this.count,
    required this.padding,
    required this.gap,
    required this.columns,
    required this.cardWidth,
    required this.cardHeight,
  });

  final double width;
  final double height;
  final int count;
  final double padding;
  final double gap;
  final int columns;
  final double cardWidth;
  final double cardHeight;

  factory _SwitcherGridLayout.compute(double width, double height, int count) {
    final padding = width < 600 ? 12.0 : 20.0;
    final gap = width < 600 ? 10.0 : 14.0;
    final minCardWidth = width < 600 ? 176.0 : 240.0;
    final available = (width - padding * 2).clamp(1.0, double.infinity);
    final maxColumns = ((available + gap) / (minCardWidth + gap)).floor().clamp(
      1,
      6,
    );
    final columns = count <= 0 ? 1 : (count < maxColumns ? count : maxColumns);
    final rawWidth = (available - gap * (columns - 1)) / columns;
    final maxCardWidth = width < 600 ? 260.0 : 340.0;
    final cardWidth = rawWidth > maxCardWidth ? maxCardWidth : rawWidth;
    final cardHeight = cardWidth * 0.66;
    return _SwitcherGridLayout(
      width: width,
      height: height,
      count: count,
      padding: padding,
      gap: gap,
      columns: columns,
      cardWidth: cardWidth,
      cardHeight: cardHeight,
    );
  }

  Rect cardRect(int index) {
    if (count <= 0) return Offset.zero & Size(width, height);
    final rows = (count / columns).ceil();
    final gridHeight = rows * cardHeight + (rows - 1) * gap;
    final availableHeight = height - padding * 2;
    final startY =
        padding +
        (availableHeight > gridHeight ? (availableHeight - gridHeight) / 2 : 0);
    final row = index ~/ columns;
    final itemsInRow = (count - row * columns) < columns
        ? count - row * columns
        : columns;
    final rowWidth = itemsInRow * cardWidth + (itemsInRow - 1) * gap;
    final availableWidth = width - padding * 2;
    final startX = padding + (availableWidth - rowWidth) / 2;
    final col = index % columns;
    return Rect.fromLTWH(
      startX + col * (cardWidth + gap),
      startY + row * (cardHeight + gap),
      cardWidth,
      cardHeight,
    );
  }
}

class TaskSwitcherStage extends StatefulWidget {
  const TaskSwitcherStage({
    super.key,
    required this.controller,
    required this.open,
    required this.onClosed,
    required this.child,
  });

  final AppController controller;
  final bool open;
  final VoidCallback onClosed;
  final Widget child;

  @override
  State<TaskSwitcherStage> createState() => TaskSwitcherStageState();
}

class TaskSwitcherStageState extends State<TaskSwitcherStage>
    with TickerProviderStateMixin {
  late final AnimationController _anim;
  late final CurvedAnimation _curve;
  final GlobalKey _rootKey = GlobalKey();
  final Map<String, GlobalKey> _cardKeys = {};
  final Map<String, TerminalFrame> _terminalFrames = {};
  final Map<String, int> _terminalRevisions = {};
  final Map<String, FileManagerFrame> _fileFrames = {};
  Timer? _refreshTimer;
  bool _active = false;
  String? _hoveredSessionId;
  _SwitcherPhase _phase = _SwitcherPhase.idle;
  Rect? _animCardRect;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: _kSwitcherEnterDuration,
      reverseDuration: _kSwitcherReverseDuration,
    );
    _curve = CurvedAnimation(
      parent: _anim,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _anim.addStatusListener(_handleAnimStatus);
    widget.controller.addListener(_handleControllerChanged);
    HardwareKeyboard.instance.addHandler(_handleKey);
    _syncPreviews();
    if (widget.open) _startOpening();
  }

  @override
  void didUpdateWidget(covariant TaskSwitcherStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
      _syncPreviews();
    }
    if (widget.open && !_active) {
      _startOpening();
    } else if (!widget.open && _active) {
      _resetNow();
    }
  }

  @override
  void dispose() {
    if (widget.controller.taskSwitcherOpen) {
      widget.controller.taskSwitcherOpen = false;
    }
    HardwareKeyboard.instance.removeHandler(_handleKey);
    widget.controller.removeListener(_handleControllerChanged);
    _refreshTimer?.cancel();
    _curve.dispose();
    _anim.dispose();
    super.dispose();
  }

  void _startOpening() {
    _active = true;
    _phase = _SwitcherPhase.entering;
    _animCardRect = null;
    widget.controller.setTaskSwitcherOpen(true);
    _syncPreviews();
    _refreshTimer ??= Timer.periodic(
      const Duration(milliseconds: 800),
      (_) => _refreshPreviews(),
    );
    _anim.stop();
    _anim.value = 0;
    _anim.forward();
  }

  void _stopRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  void _resetNow() {
    final wasOpen = _active;
    _stopRefreshTimer();
    _anim.stop();
    _anim.value = 0;
    _active = false;
    _phase = _SwitcherPhase.idle;
    _animCardRect = null;
    if (wasOpen) widget.controller.setTaskSwitcherOpen(false);
  }

  void _handleAnimStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.completed &&
        _phase == _SwitcherPhase.entering) {
      setState(() => _phase = _SwitcherPhase.open);
    } else if (status == AnimationStatus.dismissed &&
        (_phase == _SwitcherPhase.dismissing ||
            _phase == _SwitcherPhase.expanding)) {
      _stopRefreshTimer();
      widget.controller.setTaskSwitcherOpen(false);
      setState(() {
        _active = false;
        _phase = _SwitcherPhase.idle;
        _animCardRect = null;
      });
      widget.onClosed();
    }
  }

  void _handleControllerChanged() {
    if (!mounted) return;
    _syncPreviews();
    if (_active &&
        widget.controller.sessions.isEmpty &&
        _phase != _SwitcherPhase.dismissing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) dismiss();
      });
    }
    setState(() {});
  }

  SessionInfo? _disconnectedTarget() {
    final controller = widget.controller;
    final hovered = _hoveredSessionId == null
        ? null
        : controller.sessionById(_hoveredSessionId);
    if (hovered != null && isSessionDisconnected(hovered)) return hovered;
    final active = controller.focusedSession;
    if (active != null && isSessionDisconnected(active)) return active;
    return null;
  }

  bool _handleKey(KeyEvent event) {
    if (!_active || _phase != _SwitcherPhase.open) return false;
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      dismiss();
      return true;
    }
    final target = _disconnectedTarget();
    if (target == null) return false;
    final keyboard = HardwareKeyboard.instance;
    final plain =
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isMetaPressed;
    if (plain && event.logicalKey == LogicalKeyboardKey.keyR) {
      unawaited(widget.controller.reconnect(target.id));
      return true;
    }
    if (plain &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      unawaited(_closeSession(target.id));
      return true;
    }
    return false;
  }

  void _syncPreviews() {
    final controller = widget.controller;
    final ids = controller.sessions.map((s) => s.id).toSet();
    _cardKeys.removeWhere((id, _) => !ids.contains(id));
    _terminalFrames.removeWhere((id, _) => !ids.contains(id));
    _terminalRevisions.removeWhere((id, _) => !ids.contains(id));
    _fileFrames.removeWhere((id, _) => !ids.contains(id));
    for (final session in controller.sessions) {
      _cardKeys.putIfAbsent(session.id, GlobalKey.new);
      if (session.kind == 'terminal') {
        if (!_terminalFrames.containsKey(session.id)) {
          final frame = controller.bridge.terminalFrame(session.id);
          if (frame != null) {
            _terminalFrames[session.id] = frame;
            _terminalRevisions[session.id] =
                controller.terminalRevisions[session.id] ?? 0;
          }
        }
      } else if (!_fileFrames.containsKey(session.id)) {
        final frame = controller.bridge.filesFrame(session.id);
        if (frame != null) _fileFrames[session.id] = frame;
      }
    }
  }

  void _refreshPreviews() {
    if (!mounted || !_active || _phase != _SwitcherPhase.open) return;
    final controller = widget.controller;
    var changed = false;
    for (final session in controller.sessions) {
      if (session.kind != 'terminal') continue;
      final revision = controller.terminalRevisions[session.id] ?? 0;
      if (!_terminalFrames.containsKey(session.id) ||
          revision != _terminalRevisions[session.id]) {
        final frame = controller.bridge.terminalFrame(session.id);
        if (frame != null) {
          _terminalFrames[session.id] = frame;
          _terminalRevisions[session.id] = revision;
          changed = true;
        }
      }
    }
    if (changed && mounted && _phase == _SwitcherPhase.open) {
      setState(() {});
    }
  }

  Rect? _cardRect(String id) {
    final cardContext = _cardKeys[id]?.currentContext;
    final rootBox = _rootKey.currentContext?.findRenderObject() as RenderBox?;
    final cardBox = cardContext?.findRenderObject() as RenderBox?;
    if (cardBox == null || rootBox == null || !cardBox.hasSize) return null;
    final topLeft = rootBox.globalToLocal(cardBox.localToGlobal(Offset.zero));
    return topLeft & cardBox.size;
  }

  void dismiss() {
    if (!_active ||
        _phase == _SwitcherPhase.dismissing ||
        _phase == _SwitcherPhase.expanding) {
      return;
    }
    _stopRefreshTimer();
    final activeId = widget.controller.activeSessionId;
    final rect = activeId == null ? null : _cardRect(activeId);
    setState(() {
      _phase = _SwitcherPhase.dismissing;
      if (rect != null) _animCardRect = rect;
    });
    _anim.reverse();
  }

  Future<void> _selectSession(String id) async {
    if (!_active || _phase != _SwitcherPhase.open) return;
    final rect = _cardRect(id);
    if (rect == null) return;
    _stopRefreshTimer();
    setState(() {
      _phase = _SwitcherPhase.expanding;
      _animCardRect = rect;
    });
    if (id != widget.controller.activeSessionId) {
      await widget.controller.focusSession(id);
      if (!mounted) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    if (_phase == _SwitcherPhase.expanding) _anim.reverse();
  }

  void _requestClose(String id) {
    unawaited(_closeSession(id));
  }

  Future<void> _closeSession(String id) async {
    await widget.controller.closeSession(id);
    if (!mounted) return;
    if (widget.controller.sessions.isEmpty) dismiss();
  }

  Widget _previewFor(SessionInfo session, AppController controller) {
    if (session.kind == 'files') {
      return _FilesThumbnail(frame: _fileFrames[session.id]);
    }
    final frame = _terminalFrames[session.id];
    final profile = controller.profileById(session.profileId);
    if (frame == null || profile == null) {
      return ColoredBox(
        color: Color(profile?.theme.bg ?? 0xFF1E1E1E),
        child: const Center(
          child: Icon(Icons.terminal_outlined, color: Colors.white54, size: 28),
        ),
      );
    }
    return CustomPaint(
      painter: _TerminalThumbnailPainter(frame: frame, theme: profile.theme),
      child: const SizedBox.expand(),
    );
  }

  Widget _buildGrid(
    BuildContext context,
    _SwitcherGridLayout layout,
    List<SessionInfo> sessions,
    AppController controller,
  ) {
    final activeId = controller.activeSessionId;
    final showClose = controller.canCloseSession;
    return Padding(
      padding: EdgeInsets.all(layout.padding),
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (layout.height - layout.padding * 2).clamp(
              0.0,
              double.infinity,
            ),
          ),
          child: Center(
            child: Wrap(
              alignment: WrapAlignment.center,
              runAlignment: WrapAlignment.center,
              spacing: layout.gap,
              runSpacing: layout.gap,
              children: [
                for (final session in sessions)
                  SizedBox(
                    width: layout.cardWidth,
                    height: layout.cardHeight,
                    child: _TaskCard(
                      key: _cardKeys[session.id],
                      controller: controller,
                      session: session,
                      active: session.id == activeId,
                      showClose: showClose,
                      preview: _previewFor(session, controller),
                      onTap: () => _selectSession(session.id),
                      onClose: () => _requestClose(session.id),
                      onReconnect: () =>
                          unawaited(controller.reconnect(session.id)),
                      onSecondaryTapDown: (details) => unawaited(
                        showAnchoredMenuActionsAt(
                          context,
                          globalPosition: details.globalPosition,
                          menuWidth: 170,
                          entries: _activeSessionMenuEntries(
                            controller,
                            session,
                          ),
                        ),
                      ),
                      onHoverChanged: (hovered) {
                        if (hovered) {
                          _hoveredSessionId = session.id;
                        } else if (_hoveredSessionId == session.id) {
                          _hoveredSessionId = null;
                        }
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final sessions = controller.sessions;
    return LayoutBuilder(
      builder: (context, constraints) {
        final fullRect = Offset.zero & constraints.biggest;
        final layout = _SwitcherGridLayout.compute(
          constraints.maxWidth,
          constraints.maxHeight,
          sessions.length,
        );
        if (_active &&
            _phase == _SwitcherPhase.entering &&
            _animCardRect == null) {
          final activeId = controller.activeSessionId;
          final index = sessions.indexWhere((s) => s.id == activeId);
          _animCardRect = index >= 0 ? layout.cardRect(index) : fullRect;
        }
        final grid = _buildGrid(context, layout, sessions, controller);
        final workspaceLayer = AnimatedBuilder(
          animation: _curve,
          builder: (context, child) {
            final t = _active ? _curve.value.clamp(0.0, 1.0) : 0.0;
            final target = _animCardRect ?? fullRect;
            final clipRect = Rect.lerp(fullRect, target, t)!;
            final sx = fullRect.width == 0
                ? 1.0
                : target.width / fullRect.width;
            final sy = fullRect.height == 0
                ? 1.0
                : target.height / fullRect.height;
            final cover = sx > sy ? sx : sy;
            final scale = 1 + (cover - 1) * t;
            final tx =
                target.left + (target.width - fullRect.width * cover) / 2;
            final ty =
                target.top + (target.height - fullRect.height * cover) / 2;
            final offset = Offset(tx * t, ty * t);
            final opacity = !_active
                ? 1.0
                : t < .86
                ? 1.0
                : (1.0 - (t - .86) / .14).clamp(0.0, 1.0);
            final matrix = Matrix4.identity()
              ..setEntry(0, 0, scale)
              ..setEntry(1, 1, scale)
              ..setEntry(0, 3, offset.dx)
              ..setEntry(1, 3, offset.dy);
            final clipping = _active && t > 0;
            return Opacity(
              opacity: opacity,
              child: ClipPath(
                clipper: clipping
                    ? _SwitcherWorkspaceClipper(clipRect, 12 * t)
                    : null,
                clipBehavior: clipping ? Clip.antiAlias : Clip.none,
                child: Transform(
                  transform: matrix,
                  alignment: Alignment.topLeft,
                  child: child,
                ),
              ),
            );
          },
          child: RepaintBoundary(child: widget.child),
        );
        return Stack(
          key: _rootKey,
          fit: StackFit.expand,
          children: [
            if (_active)
              Positioned.fill(
                key: const ValueKey('switcher-overlay'),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (_phase == _SwitcherPhase.open) dismiss();
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedBuilder(
                        animation: _curve,
                        builder: (context, _) {
                          final t = Curves.easeOut.transform(
                            ((_active ? _curve.value : 0.0).clamp(0.0, 1.0) *
                                    1.7)
                                .clamp(0.0, 1.0),
                          );
                          return Opacity(
                            opacity: t,
                            child: ColoredBox(
                              color: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerLowest,
                            ),
                          );
                        },
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          ignoring: _phase != _SwitcherPhase.open,
                          child: AnimatedBuilder(
                            animation: _curve,
                            builder: (context, child) {
                              final t = _curve.value.clamp(0.0, 1.0);
                              final opacity = Curves.easeOut.transform(
                                ((t - 0.12) / 0.88).clamp(0.0, 1.0),
                              );
                              return Opacity(
                                opacity: opacity,
                                child: Transform.scale(
                                  scale:
                                      0.96 + 0.04 * Curves.easeOut.transform(t),
                                  child: child,
                                ),
                              );
                            },
                            child: grid,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Positioned.fill(
              key: const ValueKey('workspace-layer'),
              child: IgnorePointer(ignoring: _active, child: workspaceLayer),
            ),
          ],
        );
      },
    );
  }
}

class _TaskCard extends StatefulWidget {
  const _TaskCard({
    super.key,
    required this.controller,
    required this.session,
    required this.preview,
    required this.active,
    required this.showClose,
    this.onTap,
    this.onClose,
    this.onReconnect,
    this.onSecondaryTapDown,
    this.onHoverChanged,
  });

  final AppController controller;
  final SessionInfo session;
  final Widget preview;
  final bool active;
  final bool showClose;
  final VoidCallback? onTap;
  final VoidCallback? onClose;
  final VoidCallback? onReconnect;
  final GestureTapDownCallback? onSecondaryTapDown;
  final ValueChanged<bool>? onHoverChanged;

  @override
  State<_TaskCard> createState() => _TaskCardState();
}

class _TaskCardState extends State<_TaskCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final session = widget.session;
    final l10n = widget.controller.l10n;
    final active = widget.active;
    final highlighted = active || _hover;
    final stateColor = session.state == 'connected'
        ? const Color(0xFF3FB27F)
        : session.state == 'connecting'
        ? const Color(0xFFD99A2B)
        : scheme.error;
    final kindColor = session.kind == 'files'
        ? scheme.primary
        : connectionColor(context, session.connType);
    final disconnected = isSessionDisconnected(session);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hover = true);
        widget.onHoverChanged?.call(true);
      },
      onExit: (_) {
        setState(() => _hover = false);
        widget.onHoverChanged?.call(false);
      },
      child: Material(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: highlighted ? 4 : 1,
        shadowColor: Colors.black.withValues(alpha: .24),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: active
                ? scheme.primary
                : highlighted
                ? scheme.outline.withValues(alpha: .65)
                : scheme.outlineVariant.withValues(alpha: .65),
            width: active ? 1.8 : 1,
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: InkWell(
                onTap: widget.onTap,
                onSecondaryTapDown: widget.onSecondaryTapDown,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          widget.preview,
                          if (disconnected)
                            DisconnectedSessionOverlay(
                              compact: true,
                              onReconnect: widget.onReconnect ?? () {},
                              onClose: widget.onClose ?? () {},
                              onSecondaryTapDown: widget.onSecondaryTapDown,
                            ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.fromLTRB(9, 7, 9, 8),
                      color: scheme.surfaceContainerHigh,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Icon(
                                session.kind == 'files'
                                    ? Icons.folder_outlined
                                    : connectionIcon(session.connType),
                                size: 14,
                                color: kindColor,
                              ),
                              const SizedBox(width: 5),
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: stateColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  session.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (active) ...[
                                const SizedBox(width: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.primary,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    l10n.t('task_switcher_current'),
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onPrimary,
                                    ),
                                  ),
                                ),
                              ],
                              if (session.unread > 0) ...[
                                const SizedBox(width: 4),
                                Badge(label: Text('${session.unread}')),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            disconnected
                                ? l10n.t('disconnected')
                                : (session.cwd ?? session.connType),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: scheme.onSurfaceVariant,
                              fontFamily: session.kind == 'terminal'
                                  ? 'RsTerminalMono'
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.showClose)
              Positioned(
                top: 6,
                right: 6,
                child: Tooltip(
                  message: l10n.t('close'),
                  child: Material(
                    color: Colors.black.withValues(alpha: .5),
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: widget.onClose,
                      child: const SizedBox(
                        width: 26,
                        height: 26,
                        child: Icon(Icons.close, size: 15, color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TerminalThumbnailPainter extends CustomPainter {
  const _TerminalThumbnailPainter({required this.frame, required this.theme});

  final TerminalFrame frame;
  final ThemeColors theme;

  bool _rowHasContent(int row) {
    for (var col = 0; col < frame.cols; col++) {
      final cell = _cellAt(row, col);
      if (cell == null) break;
      if (cell.flags & 0x80 != 0) continue;
      if (cell.code != 0 && cell.code != 32) return true;
    }
    return false;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Color(theme.bg));
    if (frame.cols <= 0 || frame.rows <= 0 || frame.cells.isEmpty) return;
    final fontSize = size.height < 72 ? 7.0 : 8.5;
    final lineHeight = fontSize * 1.28;
    final charWidth = fontSize * 0.64;
    final maxLines = (size.height / lineHeight).floor().clamp(1, frame.rows);
    final maxChars = (size.width / charWidth).floor().clamp(1, frame.cols);
    final rows = <int>[];
    for (var row = 0; row < frame.rows; row++) {
      if (_rowHasContent(row)) rows.add(row);
    }
    if (rows.isEmpty) return;
    final visible = rows.length > maxLines
        ? rows.sublist(rows.length - maxLines)
        : rows;
    final cache = <String, TextPainter>{};
    for (var line = 0; line < visible.length; line++) {
      final row = visible[line];
      final y = line * lineHeight;
      var col = 0;
      while (col < maxChars) {
        TerminalCellData? cell = _cellAt(row, col);
        if (cell == null) break;
        if (cell.code == 0 || cell.code == 32 || (cell.flags & 0x80 != 0)) {
          col++;
          continue;
        }
        final fg = cell.fg;
        final flags = cell.flags & 0x7F;
        final start = col;
        final buffer = StringBuffer();
        while (col < maxChars) {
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
          fontFamily: 'RsTerminalMono',
          fontSize: fontSize,
          height: 1,
          color: Color(fg),
          fontWeight: flags & 1 != 0 ? FontWeight.w700 : FontWeight.w400,
          fontStyle: flags & 2 != 0 ? FontStyle.italic : FontStyle.normal,
        );
        final key = '$fg|$flags';
        final tp = cache.putIfAbsent(
          key,
          () => TextPainter(textDirection: TextDirection.ltr, maxLines: 1),
        );
        tp.text = TextSpan(text: buffer.toString(), style: style);
        tp.layout();
        tp.paint(canvas, Offset(start * charWidth, y));
      }
    }
  }

  TerminalCellData? _cellAt(int row, int col) {
    final index = row * frame.cols + col;
    if (index < 0 || index >= frame.cells.length) return null;
    return frame.cells[index];
  }

  @override
  bool shouldRepaint(covariant _TerminalThumbnailPainter old) {
    return old.frame.revision != frame.revision ||
        old.frame.rows != frame.rows ||
        old.frame.cols != frame.cols ||
        old.theme.bg != theme.bg;
  }
}

class _FilesThumbnail extends StatelessWidget {
  const _FilesThumbnail({required this.frame});

  final FileManagerFrame? frame;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final current = frame;
    if (current == null) {
      return ColoredBox(
        color: scheme.surfaceContainerLow,
        child: Center(
          child: Icon(
            Icons.folder_open_outlined,
            color: scheme.onSurfaceVariant,
            size: 28,
          ),
        ),
      );
    }
    final panes = current.panes.take(2).toList();
    return ColoredBox(
      color: scheme.surfaceContainerLow,
      child: Row(
        children: [
          for (var i = 0; i < panes.length; i++) ...[
            if (i > 0) Container(width: 1, color: scheme.outlineVariant),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(7, 24, 7, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          panes[i].pane == 'remote'
                              ? Icons.cloud_outlined
                              : Icons.folder_outlined,
                          size: 11,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            panes[i].cwd,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9.5,
                              color: scheme.onSurfaceVariant,
                              fontFamily: 'RsTerminalMono',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    for (final entry in panes[i].entries.take(4))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Row(
                          children: [
                            Icon(
                              entry.isDir
                                  ? Icons.folder_outlined
                                  : Icons.insert_drive_file_outlined,
                              size: 10,
                              color: entry.isDir
                                  ? const Color(0xFFD99A2B)
                                  : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                entry.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 9.5),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
