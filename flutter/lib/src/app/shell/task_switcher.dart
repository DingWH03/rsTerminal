part of '../shell.dart';

const Duration _kSwitcherEnterDuration = kMotionSlow;
const Duration _kSwitcherReverseDuration = kMotionNormal;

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

  double get contentHeight {
    final rows = count <= 0 ? 0 : (count / columns).ceil();
    final gridHeight = rows <= 0 ? 0.0 : rows * cardHeight + (rows - 1) * gap;
    return math.max(height, gridHeight + padding * 2);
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
  final GlobalKey _workspaceBoundaryKey = GlobalKey();
  final GlobalKey _gridStackKey = GlobalKey();
  final ScrollController _gridScroll = ScrollController();
  final Map<String, GlobalKey> _cardKeys = {};
  final Map<String, GlobalKey> _previewKeys = {};
  final Map<String, ui.Image> _previewSnapshots = {};
  final Map<String, TerminalFrame> _terminalFrames = {};
  final Map<String, int> _terminalRevisions = {};
  final Map<String, FileManagerFrame> _fileFrames = {};
  final Set<String> _loadingTerminalFrames = {};
  final Set<String> _loadingFileFrames = {};
  Timer? _refreshTimer;
  bool _active = false;
  bool _reduceMotion = false;
  _SwitcherPhase _phase = _SwitcherPhase.idle;
  Rect? _animCardRect;
  String? _targetSessionId;
  bool _selecting = false;
  _SwitcherGridLayout? _activeGridLayout;
  String? _dragSessionId;
  List<String>? _dragOrderIds;
  int? _dragStartIndex;
  Offset? _dragPointerGlobal;
  Timer? _dragAutoScrollTimer;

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
      curve: kMotionCurve,
      reverseCurve: kMotionReverseCurve,
    );
    _anim.addStatusListener(_handleAnimStatus);
    widget.controller.addListener(_handleControllerChanged);
    HardwareKeyboard.instance.addHandler(_handleKey);
    _syncPreviews();
    if (widget.open) unawaited(_startOpening());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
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
      unawaited(_startOpening());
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
    _dragAutoScrollTimer?.cancel();
    _releaseInactivePreviewFrames();
    _gridScroll.dispose();
    _curve.dispose();
    _anim.dispose();
    super.dispose();
  }

  Future<void> _startOpening() async {
    if (_active) return;
    _active = true;
    _phase = _SwitcherPhase.entering;
    _animCardRect = null;
    _targetSessionId = null;
    widget.controller.setTaskSwitcherOpen(true);
    _syncPreviews();
    _refreshTimer ??= Timer.periodic(
      const Duration(milliseconds: 800),
      (_) => _refreshPreviews(),
    );
    _anim.stop();
    _anim.value = 0;
    if (_reduceMotion) {
      _anim.value = 0;
      if (mounted) {
        setState(() => _phase = _SwitcherPhase.open);
      }
      return;
    }
    // Capture the live workspace before it starts shrinking so the active task
    // card morphs from an exact snapshot (especially important for the file
    // manager, whose real toolbar/layout differs from the static fallback).
    await WidgetsBinding.instance.endOfFrame;
    await _revealSession(widget.controller.activeSessionId, animate: false);
    await _captureActiveSnapshot();
    if (!mounted || !_active || _phase != _SwitcherPhase.entering) return;
    final activeId = widget.controller.activeSessionId;
    final previewRect = activeId == null ? null : _previewRect(activeId);
    if (previewRect != null) {
      setState(() => _animCardRect = previewRect);
    }
    _anim.forward();
  }

  void _closeImmediately() {
    final wasOpen = _active;
    _stopRefreshTimer();
    _anim.stop();
    _anim.value = 0;
    _active = false;
    _phase = _SwitcherPhase.idle;
    _animCardRect = null;
    _targetSessionId = null;
    _selecting = false;
    _clearDragState();
    _releaseInactivePreviewFrames();
    if (wasOpen) widget.controller.setTaskSwitcherOpen(false);
    if (mounted) setState(() {});
    widget.onClosed();
  }

  Future<void> _revealSession(String? id, {bool animate = true}) async {
    if (!mounted || id == null) return;
    final sessionContext = _cardKeys[id]?.currentContext;
    if (sessionContext == null) return;
    try {
      await Scrollable.ensureVisible(
        sessionContext,
        alignment: 0.5,
        duration: animate ? const Duration(milliseconds: 160) : Duration.zero,
        curve: Curves.easeOutCubic,
      );
    } catch (_) {
      // The grid may have been rebuilt/dismissed during the scroll.
    }
  }

  Future<void> _captureActiveSnapshot() async {
    final id = widget.controller.activeSessionId;
    if (id == null) return;
    final boundary =
        _workspaceBoundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null || !boundary.hasSize) return;
    try {
      final image = await boundary.toImage(pixelRatio: 1.0);
      if (!mounted || !_active) {
        image.dispose();
        return;
      }
      final old = _previewSnapshots.remove(id);
      old?.dispose();
      _previewSnapshots[id] = image;
      while (_previewSnapshots.length > 8) {
        final oldest = _previewSnapshots.keys.first;
        _previewSnapshots.remove(oldest)?.dispose();
      }
      _publishClientMemoryStats();
      if (mounted && _active && _phase == _SwitcherPhase.entering) {
        setState(() {});
      }
    } catch (_) {
      // Snapshot is an optimization; fall back to generated thumbnails.
    }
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
    _targetSessionId = null;
    _selecting = false;
    _clearDragState();
    _releaseInactivePreviewFrames();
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
      _clearDragState();
      _releaseInactivePreviewFrames();
      setState(() {
        _active = false;
        _phase = _SwitcherPhase.idle;
        _animCardRect = null;
        _targetSessionId = null;
      });
      widget.onClosed();
    }
  }

  void _handleControllerChanged() {
    if (!mounted || !_active) return;
    final order = _dragOrderIds;
    if (order != null) {
      final currentIds = widget.controller.sessions
          .map((s) => s.id)
          .toList(growable: false);
      final kept = <String>[
        for (final id in order)
          if (currentIds.contains(id)) id,
      ];
      for (final id in currentIds) {
        if (!kept.contains(id)) kept.add(id);
      }
      _dragOrderIds = kept;
      final dragId = _dragSessionId;
      if (dragId != null && !kept.contains(dragId)) {
        _clearDragState();
      }
    }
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

  bool _handleKey(KeyEvent event) {
    if (!_active) return false;
    if (event is KeyDownEvent && _phase == _SwitcherPhase.open) {
      if (event.logicalKey == LogicalKeyboardKey.escape ||
          AppShortcutRegistry.instance.matchesAction(
            'app.toggleTaskSwitcher',
            event,
          )) {
        dismiss();
      }
    }
    // The switcher is modal: never let keys typed while it is open leak
    // through to the terminal or trigger workspace shortcuts behind it.
    return true;
  }

  void _syncPreviews() {
    final controller = widget.controller;
    final ids = controller.sessions.map((s) => s.id).toSet();
    _cardKeys.removeWhere((id, _) => !ids.contains(id));
    _previewKeys.removeWhere((id, _) => !ids.contains(id));
    _terminalFrames.removeWhere((id, _) => !ids.contains(id));
    _terminalRevisions.removeWhere((id, _) => !ids.contains(id));
    _fileFrames.removeWhere((id, _) => !ids.contains(id));
    _previewSnapshots.removeWhere((id, image) {
      if (ids.contains(id)) return false;
      image.dispose();
      return true;
    });
    for (final session in controller.sessions) {
      _cardKeys.putIfAbsent(session.id, GlobalKey.new);
      _previewKeys.putIfAbsent(session.id, GlobalKey.new);
      if (!_active) continue;
      if (session.kind == 'terminal') {
        if (!_terminalFrames.containsKey(session.id)) {
          unawaited(
            _loadTerminalPreview(
              session.id,
              controller.terminalRevisions[session.id] ?? 0,
            ),
          );
        }
      } else if (!_fileFrames.containsKey(session.id)) {
        unawaited(_loadFilePreview(session.id));
      }
    }
    _publishClientMemoryStats();
  }

  void _releaseInactivePreviewFrames() {
    _terminalFrames.clear();
    _terminalRevisions.clear();
    _fileFrames.clear();
    for (final image in _previewSnapshots.values) {
      image.dispose();
    }
    _previewSnapshots.clear();
    _publishClientMemoryStats();
  }

  void _publishClientMemoryStats() {
    var terminalCells = 0;
    for (final frame in _terminalFrames.values) {
      terminalCells += frame.cells.length;
    }
    var fileEntries = 0;
    for (final frame in _fileFrames.values) {
      for (final pane in frame.panes) {
        fileEntries += pane.entries.length;
      }
    }
    ClientMemoryDiagnostics.updateTaskSwitcher(
      terminalFrames: _terminalFrames.length,
      fileFrames: _fileFrames.length,
      snapshots: _previewSnapshots.length,
      terminalCells: terminalCells,
      fileEntries: fileEntries,
    );
  }

  Future<void> _loadTerminalPreview(String id, int revision) async {
    if (!_loadingTerminalFrames.add(id)) return;
    try {
      final frame = await widget.controller.bridge.terminalFrameAsync(id);
      if (!mounted || frame == null || !_active) return;
      if (!widget.controller.sessions.any((s) => s.id == id)) return;
      _terminalFrames[id] = frame;
      _terminalRevisions[id] = revision;
      _publishClientMemoryStats();
      if (_active && _phase == _SwitcherPhase.open) setState(() {});
    } catch (_) {
    } finally {
      _loadingTerminalFrames.remove(id);
    }
  }

  Future<void> _loadFilePreview(String id) async {
    if (!_loadingFileFrames.add(id)) return;
    try {
      final frame = await widget.controller.bridge.filesFrame(id);
      if (!mounted || frame == null || !_active) return;
      if (!widget.controller.sessions.any((s) => s.id == id)) return;
      _fileFrames[id] = frame;
      _publishClientMemoryStats();
      if (_active && _phase == _SwitcherPhase.open) setState(() {});
    } catch (_) {
    } finally {
      _loadingFileFrames.remove(id);
    }
  }

  void _refreshPreviews() {
    if (!mounted || !_active || _phase != _SwitcherPhase.open) return;
    final controller = widget.controller;
    for (final session in controller.sessions) {
      if (session.kind != 'terminal') continue;
      final revision = controller.terminalRevisions[session.id] ?? 0;
      if (!_terminalFrames.containsKey(session.id) ||
          revision != _terminalRevisions[session.id]) {
        unawaited(_loadTerminalPreview(session.id, revision));
      }
    }
  }

  Rect? _previewRect(String id) {
    final previewContext = _previewKeys[id]?.currentContext;
    final rootBox = _rootKey.currentContext?.findRenderObject() as RenderBox?;
    final previewBox = previewContext?.findRenderObject() as RenderBox?;
    if (previewBox == null || rootBox == null || !previewBox.hasSize) {
      return null;
    }
    final topLeft = rootBox.globalToLocal(
      previewBox.localToGlobal(Offset.zero),
    );
    return topLeft & previewBox.size;
  }

  void dismiss() {
    if (!_active ||
        _phase == _SwitcherPhase.dismissing ||
        _phase == _SwitcherPhase.expanding) {
      return;
    }
    _clearDragState();
    if (_reduceMotion) {
      _closeImmediately();
      return;
    }
    _stopRefreshTimer();
    final activeId = widget.controller.activeSessionId;
    final rect = activeId == null ? null : _previewRect(activeId);
    setState(() {
      _phase = _SwitcherPhase.dismissing;
      _targetSessionId = null;
      if (rect != null) _animCardRect = rect;
    });
    _anim.reverse();
  }

  Future<void> _selectSession(String id) async {
    if (!_active ||
        _phase != _SwitcherPhase.open ||
        _selecting ||
        id == _targetSessionId) {
      return;
    }
    final rect = _previewRect(id);
    if (rect == null) return;
    _selecting = true;
    _stopRefreshTimer();
    try {
      if (id != widget.controller.activeSessionId) {
        await widget.controller.focusSession(id);
        if (!mounted) return;
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
      }
      if (!_active || _phase != _SwitcherPhase.open) return;
      if (_reduceMotion) {
        _closeImmediately();
        return;
      }
      setState(() {
        _phase = _SwitcherPhase.expanding;
        _animCardRect = rect;
        _targetSessionId = id;
      });
      _anim.reverse();
    } finally {
      _selecting = false;
    }
  }

  void _requestClose(String id) {
    unawaited(_closeSession(id));
  }

  Future<void> _closeSession(String id) async {
    await widget.controller.closeSession(id);
    if (!mounted) return;
    if (widget.controller.sessions.isEmpty) dismiss();
  }

  void _clearDragState() {
    _dragAutoScrollTimer?.cancel();
    _dragAutoScrollTimer = null;
    _dragSessionId = null;
    _dragOrderIds = null;
    _dragStartIndex = null;
    _dragPointerGlobal = null;
  }

  List<SessionInfo> _orderedSessions(List<SessionInfo> sessions) {
    final order = _dragOrderIds;
    if (order == null) return sessions;
    final byId = {for (final session in sessions) session.id: session};
    final result = <SessionInfo>[];
    final seen = <String>{};
    for (final id in order) {
      final session = byId[id];
      if (session != null && seen.add(id)) result.add(session);
    }
    for (final session in sessions) {
      if (seen.add(session.id)) result.add(session);
    }
    return result;
  }

  void _startReorderDrag(String id) {
    if (!mounted || _phase != _SwitcherPhase.open) return;
    final order = widget.controller.sessions
        .map((session) => session.id)
        .toList(growable: false);
    final start = order.indexOf(id);
    if (start < 0) return;
    final reduceMotion = _reduceMotion;
    setState(() {
      _dragSessionId = id;
      _dragOrderIds = order;
      _dragStartIndex = start;
      _dragPointerGlobal = null;
    });
    if (!reduceMotion) {
      HapticFeedback.mediumImpact();
    }
    _dragAutoScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _autoScrollDuringDrag(),
    );
  }

  void _updateReorderDrag(Offset globalPosition) {
    _dragPointerGlobal = globalPosition;
    final order = _dragOrderIds;
    final dragId = _dragSessionId;
    final layout = _activeGridLayout;
    if (order == null || dragId == null || layout == null) return;
    final box = _gridStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final local = box.globalToLocal(globalPosition);
    var target = -1;
    var best = double.infinity;
    for (var i = 0; i < order.length; i++) {
      final rect = layout.cardRect(i);
      if (rect.contains(local)) {
        target = i;
        break;
      }
      final distance = (rect.center - local).distanceSquared;
      if (distance < best) {
        best = distance;
        target = i;
      }
    }
    if (target < 0) return;
    final from = order.indexOf(dragId);
    if (from < 0 || from == target) return;
    final next = List<String>.of(order);
    next.removeAt(from);
    next.insert(target, dragId);
    setState(() => _dragOrderIds = next);
    if (!_reduceMotion) {
      HapticFeedback.selectionClick();
    }
  }

  void _autoScrollDuringDrag() {
    if (!mounted || _dragSessionId == null || !_gridScroll.hasClients) return;
    final pointer = _dragPointerGlobal;
    if (pointer == null) return;
    final rootBox = _rootKey.currentContext?.findRenderObject() as RenderBox?;
    if (rootBox == null || !rootBox.hasSize) return;
    final local = rootBox.globalToLocal(pointer);
    const edge = 52.0;
    double delta = 0;
    if (local.dy < edge) {
      delta = -10;
    } else if (local.dy > rootBox.size.height - edge) {
      delta = 10;
    }
    if (delta == 0) return;
    final position = _gridScroll.position;
    final next = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (next == position.pixels) return;
    _gridScroll.jumpTo(next);
  }

  void _finishReorderDrag(String id) {
    final order = _dragOrderIds;
    final finalIndex = order?.indexOf(id) ?? -1;
    final startIndex = _dragStartIndex;
    final changed =
        finalIndex >= 0 && startIndex != null && finalIndex != startIndex;
    _clearDragState();
    if (mounted) setState(() {});
    if (changed) {
      unawaited(widget.controller.reorderSession(id, finalIndex));
    }
  }

  Widget _dragFeedback(
    BuildContext context,
    Size size,
    SessionInfo session,
    AppController controller,
    Widget preview,
  ) {
    return SizedBox(
      width: size.width,
      height: size.height,
      child: Transform.scale(
        scale: 1.03,
        child: _TaskCard(
          controller: controller,
          session: session,
          number: session.number,
          active: session.id == controller.activeSessionId,
          showClose: false,
          preview: preview,
        ),
      ),
    );
  }

  Widget _previewFor(SessionInfo session, AppController controller) {
    final snapshot = _previewSnapshots[session.id];
    if (snapshot != null) {
      return RawImage(
        image: snapshot,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        filterQuality: FilterQuality.medium,
      );
    }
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
    String? hiddenCardId,
  ) {
    final activeId = controller.activeSessionId;
    final showClose = controller.canCloseSession;
    final duration = _reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 180);
    Widget buildCard(int index) {
      final session = sessions[index];
      final rect = layout.cardRect(index);
      final hidden = session.id == hiddenCardId;
      final dragging = session.id == _dragSessionId;
      final preview = _previewFor(session, controller);
      return AnimatedPositioned(
        key: _cardKeys[session.id],
        duration: duration,
        curve: kMotionCurve,
        left: rect.left,
        top: rect.top,
        width: rect.width,
        height: rect.height,
        child: Opacity(
          opacity: hidden ? 0 : 1,
          child: IgnorePointer(
            ignoring: hidden,
            child: AnimatedOpacity(
              opacity: dragging ? .25 : 1,
              duration: duration,
              child: LongPressDraggable<String>(
                data: session.id,
                delay: const Duration(milliseconds: 320),
                hapticFeedbackOnStart: false,
                maxSimultaneousDrags: 1,
                onDragStarted: () => _startReorderDrag(session.id),
                onDragUpdate: (details) =>
                    _updateReorderDrag(details.globalPosition),
                onDragEnd: (_) => _finishReorderDrag(session.id),
                feedback: _dragFeedback(
                  context,
                  rect.size,
                  session,
                  controller,
                  preview,
                ),
                child: _TaskCard(
                  previewKey: _previewKeys[session.id]!,
                  controller: controller,
                  session: session,
                  number: session.number,
                  active: session.id == activeId,
                  showClose: showClose,
                  preview: preview,
                  onTap: () => _selectSession(session.id),
                  onClose: () => _requestClose(session.id),
                  onSecondaryTapDown: (details) => unawaited(
                    showAnchoredMenuActionsAt(
                      context,
                      globalPosition: details.globalPosition,
                      menuWidth: 170,
                      entries: _activeSessionMenuEntries(
                        controller,
                        session,
                        controller.sessions,
                        includeCloseActions: false,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      controller: _gridScroll,
      physics: _dragSessionId != null
          ? const NeverScrollableScrollPhysics()
          : null,
      child: SizedBox(
        width: layout.width,
        height: layout.contentHeight,
        child: Stack(
          key: _gridStackKey,
          clipBehavior: Clip.none,
          children: [for (var i = 0; i < sessions.length; i++) buildCard(i)],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final sessions = _orderedSessions(controller.sessions);
    return LayoutBuilder(
      builder: (context, constraints) {
        final fullRect = Offset.zero & constraints.biggest;
        final layout = _SwitcherGridLayout.compute(
          constraints.maxWidth,
          constraints.maxHeight,
          sessions.length,
        );
        if (_active) _activeGridLayout = layout;
        final hiddenCardId = !_active
            ? null
            : _phase == _SwitcherPhase.entering ||
                  _phase == _SwitcherPhase.dismissing
            ? controller.activeSessionId
            : _phase == _SwitcherPhase.expanding
            ? _targetSessionId
            : null;
        final grid = _active
            ? _buildGrid(
                context,
                layout,
                sessions,
                controller,
                hiddenCardId,
              )
            : const SizedBox.shrink();
        final workspaceLayer = AnimatedBuilder(
          animation: _curve,
          builder: (context, child) {
            if (_active && _phase == _SwitcherPhase.open) {
              return const SizedBox.shrink();
            }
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
            // Align the crop to the top so task previews keep their toolbar
            // and first rows visible (matching RawImage topCenter).
            final ty = target.top;
            final offset = Offset(tx * t, ty * t);
            final matrix = Matrix4.identity()
              ..setEntry(0, 0, scale)
              ..setEntry(1, 1, scale)
              ..setEntry(0, 3, offset.dx)
              ..setEntry(1, 3, offset.dy);
            final clipping = _active && t > 0;
            return ClipPath(
              clipper: clipping
                  ? _SwitcherWorkspaceClipper(clipRect, 12 * t)
                  : null,
              clipBehavior: clipping ? Clip.antiAlias : Clip.none,
              child: Transform(
                transform: matrix,
                alignment: Alignment.topLeft,
                child: child,
              ),
            );
          },
          child: RepaintBoundary(
            key: _workspaceBoundaryKey,
            // Opaque base so transparent pages (e.g. the file manager) never
            // let the task cards underneath bleed through while shrinking or
            // expanding in the switcher animation.
            child: ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: widget.child,
            ),
          ),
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
                  child: ColoredBox(
                    color: Theme.of(context).colorScheme.surfaceContainerLowest,
                    child: IgnorePointer(
                      ignoring: _phase != _SwitcherPhase.open,
                      child: grid,
                    ),
                  ),
                ),
              ),
            // Keep the animated workspace above the task-card overlay: while
            // entering/dismissing/expanding it is the active morphing window.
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
