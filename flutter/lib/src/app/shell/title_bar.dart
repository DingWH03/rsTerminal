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
    required this.taskSwitcherOpen,
    required this.onToggleTaskSwitcher,
    required this.terminalFullscreen,
    required this.onToggleFullscreen,
  });

  final bool wide;
  final VoidCallback onHome;
  final ValueChanged<SidebarTab> onOpenSidebar;
  final bool taskSwitcherOpen;
  final VoidCallback onToggleTaskSwitcher;
  final bool terminalFullscreen;
  final VoidCallback onToggleFullscreen;

  @override
  Size get preferredSize => const Size.fromHeight(44);

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    return AppBar(
      toolbarHeight: 44,
      titleSpacing: 4,
      centerTitle: true,
      title: _ActiveWindowTitle(
        active: taskSwitcherOpen,
        onTap: onToggleTaskSwitcher,
      ),
      actions: [
        _rightMenuButton(
          context: context,
          controller: controller,
          onHome: onHome,
          onOpenSidebar: onOpenSidebar,
          terminalFullscreen: terminalFullscreen,
          onToggleFullscreen: onToggleFullscreen,
          iconSize: 18,
          buttonSize: 30,
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}

class _ActiveWindowTitle extends StatelessWidget {
  const _ActiveWindowTitle({
    required this.active,
    required this.onTap,
    this.onDragStart,
  });

  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onDragStart;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final session = controller.focusedSession;
    final canSwitch = controller.sessions.isNotEmpty;
    Widget content;
    if (session == null) {
      content = Text(
        l10n.t('app_title'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: scheme.onSurfaceVariant,
        ),
      );
    } else {
      final stateColor = session.state == 'connected'
          ? const Color(0xFF3FB27F)
          : session.state == 'connecting'
          ? const Color(0xFFD99A2B)
          : scheme.error;
      final iconColor = session.kind == 'files'
          ? scheme.primary
          : connectionColor(context, session.connType);
      final cwd = session.cwd;
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            session.kind == 'files'
                ? Icons.folder_open_outlined
                : connectionIcon(session.connType),
            size: 14,
            color: iconColor,
          ),
          const SizedBox(width: 6),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: stateColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '${controller.sessions.indexWhere((s) => s.id == session.id) + 1}. ${session.label}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (session.kind == 'terminal' && cwd != null && cwd.isNotEmpty) ...[
            const SizedBox(width: 6),
            Text(
              '—',
              style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                cwd,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onSurfaceVariant,
                  fontFamily: 'RsTerminalMono',
                ),
              ),
            ),
          ],
        ],
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: onDragStart == null ? null : (_) => onDragStart!(),
      child: Tooltip(
        message: l10n.t('task_switcher_title'),
        waitDuration: const Duration(milliseconds: 450),
        child: MouseRegion(
          cursor: canSwitch
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          child: Material(
            color: active
                ? scheme.secondaryContainer.withValues(alpha: .75)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              onTap: canSwitch ? onTap : null,
              borderRadius: BorderRadius.circular(8),
              hoverColor: scheme.onSurface.withValues(alpha: .06),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: content,
              ),
            ),
          ),
        ),
      ),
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
    required this.sidebarVisible,
    required this.onToggleSidebar,
    required this.taskSwitcherOpen,
    required this.onToggleTaskSwitcher,
    required this.terminalFullscreen,
    required this.onToggleFullscreen,
  });

  final bool wide;
  final VoidCallback onHome;
  final ValueChanged<SidebarTab> onOpenSidebar;
  final VoidCallback onOpenDrawer;
  final Future<void> Function() onClose;
  final bool sidebarVisible;
  final VoidCallback onToggleSidebar;
  final bool taskSwitcherOpen;
  final VoidCallback onToggleTaskSwitcher;
  final bool terminalFullscreen;
  final VoidCallback onToggleFullscreen;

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
              tooltip: 'RsTerminal',
              onPressed: onHome,
              iconSize: 18,
              buttonSize: 28,
              color: scheme.primary,
            ),
            if (wide)
              _MenuBar(
                onOpenSidebar: onOpenSidebar,
                onHome: onHome,
                sidebarVisible: sidebarVisible,
                onToggleSidebar: onToggleSidebar,
                terminalStatusBar: controller.prefs.terminalStatusBar,
                onToggleTerminalStatusBar: () => controller
                    .setTerminalStatusBar(!controller.prefs.terminalStatusBar),
                terminalFullscreen: terminalFullscreen,
                canFullscreen: controller.focusedSession?.kind == 'terminal',
                onToggleFullscreen: onToggleFullscreen,
              ),
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (_) => desktopWindow.startDragging(),
                      onDoubleTap: () => desktopWindow.toggleMaximize(),
                      child: const SizedBox.expand(),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: _ActiveWindowTitle(
                      active: taskSwitcherOpen,
                      onTap: onToggleTaskSwitcher,
                      onDragStart: () => desktopWindow.startDragging(),
                    ),
                  ),
                ],
              ),
            ),
            _rightMenuButton(
              context: context,
              controller: controller,
              onHome: onHome,
              onOpenSidebar: onOpenSidebar,
              terminalFullscreen: terminalFullscreen,
              onToggleFullscreen: onToggleFullscreen,
              iconSize: 16,
              buttonSize: 28,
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

class _FullscreenExitButton extends StatelessWidget {
  const _FullscreenExitButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppScope.l10n(context);
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: l10n.t('menu_view_exit_fullscreen'),
      child: Material(
        color: scheme.surfaceContainerHigh.withValues(alpha: .78),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .6)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            width: 32,
            height: 32,
            child: Icon(
              Icons.fullscreen_exit,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
