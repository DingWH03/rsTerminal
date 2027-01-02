import 'package:material_ui/material_ui.dart';

import '../../app/app_file_icons.dart';
import '../../app/app_tokens.dart';

import '../../app/l10n.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart';

/// Bottom status area for file managers: storage usage plus live progress for
/// file opens and transfers (with per-file rows).
class FileActivityFooter extends StatelessWidget {
  const FileActivityFooter({
    super.key,
    required this.l10n,
    required this.storageTotal,
    required this.storageAvail,
    this.transfer,
    this.openJobs = const [],
    this.onCancelTransfer,
    this.onRetryTransfer,
    this.onShowTransferQueue,
    this.onCancelOpenJob,
  });

  final L10n l10n;
  final BigInt storageTotal;
  final BigInt storageAvail;
  final TransferData? transfer;
  final List<FileOpenJobData> openJobs;
  final VoidCallback? onCancelTransfer;
  final VoidCallback? onRetryTransfer;
  final VoidCallback? onShowTransferQueue;
  final ValueChanged<String>? onCancelOpenJob;

  double _asDouble(Object? value) {
    if (value is BigInt) return value.toDouble();
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0;
    return 0;
  }

  String _stageKey(String stage) => switch (stage) {
    'preparing' => 'file_open_stage_preparing',
    'reading' => 'file_open_stage_reading',
    'decoding' => 'file_open_stage_decoding',
    _ => 'file_open_stage_done',
  };

  String _baseName(String name) => name.split(RegExp(r'[/\\]')).last;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = this.l10n;
    final t = transfer;
    final transferVisible = t != null && (t.active || t.failed);
    final hasActivity = transferVisible || openJobs.isNotEmpty;
    final total = _asDouble(storageTotal);
    final hasStorage = total > 0;
    if (!hasActivity && !hasStorage) return const SizedBox.shrink();

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: EdgeInsets.fromLTRB(
        8,
        hasActivity ? 4 : 2,
        6,
        hasActivity ? 4 : 2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (transferVisible) _buildTransfer(context, t, scheme, l10n),
          for (final job in openJobs) _buildOpenJob(context, job, scheme, l10n),
          if (hasStorage) _buildStorage(context, scheme, l10n, total),
        ],
      ),
    );
  }

  Widget _buildTransfer(
    BuildContext context,
    TransferData t,
    ColorScheme scheme,
    L10n l10n,
  ) {
    final failed = t.failed && !t.active;
    final pending = t.pendingFiles;
    final title = t.label.isEmpty
        ? (t.statusMessage ?? l10n.t('fm_transfer_tasks'))
        : t.label;
    final preparing = t.active && t.files.isEmpty;
    final summary = t.active
        ? '$title · ${l10n.t(preparing ? 'fm_transfer_preparing' : 'fm_pending_files', {'count': pending})}'
        : (t.statusMessage ?? title);
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(6, 5, 4, 5),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: .42),
        borderRadius: BorderRadius.circular(AppRadii.control),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AppFileGlyphIcon(
                t.active
                    ? AppFileGlyph.transfers
                    : failed
                    ? AppFileGlyph.alert
                    : AppFileGlyph.check,
                size: 15,
                color: failed ? scheme.error : scheme.primary,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  summary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (t.active)
                Text(
                  '${(t.progress.clamp(0.0, 1.0) * 100).round()}%',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              if (t.active && onCancelTransfer != null)
                _footerIcon(
                  glyph: AppFileGlyph.stop,
                  tooltip: l10n.t('stop'),
                  onPressed: onCancelTransfer!,
                ),
              if (failed && onRetryTransfer != null)
                _footerIcon(
                  glyph: AppFileGlyph.refresh,
                  tooltip: l10n.t('fm_retry'),
                  onPressed: onRetryTransfer!,
                ),
              if (onShowTransferQueue != null)
                _footerIcon(
                  glyph: AppFileGlyph.transfers,
                  tooltip: l10n.t('fm_transfer_tasks'),
                  onPressed: onShowTransferQueue!,
                ),
            ],
          ),
          if (t.active) ...[
            const SizedBox(height: 3),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: t.progress.clamp(0.0, 1.0),
                minHeight: 4,
                backgroundColor: scheme.surfaceContainerHighest,
              ),
            ),
          ],
          if (t.files.isNotEmpty) ...[
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 108),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final file in t.files)
                      _buildTransferFile(file, scheme, l10n),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTransferFile(
    TransferFileData file,
    ColorScheme scheme,
    L10n l10n,
  ) {
    final progress = file.progress.clamp(0.0, 1.0).toDouble();
    final done = file.state == 'done';
    final failed = file.state == 'failed';
    final cancelled = file.state == 'cancelled';
    final color = failed
        ? scheme.error
        : cancelled
        ? scheme.onSurfaceVariant
        : done
        ? scheme.primary
        : scheme.secondary;
    final status = done
        ? '100%'
        : failed || cancelled
        ? l10n.t('fm_transfer_state_${file.state}')
        : '${(progress * 100).round()}%';
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AppFileGlyphIcon(
                failed
                    ? AppFileGlyph.alert
                    : cancelled
                    ? AppFileGlyph.stop
                    : done
                    ? AppFileGlyph.check
                    : AppFileGlyph.file,
                size: 12,
                color: color,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                status,
                style: TextStyle(
                  fontSize: 9.5,
                  color: color,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: done ? 1.0 : progress,
              minHeight: 2.5,
              backgroundColor: scheme.surfaceContainerHighest,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOpenJob(
    BuildContext context,
    FileOpenJobData job,
    ColorScheme scheme,
    L10n l10n,
  ) {
    final total = job.totalBytes.toInt();
    final done = job.bytesDone.toInt();
    final ratio = total > 0 ? (done / total).clamp(0.0, 1.0).toDouble() : null;
    final percent = ratio == null ? '' : '${(ratio * 100).round()}%';
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AppFileGlyphIcon(
                AppFileGlyph.file,
                size: 14,
                color: scheme.primary,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '${_baseName(job.name)} · ${l10n.t(_stageKey(job.stage))}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11),
                ),
              ),
              const SizedBox(width: 6),
              if (percent.isNotEmpty)
                Text(
                  percent,
                  style: TextStyle(
                    fontSize: 10,
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              if (onCancelOpenJob != null)
                _footerIcon(
                  glyph: AppFileGlyph.close,
                  tooltip: l10n.t('cancel'),
                  onPressed: () => onCancelOpenJob!(job.jobId),
                ),
            ],
          ),
          const SizedBox(height: 2),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 3.5,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStorage(
    BuildContext context,
    ColorScheme scheme,
    L10n l10n,
    double total,
  ) {
    final avail = _asDouble(storageAvail).clamp(0.0, total).toDouble();
    final ratio = ((total - avail) / total).clamp(0.0, 1.0).toDouble();
    final label = l10n.t('fm_storage_usage', {
      'percent': (ratio * 100).toStringAsFixed(0),
      'avail': formatBytes(storageAvail),
      'total': formatBytes(storageTotal),
    });
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 400),
      child: SizedBox(
        height: 18,
        child: Row(
          children: [
            SizedBox(
              width: 34,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 3,
                  backgroundColor: scheme.surfaceContainerHighest,
                  color: ratio >= 0.9
                      ? scheme.error
                      : ratio >= 0.75
                      ? AppColors.of(context).warning
                      : scheme.primary,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9.5,
                  height: 1.0,
                  color: scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _footerIcon({
    required AppFileGlyph glyph,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: AppFileGlyphIcon(glyph, size: 15),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 24, height: 24),
      style: IconButton.styleFrom(
        minimumSize: const Size(24, 24),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}
