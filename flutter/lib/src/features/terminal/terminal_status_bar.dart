import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_tokens.dart';
import '../../rust/api/types.dart';
import '../../shared/scroll_behavior.dart';
import '../../shared/widgets.dart';

/// Slim single-line host metrics strip shown under terminal sessions.
///
/// Height is fixed at 20 logical pixels so toggling it in the View menu never
/// costs more than one terminal text line.
class TerminalStatusBar extends StatefulWidget {
  const TerminalStatusBar({super.key, required this.sessionId});

  final String sessionId;

  @override
  State<TerminalStatusBar> createState() => _TerminalStatusBarState();
}

class _TerminalStatusBarState extends State<TerminalStatusBar> {
  final ScrollController _scrollController = ScrollController();
  Timer? _timer;
  MonitorData _data = const MonitorData(available: false, history: []);
  int _revision = -1;
  bool _loaded = false;
  bool _polling = false;
  int _pollGeneration = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_poll()),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_poll());
  }

  @override
  void didUpdateWidget(covariant TerminalStatusBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionId != widget.sessionId) {
      _revision = -1;
      _loaded = false;
      _data = const MonitorData(available: false, history: []);
      _pollGeneration++;
      _polling = false;
      unawaited(_poll());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      if (e is! PointerScrollEvent) return;
      if (!_scrollController.hasClients) return;
      final delta = e.scrollDelta.dy != 0 ? e.scrollDelta.dy : e.scrollDelta.dx;
      if (delta == 0) return;
      final pos = _scrollController.position;
      final next = (pos.pixels + delta).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if (next != pos.pixels) _scrollController.jumpTo(next);
      e.respond(allowPlatformDefault: false);
    });
  }

  Future<void> _poll() async {
    if (!mounted) return;
    final controller = AppScope.of(context);
    final session = controller.sessionById(widget.sessionId);
    final supportsMetrics =
        session?.connType == 'local' || session?.connType == 'ssh';
    if (!supportsMetrics) {
      _pollGeneration++;
      _polling = false;
      if (_loaded) {
        setState(() {
          _loaded = false;
          _data = const MonitorData(available: false, history: []);
        });
      }
      return;
    }
    if (_polling) return;
    final sessionId = widget.sessionId;
    final generation = _pollGeneration;
    _polling = true;
    try {
      final revision = await controller.bridge.monitorRevision(sessionId);
      if (!mounted ||
          generation != _pollGeneration ||
          widget.sessionId != sessionId) {
        return;
      }
      if (_loaded && revision == _revision) return;
      final data = await controller.bridge.monitor(sessionId);
      if (!mounted ||
          generation != _pollGeneration ||
          widget.sessionId != sessionId) {
        return;
      }
      _revision = revision;
      _loaded = true;
      if (_data == data) return;
      setState(() => _data = data);
    } catch (_) {
    } finally {
      if (generation == _pollGeneration) _polling = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final session = controller.sessionById(widget.sessionId);
    final profile = controller.profileById(session?.profileId);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    // Follow the active terminal profile instead of the Material surface
    // container so the monitor strip blends with the terminal background in
    // dark and light themes alike.
    final terminalBg = profile != null
        ? Color(profile.theme.bg)
        : scheme.surface;
    final terminalFg = profile != null
        ? Color(profile.theme.fg)
        : scheme.onSurface;
    final terminalDark =
        ThemeData.estimateBrightnessForColor(terminalBg) == Brightness.dark;
    final status = _data.available ? _data.status : null;
    final host = (status?.hostname?.isNotEmpty ?? false)
        ? status!.hostname!
        : (session?.label ?? '');
    final spans = <InlineSpan>[];
    spans.add(
      TextSpan(
        text: host,
        style: TextStyle(color: terminalFg, fontWeight: FontWeight.w600),
      ),
    );

    final colors = terminalDark ? AppColors.dark : AppColors.light;
    final cpuColor = colors.info;
    final memColor = colors.success;
    final diskColor = colors.warning;
    final uptimeColor = colors.accent;

    void addSegment(String label, String value, {Color? color}) {
      spans.add(
        TextSpan(
          text: ' | ',
          style: TextStyle(color: terminalFg.withValues(alpha: .55)),
        ),
      );
      if (label.isNotEmpty) {
        spans.add(
          TextSpan(
            text: '$label ',
            style: TextStyle(color: terminalFg.withValues(alpha: .72)),
          ),
        );
      }
      spans.add(
        TextSpan(
          text: value,
          style: TextStyle(
            color: color ?? terminalFg,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    if (status != null) {
      final cpu = status.cpuUsagePercent != null
          ? '${status.cpuUsagePercent!.toStringAsFixed(1)}%'
          : status.cpuLoad1.toStringAsFixed(2);
      addSegment(l10n.t('statusbar_cpu'), cpu, color: cpuColor);
      if (status.memTotal > BigInt.zero) {
        final ratio = status.memUsed.toDouble() / status.memTotal.toDouble();
        addSegment(
          l10n.t('statusbar_mem'),
          '${formatPercent(ratio)} ${_compactBytes(status.memUsed)}'
          '/${_compactBytes(status.memTotal)}',
          color: memColor,
        );
      }
      addSegment(
        l10n.t('statusbar_net'),
        '↓${formatRate(status.netRxBps.toDouble())} ↑${formatRate(status.netTxBps.toDouble())}',
        color: colors.accent,
      );
      final disks = status.disks.isNotEmpty
          ? status.disks
          : status.diskTotal > BigInt.zero
          ? [
              DiskStatusData(
                mount: status.diskMount ?? '/',
                total: status.diskTotal,
                avail: status.diskAvail,
              ),
            ]
          : const <DiskStatusData>[];
      for (final disk in disks) {
        if (disk.total <= BigInt.zero) continue;
        final used = disk.total - disk.avail;
        final ratio = used.toDouble() / disk.total.toDouble();
        final color = ratio >= .9
            ? colors.danger
            : ratio >= .75
            ? colors.warning
            : diskColor;
        addSegment(
          '${l10n.t('statusbar_disk')} ${disk.mount}',
          '${formatPercent(ratio)} ${_compactBytes(used)}'
              '/${_compactBytes(disk.total)}',
          color: color,
        );
      }
      if (status.uptimeSecs != null) {
        addSegment(
          l10n.t('statusbar_uptime'),
          formatUptime(status.uptimeSecs!.toInt()).replaceAll(' ', ''),
          color: uptimeColor,
        );
      }
    } else if (session?.connType == 'local' || session?.connType == 'ssh') {
      addSegment(
        '',
        l10n.t('statusbar_waiting'),
        color: terminalFg.withValues(alpha: .7),
      );
    }

    return Container(
      key: const ValueKey('terminal-status-bar'),
      width: double.infinity,
      height: 19,
      decoration: BoxDecoration(
        color: terminalBg,
        border: Border(
          top: BorderSide(color: terminalFg.withValues(alpha: .12)),
        ),
      ),
      child: ScrollConfiguration(
        behavior: const AppDragScrollBehavior(),
        child: Listener(
          onPointerSignal: _onPointerSignal,
          child: SingleChildScrollView(
            controller: _scrollController,
            scrollDirection: Axis.horizontal,
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: SizedBox(
              height: 19,
              child: Center(
                widthFactor: 1.0,
                child: Text.rich(
                  TextSpan(
                    style: TextStyle(
                      fontSize: 10.0,
                      height: 1.0,
                      fontFamily: 'RsTerminalMono',
                      color: terminalFg.withValues(alpha: .72),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    children: spans,
                  ),
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _compactBytes(BigInt value) {
  final v = value.toDouble();
  const kb = 1024.0;
  const mb = kb * 1024;
  const gb = mb * 1024;
  const tb = gb * 1024;
  if (v >= tb) return '${(v / tb).toStringAsFixed(1)}T';
  if (v >= gb) {
    final n = v / gb;
    return '${n.toStringAsFixed(n >= 10 ? 0 : 1)}G';
  }
  if (v >= mb) return '${(v / mb).toStringAsFixed(0)}M';
  if (v >= kb) return '${(v / kb).toStringAsFixed(0)}K';
  return '${value.toInt()}B';
}
