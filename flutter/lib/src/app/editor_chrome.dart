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
  });

  final AppController controller;
  final VoidCallback onOpenSettings;
  final VoidCallback? onToggleFullscreen;
  final Widget child;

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
        oldWidget.onToggleFullscreen != widget.onToggleFullscreen) {
      register();
    }
  }

  void register() {
    AppShortcutRegistry.instance.setGlobalHandlers(this, {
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

class EditorTitleBar extends StatelessWidget {
  const EditorTitleBar({
    super.key,
    required this.controller,
    required this.l10n,
    required this.onOpenSettings,
    this.onClose,
    this.showWindowControls = false,
  });

  final AppController controller;
  final L10n l10n;
  final Future<void> Function()? onClose;
  final ValueChanged<SettingsTab> onOpenSettings;
  final bool showWindowControls;

  String _shortcutLabel(String action) =>
      AppShortcutRegistry.instance.currentLabel(action);

  Widget? _shortcutTrailing(BuildContext context, String action) {
    final label = _shortcutLabel(action);
    if (label.isEmpty) return null;
    return Text(
      label,
      style: TextStyle(
        fontSize: 10,
        fontFamily: 'RsTerminalMono',
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = controller.activeEditorDocument;
    final hasDocs = controller.editorDocuments.isNotEmpty;
    final fontSize = controller.prefs.editorFontSize;
    final showSearch = controller.prefs.editorShowSearch;
    final activeName = active?.data.name.split(RegExp(r'[/\\]')).last;
    return Material(
      color: scheme.surfaceContainerLow,
      child: Container(
        height: 34,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
        ),
        child: Row(
          children: [
            const SizedBox(width: 2),
            TitleBarMenuButton(
              label: l10n.t('menu_file'),
              menuWidth: 240,
              entries: [
                AnchoredMenuItem(
                  label: l10n.t('shortcut_editor_save'),
                  icon: Icons.save_outlined,
                  trailing: _shortcutTrailing(context, 'editor.save'),
                  enabled: active != null,
                  onSelected: () =>
                      unawaited(controller.saveActiveEditorDocument()),
                ),
                AnchoredMenuItem(
                  label: l10n.t('shortcut_editor_save_all'),
                  icon: Icons.done_all,
                  trailing: _shortcutTrailing(context, 'editor.saveAll'),
                  enabled: hasDocs,
                  onSelected: () =>
                      unawaited(controller.saveAllEditorDocuments()),
                ),
                const AnchoredMenuDivider(),
                AnchoredMenuItem(
                  label: l10n.t('shortcut_editor_close'),
                  icon: Icons.close,
                  trailing: _shortcutTrailing(context, 'editor.close'),
                  enabled: active != null,
                  onSelected: controller.closeActiveEditorDocument,
                ),
                AnchoredMenuItem(
                  label: l10n.t('shortcut_editor_close_all'),
                  icon: Icons.close,
                  trailing: _shortcutTrailing(context, 'editor.closeAll'),
                  enabled: hasDocs,
                  onSelected: () =>
                      unawaited(controller.closeAllEditorDocuments()),
                ),
              ],
            ),
            TitleBarMenuButton(
              label: l10n.t('menu_edit'),
              menuWidth: 210,
              entries: [
                AnchoredMenuItem(
                  label: l10n.t('menu_edit_undo'),
                  icon: Icons.undo,
                  enabled: active != null,
                  onSelected: () =>
                      controller.runActiveEditorEditCommand('undo'),
                ),
                AnchoredMenuItem(
                  label: l10n.t('menu_edit_redo'),
                  icon: Icons.redo,
                  enabled: active != null,
                  onSelected: () =>
                      controller.runActiveEditorEditCommand('redo'),
                ),
                const AnchoredMenuDivider(),
                AnchoredMenuItem(
                  label: l10n.t('menu_edit_cut'),
                  icon: Icons.content_cut,
                  enabled: active != null,
                  onSelected: () =>
                      controller.runActiveEditorEditCommand('cut'),
                ),
                AnchoredMenuItem(
                  label: l10n.t('menu_edit_copy'),
                  icon: Icons.content_copy,
                  enabled: active != null,
                  onSelected: () =>
                      controller.runActiveEditorEditCommand('copy'),
                ),
                AnchoredMenuItem(
                  label: l10n.t('menu_edit_paste'),
                  icon: Icons.content_paste,
                  enabled: active != null,
                  onSelected: () =>
                      controller.runActiveEditorEditCommand('paste'),
                ),
                const AnchoredMenuDivider(),
                AnchoredMenuItem(
                  label: l10n.t('menu_edit_select_all'),
                  icon: Icons.select_all,
                  enabled: active != null,
                  onSelected: () =>
                      controller.runActiveEditorEditCommand('selectAll'),
                ),
              ],
            ),
            TitleBarMenuButton(
              label: l10n.t('menu_view'),
              menuWidth: 230,
              entries: [
                AnchoredMenuItem(
                  label: l10n.t('menu_view_search_sidebar'),
                  icon: Icons.manage_search,
                  checked: showSearch,
                  trailing: _shortcutTrailing(context, 'editor.find'),
                  onSelected: () {
                    if (showSearch) {
                      unawaited(controller.setEditorShowSearch(false));
                    } else {
                      unawaited(controller.focusActiveEditorSearch());
                    }
                  },
                ),
                AnchoredMenuItem(
                  label: l10n.t('menu_view_word_wrap'),
                  icon: Icons.wrap_text,
                  checked: controller.prefs.editorWordWrap,
                  onSelected: () => unawaited(
                    controller.setEditorWordWrap(
                      !controller.prefs.editorWordWrap,
                    ),
                  ),
                ),
                const AnchoredMenuDivider(),
                AnchoredMenuItem(
                  label: l10n.t('editor_pref_font_larger'),
                  icon: Icons.text_increase,
                  enabled: fontSize < 32,
                  onSelected: () =>
                      unawaited(controller.adjustEditorFontSize(1)),
                ),
                AnchoredMenuItem(
                  label: l10n.t('editor_pref_font_smaller'),
                  icon: Icons.text_decrease,
                  enabled: fontSize > 8,
                  onSelected: () =>
                      unawaited(controller.adjustEditorFontSize(-1)),
                ),
                AnchoredMenuItem(
                  label: l10n.t('editor_pref_font_reset'),
                  icon: Icons.restart_alt,
                  enabled: fontSize != 12,
                  onSelected: () => unawaited(controller.resetEditorFontSize()),
                ),
                if (showWindowControls) ...[
                  const AnchoredMenuDivider(),
                  AnchoredMenuItem(
                    label: l10n.t(
                      desktopWindow.fullScreen
                          ? 'menu_view_exit_fullscreen'
                          : 'menu_view_fullscreen',
                    ),
                    icon: desktopWindow.fullScreen
                        ? Icons.fullscreen_exit
                        : Icons.fullscreen,
                    onSelected: () =>
                        unawaited(desktopWindow.toggleFullScreen()),
                  ),
                ],
              ],
            ),
            TitleBarMenuButton(
              label: l10n.t('menu_preferences'),
              entries: [
                AnchoredMenuItem(
                  label: l10n.t('menu_settings'),
                  icon: Icons.settings_outlined,
                  onSelected: () => onOpenSettings(SettingsTab.general),
                ),
                AnchoredMenuItem(
                  label: l10n.t('settings_tab_shortcuts'),
                  icon: Icons.keyboard_outlined,
                  onSelected: () => onOpenSettings(SettingsTab.shortcuts),
                ),
                const AnchoredMenuDivider(),
                AnchoredMenuItem(
                  label: l10n.t('menu_about'),
                  icon: Icons.info_outline,
                  onSelected: () => onOpenSettings(SettingsTab.about),
                ),
              ],
            ),
            Expanded(
              child: EditorSwitcherTitle(
                controller: controller,
                l10n: l10n,
                activeName: activeName,
              ),
            ),
            if (showWindowControls && onClose != null)
              WindowControlButtons(l10n: l10n, onClose: onClose!),
          ],
        ),
      ),
    );
  }
}

class EditorSwitcherTitle extends StatefulWidget {
  const EditorSwitcherTitle({
    super.key,
    required this.controller,
    required this.l10n,
    required this.activeName,
  });

  final AppController controller;
  final L10n l10n;
  final String? activeName;

  @override
  State<EditorSwitcherTitle> createState() => _EditorSwitcherTitleState();
}

class _EditorSwitcherTitleState extends State<EditorSwitcherTitle> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final controller = widget.controller;
    final hasDocs = controller.editorTabOrder.isNotEmpty;
    final title = widget.activeName == null
        ? widget.l10n.t('editor_window_title')
        : '${widget.activeName} — ${widget.l10n.t('editor_window_title')}';
    return Stack(
      alignment: Alignment.center,
      children: [
        // Separate drag / double-click region so single clicks on the title
        // chip never wait for the double-tap timeout.
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => unawaited(desktopWindow.startDragging()),
            onDoubleTap: () => unawaited(desktopWindow.toggleMaximize()),
            child: const SizedBox.expand(),
          ),
        ),
        MouseRegion(
          cursor: hasDocs ? SystemMouseCursors.click : SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: hasDocs
                ? () => unawaited(showEditorFileSwitcher(context, controller))
                : null,
            onPanStart: (_) => unawaited(desktopWindow.startDragging()),
            child: Tooltip(
              message: hasDocs
                  ? widget.l10n.t('editor_switcher_hint')
                  : widget.l10n.t('editor_window_title'),
              waitDuration: const Duration(milliseconds: 550),
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: _hover && hasDocs
                      ? scheme.onSurface.withValues(alpha: .06)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasDocs) ...[
                      Icon(
                        Icons.edit_document,
                        size: 14,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (hasDocs) ...[
                      const SizedBox(width: 3),
                      Icon(
                        Icons.expand_more,
                        size: 15,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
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
