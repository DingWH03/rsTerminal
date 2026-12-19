part of '../shell.dart';

sealed class _MenuEntry {
  const _MenuEntry();
}

class _MenuItem extends _MenuEntry {
  const _MenuItem({
    required this.label,
    required this.onSelected,
    this.icon,
    this.checked,
  });

  final String label;
  final VoidCallback onSelected;
  final IconData? icon;
  final bool? checked;
}

class _MenuDivider extends _MenuEntry {
  const _MenuDivider();
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.item});

  final _MenuItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final checked = item.checked;
    Widget? leading;
    if (checked != null) {
      if (checked) {
        leading = Icon(Icons.check, size: 15, color: scheme.primary);
      }
    } else if (item.icon != null) {
      leading = Icon(item.icon, size: 15, color: scheme.onSurfaceVariant);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          SizedBox(width: 20, child: Center(child: leading)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: scheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}

ShapeBorder _menuShape(ColorScheme scheme) => RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(8),
  side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .55)),
);

class _AnchoredMenuButton extends StatefulWidget {
  const _AnchoredMenuButton({
    required this.tooltip,
    required this.entries,
    required this.child,
    this.menuWidth = 220,
  });

  final String tooltip;
  final List<_MenuEntry> entries;
  final Widget child;
  final double menuWidth;

  @override
  State<_AnchoredMenuButton> createState() => _AnchoredMenuButtonState();
}

class _AnchoredMenuButtonState extends State<_AnchoredMenuButton>
    with SingleTickerProviderStateMixin {
  final LayerLink _link = LayerLink();
  final GlobalKey _anchorKey = GlobalKey();
  final Object _tapGroup = Object();
  OverlayEntry? _entry;
  late final AnimationController _controller;
  late final CurvedAnimation _curve;
  bool _open = false;
  bool _hovered = false;
  bool _alignRight = false;
  double _menuWidth = 220;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
      reverseDuration: const Duration(milliseconds: 100),
    );
    _curve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInQuad,
    );
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    _entry?.remove();
    _entry = null;
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  bool _handleKey(KeyEvent event) {
    if (_open &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _close();
      return true;
    }
    return false;
  }

  void _toggle() {
    if (_open) {
      _close();
    } else {
      _openMenu();
    }
  }

  void _openMenu() {
    if (_open) return;
    final anchorBox =
        _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context, rootOverlay: true);
    final overlayBox = overlay.context.findRenderObject() as RenderBox?;
    var alignRight = false;
    var menuWidth = widget.menuWidth;
    if (anchorBox != null && overlayBox != null && overlayBox.hasSize) {
      final topLeft = anchorBox.localToGlobal(Offset.zero);
      final width = overlayBox.size.width;
      alignRight = topLeft.dx + anchorBox.size.width / 2 > width / 2;
      menuWidth = widget.menuWidth.clamp(160.0, width - 16);
    }
    _alignRight = alignRight;
    _menuWidth = menuWidth;
    _open = true;
    final entry = OverlayEntry(builder: _buildOverlay);
    _entry = entry;
    overlay.insert(entry);
    HardwareKeyboard.instance.addHandler(_handleKey);
    _controller.forward(from: 0);
    if (mounted) setState(() {});
  }

  Future<void> _close({int? selectIndex}) async {
    if (!_open) return;
    _open = false;
    try {
      await _controller.reverse();
    } catch (_) {}
    if (!mounted) return;
    HardwareKeyboard.instance.removeHandler(_handleKey);
    _entry?.remove();
    _entry = null;
    if (selectIndex != null && selectIndex >= 0) {
      final entry = widget.entries[selectIndex];
      if (entry is _MenuItem) entry.onSelected();
    }
    if (mounted) setState(() {});
  }

  Widget _buildOverlay(BuildContext context) {
    final menu = AnimatedBuilder(
      animation: _curve,
      builder: (context, child) {
        final t = _curve.value.clamp(0.0, 1.0);
        return Opacity(
          opacity: t,
          child: Transform.scale(
            scale: 0.86 + 0.14 * t,
            alignment: _alignRight ? Alignment.topRight : Alignment.topLeft,
            child: child,
          ),
        );
      },
      child: _AnchoredMenuSurface(
        width: _menuWidth,
        entries: widget.entries,
        onSelected: (index) => _close(selectIndex: index),
      ),
    );
    return Stack(
      children: [
        CompositedTransformFollower(
          link: _link,
          showWhenUnlinked: false,
          targetAnchor: _alignRight
              ? Alignment.bottomRight
              : Alignment.bottomLeft,
          followerAnchor: _alignRight ? Alignment.topRight : Alignment.topLeft,
          offset: const Offset(0, 2),
          child: TapRegion(
            groupId: _tapGroup,
            behavior: HitTestBehavior.opaque,
            onTapOutside: (_) => _close(),
            child: menu,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const radius = BorderRadius.all(Radius.circular(6));
    final highlight = _open
        ? scheme.onSurface.withValues(alpha: .10)
        : _hovered
        ? scheme.onSurface.withValues(alpha: .06)
        : Colors.transparent;
    return TapRegion(
      groupId: _tapGroup,
      behavior: HitTestBehavior.opaque,
      child: CompositedTransformTarget(
        link: _link,
        child: Tooltip(
          message: widget.tooltip,
          waitDuration: const Duration(milliseconds: 450),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: InkWell(
              onTap: _toggle,
              borderRadius: radius,
              child: Container(
                key: _anchorKey,
                decoration: BoxDecoration(
                  color: highlight,
                  borderRadius: radius,
                ),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AnchoredMenuSurface extends StatelessWidget {
  const _AnchoredMenuSurface({
    required this.width,
    required this.entries,
    required this.onSelected,
  });

  final double width;
  final List<_MenuEntry> entries;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: .28),
      shape: _menuShape(scheme),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < entries.length; i++)
                if (entries[i] case final _MenuItem item)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(5),
                      hoverColor: scheme.onSurface.withValues(alpha: .08),
                      onTap: () => onSelected(i),
                      child: SizedBox(height: 31, child: _MenuRow(item: item)),
                    ),
                  )
                else if (entries[i] is _MenuDivider)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Divider(
                      height: 1,
                      thickness: 1,
                      color: scheme.outlineVariant.withValues(alpha: .55),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _menuButton({
  required String tooltip,
  required List<_MenuEntry> entries,
  required Widget child,
  double minWidth = 220,
}) {
  return _AnchoredMenuButton(
    tooltip: tooltip,
    entries: entries,
    menuWidth: minWidth,
    child: child,
  );
}

List<_MenuEntry> _appMenuEntries(
  BuildContext context,
  AppController controller, {
  required VoidCallback onHome,
  required ValueChanged<SidebarTab> onOpenSidebar,
}) {
  final l10n = controller.l10n;
  return [
    _MenuItem(
      label: l10n.t('sidebar_home'),
      icon: Icons.home_outlined,
      onSelected: onHome,
    ),
    const _MenuDivider(),
    _MenuItem(
      label: l10n.t('sidebar_tab_active'),
      icon: Icons.layers_outlined,
      onSelected: () => onOpenSidebar(SidebarTab.active),
    ),
    _MenuItem(
      label: l10n.t('sidebar_connections'),
      icon: Icons.cable_outlined,
      onSelected: () => onOpenSidebar(SidebarTab.connections),
    ),
    _MenuItem(
      label: l10n.t('sidebar_tab_files'),
      icon: Icons.folder_outlined,
      onSelected: () => onOpenSidebar(SidebarTab.files),
    ),
    _MenuItem(
      label: l10n.t('sidebar_tab_monitor'),
      icon: Icons.monitor_heart_outlined,
      onSelected: () => onOpenSidebar(SidebarTab.monitor),
    ),
    if (controller.focusedSession?.kind == 'terminal') ...[
      const _MenuDivider(),
      _MenuItem(
        label: l10n.t('terminal_keyboard_toggle'),
        checked: controller.virtualKeyboardVisible,
        onSelected: controller.toggleVirtualKeyboard,
      ),
    ],
    const _MenuDivider(),
    _MenuItem(
      label: l10n.t('menu_settings'),
      icon: Icons.settings_outlined,
      onSelected: () => openSettings(context),
    ),
  ];
}

Widget _rightMenuButton({
  required BuildContext context,
  required AppController controller,
  required VoidCallback onHome,
  required ValueChanged<SidebarTab> onOpenSidebar,
  required double iconSize,
  required double buttonSize,
}) {
  return _menuButton(
    tooltip: controller.l10n.t('menu_view'),
    entries: _appMenuEntries(
      context,
      controller,
      onHome: onHome,
      onOpenSidebar: onOpenSidebar,
    ),
    child: SizedBox(
      width: buttonSize,
      height: buttonSize,
      child: Icon(
        Icons.more_vert,
        size: iconSize,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _MenuBar extends StatelessWidget {
  const _MenuBar({
    required this.onOpenSidebar,
    required this.onHome,
    required this.sidebarVisible,
    required this.onToggleSidebar,
  });

  final ValueChanged<SidebarTab> onOpenSidebar;
  final VoidCallback onHome;
  final bool sidebarVisible;
  final VoidCallback onToggleSidebar;

  @override
  Widget build(BuildContext context) {
    final l10n = AppScope.l10n(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _MenuButton(
          label: l10n.t('menu_connection'),
          entries: [
            _MenuItem(
              label: l10n.t('menu_connection_new'),
              icon: Icons.add,
              onSelected: () => editConnection(context, null),
            ),
            _MenuItem(
              label: l10n.t('menu_connection_open'),
              icon: Icons.cable_outlined,
              onSelected: () => onOpenSidebar(SidebarTab.connections),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_commands'),
          entries: [
            _MenuItem(
              label: l10n.t('menu_commands_new'),
              icon: Icons.bolt_outlined,
              onSelected: () => editCommand(context, null),
            ),
            _MenuItem(
              label: l10n.t('menu_commands_manage'),
              icon: Icons.playlist_play,
              onSelected: () => onOpenSidebar(SidebarTab.commands),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_view'),
          entries: [
            _MenuItem(
              label: l10n.t('menu_view_show_sidebar'),
              icon: Icons.view_sidebar_outlined,
              checked: sidebarVisible,
              onSelected: onToggleSidebar,
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_preferences'),
          entries: [
            _MenuItem(
              label: l10n.t('menu_settings'),
              icon: Icons.settings_outlined,
              onSelected: () => openSettings(context),
            ),
            _MenuItem(
              label: l10n.t('menu_preferences_users'),
              icon: Icons.people_outline,
              onSelected: () => openSettings(context, tab: SettingsTab.users),
            ),
          ],
        ),
        _MenuButton(
          label: l10n.t('menu_help'),
          entries: [
            _MenuItem(
              label: l10n.t('menu_about'),
              icon: Icons.info_outline,
              onSelected: () => showAbout(context),
            ),
          ],
        ),
      ],
    );
  }
}

class _MenuButton extends StatelessWidget {
  const _MenuButton({required this.label, required this.entries});

  final String label;
  final List<_MenuEntry> entries;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _menuButton(
      tooltip: label,
      entries: entries,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Text(
          label,
          style: TextStyle(fontSize: 12.5, color: scheme.onSurface),
        ),
      ),
    );
  }
}
