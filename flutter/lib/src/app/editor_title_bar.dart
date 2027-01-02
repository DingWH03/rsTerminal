part of 'editor_chrome.dart';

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
        height: kDesktopTitleBarHeight,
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
                height: 26,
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
