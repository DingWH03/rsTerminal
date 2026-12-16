part of '../shell.dart';

class _CompactIconButton extends StatelessWidget {
  const _CompactIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.iconSize = 18,
    this.buttonSize = 30,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double iconSize;
  final double buttonSize;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: iconSize, color: color),
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(
        width: buttonSize,
        height: buttonSize,
      ),
      style: IconButton.styleFrom(
        minimumSize: Size(buttonSize, buttonSize),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
    );
  }
}

class _AppBar extends StatelessWidget implements PreferredSizeWidget {
  const _AppBar({
    required this.wide,
    required this.onHome,
    required this.onOpenSidebar,
  });

  final bool wide;
  final VoidCallback onHome;
  final ValueChanged<SidebarTab> onOpenSidebar;

  @override
  Size get preferredSize => const Size.fromHeight(44);

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AppBar(
      toolbarHeight: 44,
      titleSpacing: 4,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CompactIconButton(
            icon: Icons.terminal_rounded,
            tooltip: 'rsTerminal',
            onPressed: onHome,
            iconSize: 20,
            buttonSize: 32,
            color: scheme.primary,
          ),
          if (wide) ...[
            const SizedBox(width: 4),
            _MenuBar(onOpenSidebar: onOpenSidebar, onHome: onHome),
          ],
        ],
      ),
      actions: [
        if (wide) ...[
          _CompactIconButton(
            icon: Icons.home_outlined,
            tooltip: l10n.t('sidebar_home'),
            onPressed: onHome,
            iconSize: 18,
            buttonSize: 30,
          ),
          _CompactIconButton(
            icon: Icons.add_link,
            tooltip: l10n.t('new_connection'),
            onPressed: () => editConnection(context, null),
            iconSize: 18,
            buttonSize: 30,
          ),
          _CompactIconButton(
            icon: Icons.settings_outlined,
            tooltip: l10n.t('settings'),
            onPressed: () => openSettings(context),
            iconSize: 18,
            buttonSize: 30,
          ),
          PopupMenuButton<String>(
            tooltip: l10n.t('menu_help'),
            position: PopupMenuPosition.under,
            icon: const Icon(Icons.more_vert, size: 18),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            onSelected: (value) => _handleAppMenuValue(
              value,
              context,
              controller,
              onHome,
              onOpenSidebar,
            ),
            itemBuilder: (context) => _moreMenuEntries(l10n),
          ),
        ] else
          PopupMenuButton<String>(
            tooltip: l10n.t('menu_view'),
            position: PopupMenuPosition.under,
            icon: const Icon(Icons.more_vert, size: 18),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            onSelected: (value) => _handleAppMenuValue(
              value,
              context,
              controller,
              onHome,
              onOpenSidebar,
            ),
            itemBuilder: (context) => _allMenuEntries(l10n),
          ),
        const SizedBox(width: 4),
      ],
    );
  }
}

class _DesktopTitleBar extends StatelessWidget {
  const _DesktopTitleBar({
    required this.wide,
    required this.onHome,
    required this.onOpenSidebar,
    required this.onOpenDrawer,
    required this.onClose,
  });

  final bool wide;
  final VoidCallback onHome;
  final ValueChanged<SidebarTab> onOpenSidebar;
  final VoidCallback onOpenDrawer;
  final Future<void> Function() onClose;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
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
            if (!wide)
              _CompactIconButton(
                icon: Icons.menu,
                tooltip: l10n.t('menu_view_sidebar'),
                onPressed: onOpenDrawer,
                iconSize: 16,
                buttonSize: 28,
              ),
            _CompactIconButton(
              icon: Icons.terminal_rounded,
              tooltip: 'rsTerminal',
              onPressed: onHome,
              iconSize: 18,
              buttonSize: 28,
              color: scheme.primary,
            ),
            if (wide) _MenuBar(onOpenSidebar: onOpenSidebar, onHome: onHome),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => desktopWindow.startDragging(),
                onDoubleTap: () => desktopWindow.toggleMaximize(),
                child: const SizedBox.expand(),
              ),
            ),
            if (wide) ...[
              _CompactIconButton(
                icon: Icons.home_outlined,
                tooltip: l10n.t('sidebar_home'),
                onPressed: onHome,
                iconSize: 16,
                buttonSize: 28,
              ),
              _CompactIconButton(
                icon: Icons.add_link,
                tooltip: l10n.t('new_connection'),
                onPressed: () => editConnection(context, null),
                iconSize: 16,
                buttonSize: 28,
              ),
              _CompactIconButton(
                icon: Icons.settings_outlined,
                tooltip: l10n.t('settings'),
                onPressed: () => openSettings(context),
                iconSize: 16,
                buttonSize: 28,
              ),
              PopupMenuButton<String>(
                tooltip: l10n.t('menu_help'),
                position: PopupMenuPosition.under,
                icon: const Icon(Icons.more_vert, size: 16),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                onSelected: (value) => _handleAppMenuValue(
                  value,
                  context,
                  controller,
                  onHome,
                  onOpenSidebar,
                ),
                itemBuilder: (context) => _moreMenuEntries(l10n),
              ),
            ] else
              PopupMenuButton<String>(
                tooltip: l10n.t('menu_view'),
                position: PopupMenuPosition.under,
                icon: const Icon(Icons.more_vert, size: 16),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                onSelected: (value) => _handleAppMenuValue(
                  value,
                  context,
                  controller,
                  onHome,
                  onOpenSidebar,
                ),
                itemBuilder: (context) => _allMenuEntries(l10n),
              ),
            const SizedBox(width: 2),
            _WindowControls(onClose: onClose),
          ],
        ),
      ),
    );
  }
}

class _WindowControls extends StatelessWidget {
  const _WindowControls({required this.onClose});
  final Future<void> Function() onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppScope.l10n(context);
    return AnimatedBuilder(
      animation: desktopWindow,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _WindowButton(
            icon: Icons.remove,
            tooltip: l10n.t('minimize'),
            onTap: () => desktopWindow.minimize(),
          ),
          _WindowButton(
            icon: desktopWindow.maximized
                ? Icons.filter_none
                : Icons.crop_square,
            tooltip: desktopWindow.maximized
                ? l10n.t('restore')
                : l10n.t('maximize'),
            onTap: () => desktopWindow.toggleMaximize(),
          ),
          _WindowButton(
            icon: Icons.close,
            tooltip: l10n.t('close'),
            danger: true,
            onTap: () => onClose(),
          ),
        ],
      ),
    );
  }
}

class _WindowButton extends StatefulWidget {
  const _WindowButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool danger;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = _hover
        ? (widget.danger
              ? const Color(0xFFE81123)
              : scheme.surfaceContainerHighest)
        : Colors.transparent;
    final fg = _hover && widget.danger ? Colors.white : scheme.onSurfaceVariant;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 80),
            width: 36,
            height: 33,
            color: bg,
            child: Icon(widget.icon, size: 14, color: fg),
          ),
        ),
      ),
    );
  }
}
