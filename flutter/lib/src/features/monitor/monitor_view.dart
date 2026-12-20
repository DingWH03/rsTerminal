import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../rust/api/types.dart';
import '../../shared/scroll_behavior.dart';
import '../../shared/widgets.dart';

class MonitorView extends StatefulWidget {
  const MonitorView({super.key});

  @override
  State<MonitorView> createState() => _MonitorViewState();
}

class _MonitorViewState extends State<MonitorView> {
  final ScrollController _scrollController = ScrollController();
  Timer? _timer;
  MonitorData _data = const MonitorData(available: false, history: []);
  String? _sessionId;
  int _revision = -1;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
    WidgetsBinding.instance.addPostFrameCallback((_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _poll() {
    if (!mounted) return;
    final controller = AppScope.of(context);
    final id = controller.activeSessionId;
    if (id == null) {
      if (_data.available) {
        setState(
          () => _data = const MonitorData(available: false, history: []),
        );
      }
      _sessionId = null;
      _revision = -1;
      _loaded = false;
      return;
    }
    final session = controller.sessionById(id);
    final supportsMetrics =
        session?.kind == 'terminal' &&
        (session?.connType == 'local' || session?.connType == 'ssh');
    if (!supportsMetrics) {
      if (_data.available) {
        setState(
          () => _data = const MonitorData(available: false, history: []),
        );
      }
      _sessionId = id;
      _revision = -1;
      _loaded = false;
      return;
    }
    if (_sessionId != id) {
      _sessionId = id;
      _revision = -1;
      _loaded = false;
    }
    try {
      final revision = controller.bridge.monitorRevision(id);
      if (_loaded && revision == _revision) return;
      final data = controller.bridge.monitor(id);
      if (!mounted) return;
      _revision = revision;
      _loaded = true;
      if (_sameMonitorData(_data, data)) return;
      setState(() => _data = data);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final session = controller.sessionById(controller.activeSessionId);
    if (session == null || session.kind != 'terminal') {
      return EmptyState(
        dense: true,
        icon: Icons.monitor_heart_outlined,
        title: l10n.t('sidebar_monitor_no_terminal'),
        hint: l10n.t('sidebar_monitor_no_terminal_hint'),
      );
    }
    final supportsMetrics =
        session.connType == 'local' || session.connType == 'ssh';
    if (!supportsMetrics) {
      return EmptyState(
        dense: true,
        icon: Icons.monitor_heart_outlined,
        title: l10n.t('sidebar_monitor_unsupported'),
        hint: l10n.t('sidebar_monitor_unsupported_hint'),
      );
    }
    if (!_data.available) {
      return EmptyState(
        dense: true,
        icon: Icons.monitor_heart_outlined,
        title: l10n.t('sidebar_monitor_waiting'),
        hint: l10n.t('sidebar_monitor_waiting_hint'),
      );
    }
    final status = _data.status;
    final history = _data.history;
    final List<DiskStatusData> disks;
    if (status == null) {
      disks = const [];
    } else if (status.disks.isNotEmpty) {
      disks = status.disks;
    } else if (status.diskMount != null || status.diskTotal > BigInt.zero) {
      disks = [
        DiskStatusData(
          mount: status.diskMount ?? '/',
          total: status.diskTotal,
          avail: status.diskAvail,
        ),
      ];
    } else {
      disks = const [];
    }
    return ScrollConfiguration(
      behavior: const AppDragScrollBehavior(),
      child: Scrollbar(
        controller: _scrollController,
        child: ListView(
          controller: _scrollController,
          padding: const EdgeInsets.all(4),
          children: [
            SectionCard(
              padding: const EdgeInsets.all(8),
              title: l10n.t('sidebar_tab_monitor'),
              subtitle: status?.hostname ?? session.label,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (status != null) ...[
                    _MetricRow(
                      label: l10n.t('sidebar_monitor_cpu'),
                      valueColor:
                          Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF4A9BF0)
                          : const Color(0xFF2F7FD6),
                      value: status.cpuUsagePercent != null
                          ? '${status.cpuUsagePercent!.toStringAsFixed(1)}%'
                          : status.cpuLoad1.toStringAsFixed(2),
                      detail:
                          'load ${status.cpuLoad1.toStringAsFixed(2)} / '
                          '${status.cpuLoad5.toStringAsFixed(2)} / '
                          '${status.cpuLoad15.toStringAsFixed(2)}',
                      ratio: status.cpuUsagePercent != null
                          ? status.cpuUsagePercent! / 100
                          : status.cpuLoad1 / 8,
                    ),
                    const SizedBox(height: 6),
                    _MetricRow(
                      label: l10n.t('sidebar_monitor_mem'),
                      valueColor:
                          Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF45C08A)
                          : const Color(0xFF2E9A6C),
                      value:
                          '${formatBytes(status.memUsed)} / ${formatBytes(status.memTotal)}',
                      detail: status.memTotal == BigInt.zero
                          ? ''
                          : formatPercent(
                              status.memUsed.toDouble() /
                                  status.memTotal.toDouble(),
                            ),
                      ratio: status.memTotal == BigInt.zero
                          ? 0
                          : status.memUsed.toDouble() /
                                status.memTotal.toDouble(),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.t('sidebar_monitor_uptime', {
                              'time': formatUptime(status.uptimeSecs?.toInt()),
                            }),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 4),
            SectionCard(
              padding: const EdgeInsets.all(8),
              title: l10n.t('sidebar_monitor_cpu'),
              child: SizedBox(
                height: 56,
                child: _Sparkline(
                  values: history.map((p) => p.load1).toList(),
                  color: const Color(0xFF3B8EEA),
                ),
              ),
            ),
            const SizedBox(height: 4),
            SectionCard(
              padding: const EdgeInsets.all(8),
              title: l10n.t('sidebar_monitor_mem'),
              child: SizedBox(
                height: 56,
                child: _Sparkline(
                  values: history.map((p) => p.memUsedRatio).toList(),
                  color: const Color(0xFF3FB27F),
                  maxValue: 1,
                ),
              ),
            ),
            const SizedBox(height: 4),
            SectionCard(
              padding: const EdgeInsets.all(8),
              title: l10n.t('sidebar_monitor_disk'),
              child: disks.isEmpty
                  ? Text(
                      l10n.t('sidebar_monitor_waiting'),
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < disks.length; i++) ...[
                          if (i > 0) const SizedBox(height: 10),
                          _DiskUsageRow(disk: disks[i]),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DiskUsageRow extends StatelessWidget {
  const _DiskUsageRow({required this.disk});

  final DiskStatusData disk;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppScope.l10n(context);
    final total = disk.total;
    final used = total > disk.avail ? total - disk.avail : BigInt.zero;
    final ratio = total == BigInt.zero
        ? 0.0
        : used.toDouble() / total.toDouble();
    final color = ratio >= .9
        ? scheme.error
        : ratio >= .75
        ? const Color(0xFFD99A2B)
        : scheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Tooltip(
                message: disk.mount,
                waitDuration: const Duration(milliseconds: 500),
                child: Text(
                  disk.mount,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'RsTerminalMono',
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              formatPercent(ratio),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: ratio.clamp(0, 1),
            minHeight: 4,
            backgroundColor: color.withValues(alpha: .12),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            Expanded(
              child: Text(
                '${formatBytes(used)} / ${formatBytes(total)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  color: scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              l10n.t('sidebar_monitor_disk_free', {
                'size': formatBytes(disk.avail),
              }),
              maxLines: 1,
              style: TextStyle(
                fontSize: 10.5,
                color: ratio >= .9 ? scheme.error : scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({
    required this.label,
    required this.value,
    required this.ratio,
    this.detail = '',
    this.valueColor,
  });

  final String label;
  final String value;
  final double ratio;
  final String detail;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = valueColor ?? scheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              value,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: valueColor ?? scheme.onSurface,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: ratio.clamp(0, 1),
            minHeight: 5,
            backgroundColor: color.withValues(alpha: .12),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
        if (detail.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              detail,
              style: TextStyle(
                fontSize: 10.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

class _Sparkline extends StatelessWidget {
  const _Sparkline({required this.values, required this.color, this.maxValue});

  final List<double> values;
  final Color color;
  final double? maxValue;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SparkPainter(
        values: values,
        color: color,
        maxValue: maxValue,
        gridColor: Theme.of(context).dividerColor,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter({
    required this.values,
    required this.color,
    required this.gridColor,
    this.maxValue,
  });

  final List<double> values;
  final Color color;
  final Color gridColor;
  final double? maxValue;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = gridColor.withValues(alpha: .5)
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (values.isEmpty) return;
    var max = maxValue ?? values.reduce((a, b) => a > b ? a : b);
    if (max <= 0) max = 1;
    final line = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = values.length == 1
          ? size.width
          : size.width * i / (values.length - 1);
      final y = size.height - (values[i].clamp(0, max) / max) * size.height;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, line);
    final fill = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .22), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(covariant _SparkPainter old) =>
      old.values != values || old.color != color;
}

bool _sameMonitorData(MonitorData a, MonitorData b) {
  if (a.available != b.available || a.status != b.status) return false;
  if (a.history.length != b.history.length) return false;
  for (var i = 0; i < a.history.length; i++) {
    if (a.history[i] != b.history[i]) return false;
  }
  return true;
}
