import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../rust/api/types.dart';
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
  Timer? _timer;
  MonitorData _data = const MonitorData(available: false, history: []);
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
    super.dispose();
  }

  void _poll() {
    if (!mounted) return;
    final controller = AppScope.of(context);
    final session = controller.sessionById(widget.sessionId);
    final supportsMetrics =
        session?.connType == 'local' || session?.connType == 'ssh';
    if (!supportsMetrics) {
      if (_loaded) {
        setState(() {
          _loaded = false;
          _data = const MonitorData(available: false, history: []);
        });
      }
      return;
    }
    try {
      final revision = controller.bridge.monitorRevision(widget.sessionId);
      if (_loaded && revision == _revision) return;
      final data = controller.bridge.monitor(widget.sessionId);
      if (!mounted) return;
      _revision = revision;
      _loaded = true;
      if (_data == data) return;
      setState(() => _data = data);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final session = controller.sessionById(widget.sessionId);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final status = _data.available ? _data.status : null;
    final host = (status?.hostname?.isNotEmpty ?? false)
        ? status!.hostname!
        : (session?.label ?? '');
    final spans = <InlineSpan>[];
    spans.add(
      TextSpan(
        text: host,
        style: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w600),
      ),
    );

    void addSegment(String label, String value) {
      spans.add(
        TextSpan(
          text: '  ·  ',
          style: TextStyle(color: scheme.outlineVariant),
        ),
      );
      if (label.isNotEmpty) {
        spans.add(TextSpan(text: '$label '));
      }
      spans.add(
        TextSpan(
          text: value,
          style: TextStyle(
            color: scheme.onSurface,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
    }

    if (status != null) {
      final cpu = status.cpuUsagePercent != null
          ? '${status.cpuUsagePercent!.toStringAsFixed(1)}%'
          : status.cpuLoad1.toStringAsFixed(2);
      addSegment(l10n.t('statusbar_cpu'), cpu);
      if (status.memTotal > BigInt.zero) {
        final ratio = status.memUsed.toDouble() / status.memTotal.toDouble();
        addSegment(
          l10n.t('statusbar_mem'),
          '${formatPercent(ratio)} ${_compactBytes(status.memUsed)}'
          '/${_compactBytes(status.memTotal)}',
        );
      }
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
        addSegment(
          '${l10n.t('statusbar_disk')} ${disk.mount}',
          '${formatPercent(ratio)} ${_compactBytes(used)}'
              '/${_compactBytes(disk.total)}',
        );
      }
      if (status.uptimeSecs != null) {
        addSegment(
          l10n.t('statusbar_uptime'),
          formatUptime(status.uptimeSecs!.toInt()),
        );
      }
    } else if (session?.connType == 'local' || session?.connType == 'ssh') {
      addSegment('', l10n.t('statusbar_waiting'));
    }

    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: scheme.outlineVariant.withValues(alpha: .6)),
        ),
      ),
      alignment: Alignment.centerLeft,
      child: Text.rich(
        TextSpan(
          style: TextStyle(
            fontSize: 10.5,
            height: 1.0,
            fontFamily: 'RsTerminalMono',
            color: scheme.onSurfaceVariant.withValues(alpha: .9),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          children: spans,
        ),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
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
