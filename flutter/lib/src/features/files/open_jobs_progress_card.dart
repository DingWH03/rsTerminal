import 'package:material_ui/material_ui.dart';

import '../../app/l10n.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart';

/// Compact in-app progress card shown by the main window while asynchronous
/// file opens are running. The editor/external app is only launched once the
/// job completes.
class OpenJobsProgressCard extends StatelessWidget {
  const OpenJobsProgressCard({
    super.key,
    required this.l10n,
    required this.jobs,
    required this.onCancel,
  });

  final L10n l10n;
  final List<FileOpenJobData> jobs;
  final ValueChanged<String> onCancel;

  String _stageKey(String stage) => switch (stage) {
    'preparing' => 'file_open_stage_preparing',
    'reading' => 'file_open_stage_reading',
    'decoding' => 'file_open_stage_decoding',
    _ => 'file_open_stage_done',
  };

  @override
  Widget build(BuildContext context) {
    if (jobs.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(10),
      color: scheme.surfaceContainerHigh,
      clipBehavior: Clip.antiAlias,
      child: Container(
        width: 330,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: scheme.outlineVariant),
        ),
        padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < jobs.length; i++) ...[
              if (i > 0) const Divider(height: 9),
              _JobRow(
                job: jobs[i],
                l10n: l10n,
                stageKey: _stageKey(jobs[i].stage),
                onCancel: () => onCancel(jobs[i].jobId),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _JobRow extends StatelessWidget {
  const _JobRow({
    required this.job,
    required this.l10n,
    required this.stageKey,
    required this.onCancel,
  });

  final FileOpenJobData job;
  final L10n l10n;
  final String stageKey;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = job.totalBytes.toInt();
    final done = job.bytesDone.toInt();
    final ratio = total > 0 ? (done / total).clamp(0.0, 1.0).toDouble() : null;
    final name = job.name.split(RegExp(r'[/\\]')).last;
    final bytes = total > 0
        ? '${formatBytes(done)} / ${formatBytes(total)}'
        : formatBytes(done);
    final percent = ratio == null ? '' : '${(ratio * 100).round()}%';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.file_open_outlined, size: 15, color: scheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '${l10n.t(stageKey)} · $bytes${percent.isEmpty ? '' : ' · $percent'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: l10n.t('cancel'),
              onPressed: onCancel,
              icon: const Icon(Icons.close, size: 15),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 26, height: 26),
              style: IconButton.styleFrom(
                minimumSize: const Size(26, 26),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 4,
            backgroundColor: scheme.surfaceContainerHighest,
          ),
        ),
      ],
    );
  }
}
