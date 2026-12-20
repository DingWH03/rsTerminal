import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../rust/api/types.dart';

Future<void> showTextEditorDialog(
  BuildContext context, {
  required String sessionId,
  required FileOpenData data,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) =>
        TextFileEditorDialog(sessionId: sessionId, data: data),
  );
}

class TextFileEditorDialog extends StatefulWidget {
  const TextFileEditorDialog({
    super.key,
    required this.sessionId,
    required this.data,
  });

  final String sessionId;
  final FileOpenData data;

  @override
  State<TextFileEditorDialog> createState() => _TextFileEditorDialogState();
}

class _TextFileEditorDialogState extends State<TextFileEditorDialog> {
  late final TextEditingController _controller;
  late final ValueNotifier<bool> _dirtyNotifier;
  late String _original;
  late BigInt _size;
  late String _modified;
  bool _saving = false;
  bool _allowPop = false;
  bool _closeDialogOpen = false;
  String? _error;

  bool get _dirty => _controller.text != _original;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.data.content);
    _dirtyNotifier = ValueNotifier(false);
    _original = widget.data.content;
    _size = widget.data.size;
    _modified = widget.data.modified;
    _controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _dirtyNotifier.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    final dirty = _controller.text != _original;
    if (_dirtyNotifier.value != dirty) _dirtyNotifier.value = dirty;
  }

  String get _baseName => widget.data.name.split(RegExp(r'[/\\]')).last;

  Future<bool> _save() async {
    if (_saving) return false;
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final remote = widget.data.remote;
    if (remote) {
      final write = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.t('save_to_remote_title')),
          content: Text(l10n.t('save_to_remote_message', {'name': _baseName})),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.t('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(l10n.t('write_remote')),
            ),
          ],
        ),
      );
      if (!mounted || write != true) return false;
    } else if (!mounted) {
      return false;
    }

    final text = _controller.text;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      FileSaveResultData res;
      try {
        res = await controller.bridge.filesSaveText(
          widget.sessionId,
          widget.data.pane,
          widget.data.name,
          content: text,
          expectedSize: _size,
          expectedModified: _modified,
        );
      } catch (e) {
        if (mounted) {
          setState(() {
            _saving = false;
            _error = l10n.t('save_failed');
          });
        }
        return false;
      }
      if (!mounted) return false;
      if (res.conflict) {
        final title = remote
            ? l10n.t('remote_conflict_title')
            : l10n.t('save_conflict_title');
        final message = remote
            ? l10n.t('remote_conflict_message')
            : l10n.t('save_conflict_message');
        final overwrite = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(l10n.t('cancel')),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError,
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(l10n.t('fm_conflict_overwrite')),
              ),
            ],
          ),
        );
        if (!mounted || overwrite != true) {
          setState(() => _saving = false);
          return false;
        }
        try {
          res = await controller.bridge.filesSaveText(
            widget.sessionId,
            widget.data.pane,
            widget.data.name,
            content: text,
            expectedSize: _size,
            expectedModified: _modified,
            force: true,
          );
        } catch (e) {
          if (mounted) {
            setState(() {
              _saving = false;
              _error = l10n.t('save_failed');
            });
          }
          return false;
        }
        if (!mounted) return false;
      }
      if (!res.ok) {
        setState(() {
          _saving = false;
          _error = res.message ?? l10n.t('save_failed');
        });
        return false;
      }
      setState(() {
        _saving = false;
        _original = text;
        _size = res.size;
        _modified = res.modified;
        _error = null;
      });
      _dirtyNotifier.value = _controller.text != _original;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.t(remote ? 'saved_to_remote' : 'saved'))),
      );
      return true;
    } finally {
      if (mounted && _saving) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _requestClose() async {
    if (_closeDialogOpen) return;
    if (!_dirty) {
      _closeNow();
      return;
    }
    _closeDialogOpen = true;
    final l10n = AppScope.of(context).l10n;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.t('unsaved_changes_title')),
        content: Text(l10n.t('unsaved_changes_message', {'name': _baseName})),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('discard'),
            child: Text(l10n.t('dont_save')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('save'),
            child: Text(l10n.t('save')),
          ),
        ],
      ),
    );
    _closeDialogOpen = false;
    if (!mounted || choice == null) return;
    if (choice == 'discard') {
      _closeNow();
      return;
    }
    if (choice == 'save') {
      final saved = await _save();
      if (saved && mounted) _closeNow();
    }
  }

  void _closeNow() {
    if (!mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final screen = MediaQuery.sizeOf(context);
    final width = math.min(920.0, math.max(320.0, screen.width - 40));
    final height = math.min(720.0, math.max(320.0, screen.height - 40));
    final subtitle = widget.data.remote
        ? '${l10n.t('text_editor_remote')} · ${widget.data.name}'
        : widget.data.localPath;

    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_requestClose());
      },
      child: Dialog(
        insetPadding: const EdgeInsets.all(20),
        child: SizedBox(
          width: width,
          height: height,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(
                LogicalKeyboardKey.keyS,
                control: true,
              ): () =>
                  unawaited(_save()),
              const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () =>
                  unawaited(_save()),
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  unawaited(_requestClose()),
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.edit_document,
                        size: 18,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _baseName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => unawaited(_requestClose()),
                        icon: const Icon(Icons.close, size: 18),
                        tooltip: l10n.t('close'),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 30,
                          height: 30,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                    child: TextField(
                      controller: _controller,
                      autofocus: true,
                      expands: true,
                      maxLines: null,
                      minLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      keyboardType: TextInputType.multiline,
                      autocorrect: false,
                      enableSuggestions: false,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      style: const TextStyle(
                        fontFamily: 'RsTerminalMono',
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                      decoration: const InputDecoration(
                        contentPadding: EdgeInsets.all(10),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 10, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: ValueListenableBuilder<bool>(
                          valueListenable: _dirtyNotifier,
                          builder: (context, dirty, _) => Row(
                            children: [
                              if (dirty) ...[
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFD99A2B),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Expanded(
                                child: Text(
                                  _error ??
                                      (dirty
                                          ? l10n.t('text_editor_modified')
                                          : ''),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: _error != null
                                        ? scheme.error
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => unawaited(_requestClose()),
                        child: Text(l10n.t('close')),
                      ),
                      const SizedBox(width: 4),
                      FilledButton.icon(
                        onPressed: _saving ? null : () => unawaited(_save()),
                        icon: _saving
                            ? const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.6,
                                ),
                              )
                            : const Icon(Icons.save_outlined, size: 16),
                        label: Text(l10n.t('save')),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
