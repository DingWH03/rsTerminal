import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../shared/app_toast.dart';
import '../../rust/api/types.dart';
import 'editor_state.dart';
import 'editor_tab_bar.dart';
import 'text_editor_dialog.dart';

/// Non-modal, multi-tab text editor pane that runs alongside the main window.
class TextEditorWorkspace extends StatefulWidget {
  const TextEditorWorkspace({super.key});

  @override
  State<TextEditorWorkspace> createState() => _TextEditorWorkspaceState();
}

class _TextEditorWorkspaceState extends State<TextEditorWorkspace> {
  AppController? _controller;
  final Map<String, TextEditEventData> _pendingEvents = {};
  String? _activeEventEditId;
  String? _lastActiveKey;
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
    // Coalesce repeated monitor notifications per document so a burst of
    // changes produces one dialog for the latest state instead of stacking.
    if (event.editId == _activeEventEditId) return;
    _pendingEvents[event.editId] = event;
    if (_eventDialogOpen) return;
    _eventDialogOpen = true;
    try {
      while (mounted && _pendingEvents.isNotEmpty) {
        final editId = _pendingEvents.keys.first;
        final next = _pendingEvents.remove(editId)!;
        _activeEventEditId = editId;
        await _showExternalChangeDialog(next);
        _activeEventEditId = null;
      }
    } finally {
      _activeEventEditId = null;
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
      showAppToast(
        context,
        l10n.t('file_open_failed'),
        kind: AppToastKind.error,
      );
    }
  }

  Widget _buildTabBar(BuildContext context, AppController controller) {
    final docs = <String, EditorDocumentHandle>{};
    for (final key in controller.editorTabOrder) {
      if (!key.startsWith('doc:')) continue;
      final handle = controller.editorDocuments[key.substring(4)];
      if (handle != null) docs[key] = handle;
    }
    return ListenableBuilder(
      listenable: Listenable.merge([for (final doc in docs.values) doc.dirty]),
      builder: (context, _) => EditorTabBar(
        l10n: controller.l10n,
        items: [
          for (final entry in docs.entries)
            EditorTabItem(
              id: entry.key,
              title: entry.value.data.name.split(RegExp(r'[/\\]')).last,
              tooltip: entry.value.data.localPath.isNotEmpty
                  ? entry.value.data.localPath
                  : entry.value.data.name,
              active: controller.activeEditorTabKey == entry.key,
              dirty: entry.value.dirty.value,
            ),
        ],
        onSelected: controller.setActiveEditorTab,
        onClosed: (key) {
          if (!key.startsWith('doc:')) return;
          final handle = controller.editorDocuments[key.substring(4)];
          unawaited(handle?.requestClose?.call());
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    if (!controller.editorVisible) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final activeKey = controller.activeEditorTabKey;
    if (activeKey != _lastActiveKey) {
      _lastActiveKey = activeKey;
      final editId = activeKey != null && activeKey.startsWith('doc:')
          ? activeKey.substring(4)
          : null;
      if (editId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || controller.activeEditorTabKey != activeKey) return;
          if (ModalRoute.of(context)?.isCurrent == false) return;
          controller.editorDocuments[editId]?.focusEditor?.call();
        });
      }
    }
    return Material(
      color: scheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTabBar(context, controller),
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
              ],
            ),
          ),
        ],
      ),
    );
  }
}
