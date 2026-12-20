import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart';
import 'text_editor_dialog.dart';

/// Non-modal, multi-tab text editor pane that runs alongside the main window.
class TextEditorWorkspace extends StatefulWidget {
  const TextEditorWorkspace({super.key});

  @override
  State<TextEditorWorkspace> createState() => _TextEditorWorkspaceState();
}

class _TextEditorWorkspaceState extends State<TextEditorWorkspace> {
  AppController? _controller;
  final List<TextEditEventData> _pendingEvents = [];
  bool _eventDialogOpen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppScope.of(context);
    if (_controller != controller) {
      _controller?.detachTextEditEventHandler(_handleTextEditEvent);
      _controller = controller;
      controller.attachTextEditEventHandler(_handleTextEditEvent);
    }
  }

  @override
  void dispose() {
    _controller?.detachTextEditEventHandler(_handleTextEditEvent);
    super.dispose();
  }

  Future<void> _handleTextEditEvent(TextEditEventData event) async {
    _pendingEvents.add(event);
    if (_eventDialogOpen) return;
    _eventDialogOpen = true;
    try {
      while (mounted && _pendingEvents.isNotEmpty) {
        final next = _pendingEvents.removeAt(0);
        await _showExternalChangeDialog(next);
      }
    } finally {
      _eventDialogOpen = false;
    }
  }

  Future<void> _showExternalChangeDialog(TextEditEventData event) async {
    final controller = _controller;
    if (controller == null || !mounted) return;
    final handle = controller.editorDocuments[event.editId];
    if (handle == null) return;
    final l10n = controller.l10n;
    final deleted = event.kind == 'deleted';
    final remote = handle.data.remote;
    final messageKey = deleted
        ? 'file_deleted_message'
        : handle.dirty.value
        ? 'file_external_changed_dirty_message'
        : 'file_external_changed_message';
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          l10n.t(
            deleted ? 'file_deleted_title' : 'file_external_changed_title',
          ),
        ),
        content: Text(l10n.t(messageKey, {'name': event.name})),
        actions: [
          if (remote)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('mute'),
              child: Text(l10n.t('dont_ask_again')),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('keep'),
            child: Text(l10n.t('keep_current')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('load'),
            child: Text(l10n.t('load_latest')),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'mute') {
      if (remote) {
        await controller.bridge.muteTextEditMonitor(
          event.sessionId,
          event.editId,
        );
      }
      return;
    }
    if (choice != 'load') return;
    final ok = await handle.reloadFromDisk?.call() ?? false;
    if (!ok && mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(l10n.t('file_open_failed'))));
    }
  }

  Future<void> _closeAll() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.closeAllEditorDocuments();
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    if (!controller.editorVisible) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final activeKey = controller.activeEditorTabKey;
    final activeJobId = activeKey != null && activeKey.startsWith('job:')
        ? activeKey.substring(4)
        : null;
    final activeJob = activeJobId == null
        ? null
        : controller.editorOpenJobs[activeJobId];
    return Material(
      color: scheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 40,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        for (final key in controller.editorTabOrder)
                          _buildTab(context, controller, key),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: controller.l10n.t('close_editor_window'),
                  onPressed: () => unawaited(_closeAll()),
                  icon: const Icon(Icons.close, size: 17),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (final doc in controller.editorDocuments.values)
                  Offstage(
                    offstage: activeKey != 'doc:${doc.editId}',
                    child: TextEditorDocument(
                      key: ValueKey('editor-doc:${doc.editId}'),
                      sessionId: doc.data.sessionId,
                      handle: doc,
                      onClosed: () =>
                          controller.removeEditorDocument(doc.editId),
                    ),
                  ),
                if (activeJob != null)
                  _OpenJobView(
                    job: activeJob,
                    onCancel: () => controller.cancelOpenJob(activeJob.jobId),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTab(BuildContext context, AppController controller, String key) {
    final active = controller.activeEditorTabKey == key;
    if (key.startsWith('job:')) {
      final jobId = key.substring(4);
      final job = controller.editorOpenJobs[jobId];
      if (job == null) return const SizedBox.shrink();
      return _EditorTabChip(
        active: active,
        title: job.name.split(RegExp(r'[/\\]')).last,
        leading: const SizedBox(
          width: 12,
          height: 12,
          child: CircularProgressIndicator(strokeWidth: 1.5),
        ),
        onTap: () => controller.setActiveEditorTab(key),
        onClose: () => controller.cancelOpenJob(jobId),
      );
    }
    if (key.startsWith('doc:')) {
      final editId = key.substring(4);
      final handle = controller.editorDocuments[editId];
      if (handle == null) return const SizedBox.shrink();
      return ValueListenableBuilder<bool>(
        valueListenable: handle.dirty,
        builder: (context, dirty, _) => _EditorTabChip(
          active: active,
          title: handle.data.name.split(RegExp(r'[/\\]')).last,
          leading: Icon(
            Icons.edit_document,
            size: 14,
            color: Theme.of(context).colorScheme.primary,
          ),
          dirty: dirty,
          onTap: () => controller.setActiveEditorTab(key),
          onClose: () => unawaited(handle.requestClose?.call()),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

class _EditorTabChip extends StatelessWidget {
  const _EditorTabChip({
    required this.active,
    required this.title,
    required this.leading,
    required this.onTap,
    required this.onClose,
    this.dirty = false,
  });

  final bool active;
  final String title;
  final Widget leading;
  final bool dirty;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 3, top: 4, bottom: 4),
      child: Material(
        color: active
            ? scheme.secondaryContainer
            : scheme.surfaceContainerHigh.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(7),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 190),
            child: Padding(
              padding: const EdgeInsets.only(left: 8, right: 1),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  leading,
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (dirty) ...[
                    const SizedBox(width: 4),
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: Color(0xFFD99A2B),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: IconButton(
                      tooltip: AppScope.l10n(context).t('close'),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 24,
                        height: 24,
                      ),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(24, 24),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: onClose,
                      icon: const Icon(Icons.close, size: 13),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OpenJobView extends StatelessWidget {
  const _OpenJobView({required this.job, required this.onCancel});

  final FileOpenJobData job;
  final VoidCallback onCancel;

  String _stageKey() => switch (job.stage) {
    'preparing' => 'file_open_stage_preparing',
    'reading' => 'file_open_stage_reading',
    'decoding' => 'file_open_stage_decoding',
    _ => 'file_open_stage_done',
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppScope.l10n(context);
    final scheme = Theme.of(context).colorScheme;
    final total = job.totalBytes.toInt();
    final done = job.bytesDone.toInt();
    final ratio = total > 0 ? (done / total).clamp(0.0, 1.0).toDouble() : null;
    final progressText = total > 0
        ? '${formatBytes(done)} / ${formatBytes(total)} · '
              '${((ratio ?? 0) * 100).toStringAsFixed(0)}%'
        : formatBytes(done);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.description_outlined,
                size: 34,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(height: 10),
              Text(
                job.name.split(RegExp(r'[/\\]')).last,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.t(_stageKey()),
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 6,
                  backgroundColor: scheme.surfaceContainerHighest,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                progressText,
                style: TextStyle(
                  fontSize: 11,
                  color: scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: onCancel,
                icon: const Icon(Icons.close, size: 15),
                label: Text(l10n.t('cancel')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
