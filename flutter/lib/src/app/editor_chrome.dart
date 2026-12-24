import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../features/files/editor_state.dart';
import '../features/settings/settings_page.dart';
import '../shared/anchored_menu.dart';
import '../shared/motion.dart';
import '../shared/window_title_bar.dart';
import 'app_controller.dart';
import 'app_shortcuts.dart';
import 'l10n.dart';
import 'window_chrome.dart';

part 'editor_title_bar.dart';

/// Shared editor menu bar / title switcher used by the desktop standalone
/// editor window and the web `/editor` page.
bool handleEditorShortcut(AppController controller, String action) {
  switch (action) {
    case 'editor.save':
      unawaited(controller.saveActiveEditorDocument());
      return true;
    case 'editor.saveAll':
      unawaited(controller.saveAllEditorDocuments());
      return true;
    case 'editor.close':
      controller.closeActiveEditorDocument();
      return true;
    case 'editor.closeAll':
      unawaited(controller.closeAllEditorDocuments());
      return true;
    case 'editor.find':
      unawaited(controller.focusActiveEditorSearch());
      return true;
    case 'editor.findNext':
      final next = controller.activeEditorDocument?.findNext;
      if (next != null) unawaited(next());
      return true;
    case 'editor.findPrev':
      final prev = controller.activeEditorDocument?.findPrev;
      if (prev != null) unawaited(prev());
      return true;
  }
  return false;
}

/// Wires global + editor keyboard shortcuts around an editor surface.
class EditorShortcutLayer extends StatefulWidget {
  const EditorShortcutLayer({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    required this.child,
    this.onToggleFullscreen,
    this.registerGlobalShortcuts = true,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;
  final VoidCallback? onToggleFullscreen;
  final Widget child;

  /// Whether this layer owns the process-wide global shortcut handlers.
  /// Embedded editor panes share the main shell's handlers instead.
  final bool registerGlobalShortcuts;

  @override
  State<EditorShortcutLayer> createState() => _EditorShortcutLayerState();
}

class _EditorShortcutLayerState extends State<EditorShortcutLayer> {
  @override
  void initState() {
    super.initState();
    register();
  }

  @override
  void didUpdateWidget(covariant EditorShortcutLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onOpenSettings != widget.onOpenSettings ||
        oldWidget.onToggleFullscreen != widget.onToggleFullscreen ||
        oldWidget.registerGlobalShortcuts != widget.registerGlobalShortcuts) {
      register();
    }
  }

  void register() {
    final registry = AppShortcutRegistry.instance;
    if (!widget.registerGlobalShortcuts) {
      registry.clearGlobalHandlers(this);
      return;
    }
    registry.setGlobalHandlers(this, {
      'app.openSettings': widget.onOpenSettings,
      if (widget.onToggleFullscreen != null)
        'app.toggleFullscreen': widget.onToggleFullscreen!,
    });
  }

  @override
  void dispose() {
    AppShortcutRegistry.instance.clearGlobalHandlers(this);
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final handled = AppShortcutRegistry.instance.handle(
      event,
      ShortcutScope.editor,
      (action) => handleEditorShortcut(widget.controller, action),
    );
    return handled ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _handleKeyEvent,
      child: widget.child,
    );
  }
}

/// Full-screen modal task switcher for files open in the standalone editor.
Future<void> showEditorFileSwitcher(
  BuildContext context,
  AppController controller,
) async {
  final docs = <({String key, EditorDocumentHandle handle})>[];
  for (final key in controller.editorTabOrder) {
    if (!key.startsWith('doc:')) continue;
    final handle = controller.editorDocuments[key.substring(4)];
    if (handle != null) docs.add((key: key, handle: handle));
  }
  if (docs.isEmpty) return;
  final l10n = controller.l10n;
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: .16),
    transitionDuration: kMotionNormal,
    pageBuilder: (dialogContext, _, _) => SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: 44),
          child: _EditorSwitcherPanel(
            controller: controller,
            l10n: l10n,
            docs: docs,
          ),
        ),
      ),
    ),
    transitionBuilder: (context, animation, _, child) {
      final t = kMotionCurve.transform(animation.value);
      return Opacity(
        opacity: t,
        child: Transform.scale(
          scale: 0.96 + 0.04 * t,
          alignment: Alignment.topCenter,
          child: child,
        ),
      );
    },
  );
}

class _EditorSwitcherPanel extends StatefulWidget {
  const _EditorSwitcherPanel({
    required this.controller,
    required this.l10n,
    required this.docs,
  });

  final AppController controller;
  final L10n l10n;
  final List<({String key, EditorDocumentHandle handle})> docs;

  @override
  State<_EditorSwitcherPanel> createState() => _EditorSwitcherPanelState();
}

class _EditorSwitcherPanelState extends State<_EditorSwitcherPanel> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  List<({String key, EditorDocumentHandle handle})> get _filtered {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return widget.docs;
    return widget.docs
        .where((entry) {
          final handle = entry.handle;
          return handle.data.name.toLowerCase().contains(query) ||
              handle.data.localPath.toLowerCase().contains(query);
        })
        .toList(growable: false);
  }

  void _select(String key) {
    widget.controller.setActiveEditorTab(key);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = widget.l10n;
    final screen = MediaQuery.sizeOf(context);
    final width = (screen.width - 24).clamp(280.0, 440.0);
    final maxHeight = (screen.height * 0.6).clamp(240.0, 560.0);
    final docs = _filtered;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Material(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: 14,
        shadowColor: Colors.black.withValues(alpha: .3),
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width, maxHeight: maxHeight),
          child: SizedBox(
            width: width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                  child: TextField(
                    key: const ValueKey('editor-switcher-search'),
                    controller: _searchController,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) {
                      if (docs.isNotEmpty) _select(docs.first.key);
                    },
                    style: const TextStyle(fontSize: 12),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: l10n.t('editor_switcher_search_hint'),
                      hintStyle: const TextStyle(fontSize: 12),
                      prefixIcon: const Icon(Icons.search, size: 16),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 30,
                        minHeight: 30,
                      ),
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: l10n.t('close'),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.close, size: 14),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 28,
                                height: 28,
                              ),
                            ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                    ),
                  ),
                ),
                Divider(height: 1, color: scheme.outlineVariant),
                Flexible(
                  child: docs.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 22,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.search_off,
                                size: 24,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                l10n.t('editor_switcher_no_results'),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        )
                      : Scrollbar(
                          controller: _scrollController,
                          thumbVisibility: docs.length > 8,
                          child: ListView.builder(
                            controller: _scrollController,
                            shrinkWrap: true,
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            itemCount: docs.length,
                            itemBuilder: (context, index) {
                              final entry = docs[index];
                              final handle = entry.handle;
                              final active =
                                  widget.controller.activeEditorTabKey ==
                                  entry.key;
                              final originalIndex = widget.docs.indexOf(entry);
                              final number = originalIndex >= 0
                                  ? originalIndex + 1
                                  : index + 1;
                              final name = handle.data.name
                                  .split(RegExp(r'[/\\]'))
                                  .last;
                              final path = handle.data.localPath.isNotEmpty
                                  ? handle.data.localPath
                                  : handle.data.name;
                              return ValueListenableBuilder<bool>(
                                valueListenable: handle.dirty,
                                builder: (context, dirty, _) => Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                  ),
                                  child: Material(
                                    color: active
                                        ? scheme.secondaryContainer.withValues(
                                            alpha: .72,
                                          )
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(6),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: () => _select(entry.key),
                                      child: SizedBox(
                                        height: 46,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                          ),
                                          child: Row(
                                            children: [
                                              SizedBox(
                                                width: 24,
                                                child: Text(
                                                  '$number.',
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w600,
                                                    color: active
                                                        ? scheme
                                                              .onSecondaryContainer
                                                        : scheme
                                                              .onSurfaceVariant,
                                                    fontFeatures: const [
                                                      FontFeature.tabularFigures(),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              Icon(
                                                Icons.edit_document,
                                                size: 17,
                                                color: active
                                                    ? scheme.primary
                                                    : scheme.onSurfaceVariant,
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Column(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Flexible(
                                                          child: Text(
                                                            name,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: TextStyle(
                                                              fontSize: 12,
                                                              fontWeight: active
                                                                  ? FontWeight
                                                                        .w600
                                                                  : FontWeight
                                                                        .w500,
                                                            ),
                                                          ),
                                                        ),
                                                        if (dirty) ...[
                                                          const SizedBox(
                                                            width: 5,
                                                          ),
                                                          Semantics(
                                                            label: l10n.t(
                                                              'editor_tab_unsaved',
                                                            ),
                                                            child: Container(
                                                              width: 6.5,
                                                              height: 6.5,
                                                              decoration:
                                                                  const BoxDecoration(
                                                                    color: Color(
                                                                      0xFFD99A2B,
                                                                    ),
                                                                    shape: BoxShape
                                                                        .circle,
                                                                  ),
                                                            ),
                                                          ),
                                                        ],
                                                      ],
                                                    ),
                                                    Text(
                                                      path,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        color: scheme
                                                            .onSurfaceVariant,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              if (active)
                                                Icon(
                                                  Icons.check_circle,
                                                  size: 17,
                                                  color: scheme.primary,
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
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
