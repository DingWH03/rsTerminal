import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_tokens.dart';
import '../../rust/api/types.dart';
import '../../shared/scroll_behavior.dart';
import '../../shared/widgets.dart';
import 'local_ip.dart';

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
  String? _localIp;
  bool _localIpLoading = false;
  bool _localIpResolved = false;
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
  void dispose() {
    _timer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _poll() async {
    if (!mounted) return;
    final controller = AppScope.of(context);
    final id = controller.activeSessionId;
    if (id == null) {
      _pollGeneration++;
      _polling = false;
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
      _pollGeneration++;
      _polling = false;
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
      _pollGeneration++;
      _polling = false;
    }
    if (session?.connType == 'local' && !_localIpResolved && !_localIpLoading) {
      _localIpLoading = true;
      unawaited(
        localIpv4Address().then((ip) {
          _localIpLoading = false;
          _localIpResolved = true;
          if (!mounted || ip == null || ip == _localIp) return;
          setState(() => _localIp = ip);
        }),
      );
    }
    if (_polling) return;
    final generation = _pollGeneration;
    _polling = true;
    try {
      final revision = await controller.bridge.monitorRevision(id);
      if (!mounted ||
          generation != _pollGeneration ||
          controller.activeSessionId != id) {
        return;
      }
      if (_loaded && revision == _revision) return;
      final data = await controller.bridge.monitor(id);
      if (!mounted ||
          generation != _pollGeneration ||
          controller.activeSessionId != id) {
        return;
      }
      _revision = revision;
      _loaded = true;
      if (_sameMonitorData(_data, data)) return;
      setState(() => _data = data);
    } catch (_) {
    } finally {
      if (generation == _pollGeneration) _polling = false;
    }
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
    final latest = history.isEmpty ? null : history.last;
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
    final scheme = Theme.of(context).colorScheme;
    final colors = AppColors.of(context);
    final latestRxBps = latest?.netRxBps ?? 0;
    final latestTxBps = latest?.netTxBps ?? 0;
    final connection = controller.connectionById(session.savedConnectionId);
    final configuredHost = connection?.sshHost?.trim();
    final hostAddress = session.connType == 'ssh'
        ? (configuredHost != null && configuredHost.isNotEmpty
              ? configuredHost
              : (status?.hostname ?? session.label))
        : (_localIp ?? status?.hostname ?? '');
    return ScrollConfiguration(
      behavior: const AppDragScrollBehavior(),
      child: Scrollbar(
        controller: _scrollController,
        child: ListView(
          controller: _scrollController,
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
              child: Row(
                children: [
                  Icon(
                    Icons.lan_outlined,
                    size: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'IP',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Tooltip(
                      message: hostAddress,
                      waitDuration: const Duration(milliseconds: 400),
                      child: Text(
                        hostAddress.isEmpty ? '—' : hostAddress,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'RsTerminalMono',
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SectionCard(
              padding: const EdgeInsets.fromLTRB(7, 5, 7, 5),
              radius: AppRadii.control,
              titleSize: 12,
              title: l10n.t('sidebar_monitor_cpu'),
              trailing: _CurrentValue(
                value: latest?.load1.toStringAsFixed(2) ?? '—',
                color: colors.info,
              ),
              child: SizedBox(
                height: 38,
                child: _Sparkline(
                  values: history.map((p) => p.load1).toList(growable: false),
                  color: colors.info,
                ),
              ),
            ),
            const SizedBox(height: 2),
            SectionCard(
              padding: const EdgeInsets.fromLTRB(7, 5, 7, 5),
              radius: AppRadii.control,
              titleSize: 12,
              title: l10n.t('sidebar_monitor_mem'),
              trailing: _CurrentValue(
                value: latest == null
                    ? '—'
                    : formatPercent(latest.memUsedRatio),
                color: colors.success,
              ),
              child: SizedBox(
                height: 38,
                child: _Sparkline(
                  values: history
                      .map((p) => p.memUsedRatio)
                      .toList(growable: false),
                  color: colors.success,
                  maxValue: 1,
                ),
              ),
            ),
            const SizedBox(height: 2),
            SectionCard(
              padding: const EdgeInsets.fromLTRB(7, 5, 7, 5),
              radius: AppRadii.control,
              titleSize: 12,
              title: l10n.t('sidebar_monitor_net'),
              trailing: _NetworkValue(
                rxBps: latestRxBps,
                txBps: latestTxBps,
                rxColor: colors.accent,
                txColor: colors.warning,
              ),
              child: SizedBox(
                height: 38,
                child: _Sparkline(
                  values: history
                      .map((p) => p.netRxBps)
                      .toList(growable: false),
                  color: colors.accent,
                  secondaryValues: history
                      .map((p) => p.netTxBps)
                      .toList(growable: false),
                  secondaryColor: colors.warning,
                ),
              ),
            ),
            const SizedBox(height: 2),
            SectionCard(
              padding: const EdgeInsets.fromLTRB(7, 5, 7, 5),
              radius: AppRadii.control,
              titleSize: 12,
              title: l10n.t('sidebar_monitor_disk'),
              trailing: disks.isEmpty
                  ? null
                  : Text(
                      '${disks.length}',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurfaceVariant,
                        fontFamily: 'RsTerminalMono',
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
              child: disks.isEmpty
                  ? Text(
                      l10n.t('sidebar_monitor_waiting'),
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < disks.length; i++) ...[
                          if (i > 0)
                            Divider(
                              height: 7,
                              thickness: 1,
                              color: scheme.outlineVariant.withValues(
                                alpha: .38,
                              ),
                            ),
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

class _CurrentValue extends StatelessWidget {
  const _CurrentValue({required this.value, required this.color});

  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Text(
      value,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: color,
        fontFamily: 'RsTerminalMono',
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _NetworkValue extends StatelessWidget {
  const _NetworkValue({
    required this.rxBps,
    required this.txBps,
    required this.rxColor,
    required this.txColor,
  });

  final double rxBps;
  final double txBps;
  final Color rxColor;
  final Color txColor;

  @override
  Widget build(BuildContext context) {
    TextStyle style(Color color) => TextStyle(
      fontSize: 10.5,
      fontWeight: FontWeight.w700,
      color: color,
      fontFamily: 'RsTerminalMono',
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('↓${formatRate(rxBps)}', style: style(rxColor)),
        const SizedBox(width: 5),
        Text('↑${formatRate(txBps)}', style: style(txColor)),
      ],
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
        ? AppColors.of(context).warning
        : scheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.storage_rounded, size: 13, color: color),
              const SizedBox(width: 4),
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
              const SizedBox(width: 5),
              Text(
                formatPercent(ratio),
                style: TextStyle(
                  fontSize: 11,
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
              minHeight: 3,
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
                    fontSize: 10,
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                l10n.t('sidebar_monitor_disk_free', {
                  'size': formatBytes(disk.avail),
                }),
                maxLines: 1,
                style: TextStyle(
                  fontSize: 10,
                  color: ratio >= .9 ? scheme.error : scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Sparkline extends StatelessWidget {
  const _Sparkline({
    required this.values,
    required this.color,
    this.secondaryValues,
    this.secondaryColor,
    this.maxValue,
  });

  final List<double> values;
  final Color color;
  final List<double>? secondaryValues;
  final Color? secondaryColor;
  final double? maxValue;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SparkPainter(
        values: values,
        color: color,
        secondaryValues: secondaryValues,
        secondaryColor: secondaryColor,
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
    this.secondaryValues,
    this.secondaryColor,
    this.maxValue,
  });

  final List<double> values;
  final Color color;
  final List<double>? secondaryValues;
  final Color? secondaryColor;
  final Color gridColor;
  final double? maxValue;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final grid = Paint()
      ..color = gridColor.withValues(alpha: .42)
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (values.isEmpty &&
        (secondaryValues == null || secondaryValues!.isEmpty)) {
      return;
    }
    var max = maxValue ?? 0.0;
    if (maxValue == null) {
      for (final value in values) {
        if (value > max) max = value;
      }
      if (secondaryValues != null) {
        for (final value in secondaryValues!) {
          if (value > max) max = value;
        }
      }
      if (max <= 0) max = 1;
    }
    _paintSeries(canvas, size, values, color, max, fill: true);
    final secondary = secondaryValues;
    final secondaryColor = this.secondaryColor;
    if (secondary != null && secondary.isNotEmpty && secondaryColor != null) {
      _paintSeries(canvas, size, secondary, secondaryColor, max, fill: false);
    }
  }

  void _paintSeries(
    Canvas canvas,
    Size size,
    List<double> series,
    Color seriesColor,
    double max, {
    required bool fill,
  }) {
    if (series.isEmpty) return;
    final line = Paint()
      ..color = seriesColor
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    Offset? last;
    for (var i = 0; i < series.length; i++) {
      final x = series.length == 1
          ? size.width
          : size.width * i / (series.length - 1);
      final y = size.height - (series[i].clamp(0, max) / max) * size.height;
      final point = Offset(x, y);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
      last = point;
    }
    if (fill && series.length > 1) {
      final filled = Path.from(path)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
      canvas.drawPath(
        filled,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              seriesColor.withValues(alpha: .22),
              seriesColor.withValues(alpha: 0),
            ],
          ).createShader(Offset.zero & size),
      );
    }
    if (series.length > 1) canvas.drawPath(path, line);
    if (last != null) {
      canvas.drawCircle(last, 3, Paint()..color = seriesColor);
      canvas.drawCircle(
        last,
        5,
        Paint()
          ..color = seriesColor.withValues(alpha: .25)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SparkPainter old) =>
      old.values != values ||
      old.color != color ||
      old.secondaryValues != secondaryValues ||
      old.secondaryColor != secondaryColor ||
      old.gridColor != gridColor ||
      old.maxValue != maxValue;
}

bool _sameMonitorData(MonitorData a, MonitorData b) {
  if (a.available != b.available || a.status != b.status) return false;
  if (a.history.length != b.history.length) return false;
  for (var i = 0; i < a.history.length; i++) {
    if (a.history[i] != b.history[i]) return false;
  }
  return true;
}
