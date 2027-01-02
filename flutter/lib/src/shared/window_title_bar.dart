import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_tokens.dart';
import '../app/l10n.dart';
import '../app/window_chrome.dart';
import 'anchored_menu.dart';
import 'motion.dart';

/// Height of the custom desktop title bars.
const double kDesktopTitleBarHeight = 30.0;

/// Compact text menu button used in the custom desktop title bar.
class TitleBarMenuButton extends StatelessWidget {
  const TitleBarMenuButton({
    super.key,
    required this.label,
    required this.entries,
    this.menuWidth = 220,
  });

  final String label;
  final List<AnchoredMenuEntry> entries;
  final double menuWidth;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnchoredMenuButton(
      tooltip: label,
      entries: entries,
      menuWidth: menuWidth,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Text(
          label,
          style: TextStyle(fontSize: 12.5, color: scheme.onSurface),
        ),
      ),
    );
  }
}

/// Draggable region used in the center of custom window title bars.
class TitleBarDragArea extends StatelessWidget {
  const TitleBarDragArea({
    super.key,
    required this.onDragStart,
    required this.onDoubleTap,
    this.child,
  });

  final VoidCallback onDragStart;
  final VoidCallback onDoubleTap;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => onDragStart(),
            onDoubleTap: onDoubleTap,
            child: const SizedBox.expand(),
          ),
        ),
        if (child != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: IgnorePointer(child: child),
          ),
      ],
    );
  }
}

/// Shared minimize / maximize / close buttons used by both desktop windows.
class WindowControlButtons extends StatelessWidget {
  const WindowControlButtons({
    super.key,
    required this.l10n,
    required this.onClose,
  });

  final L10n l10n;
  final FutureOr<void> Function() onClose;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: desktopWindow,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _WindowButton(
            icon: Icons.remove,
            tooltip: l10n.t('minimize'),
            onTap: () => unawaited(desktopWindow.minimize()),
          ),
          _WindowButton(
            icon: desktopWindow.maximized
                ? Icons.filter_none
                : Icons.crop_square,
            tooltip: l10n.t(desktopWindow.maximized ? 'restore' : 'maximize'),
            onTap: () => unawaited(desktopWindow.toggleMaximize()),
          ),
          _WindowButton(
            icon: Icons.close,
            tooltip: l10n.t('close'),
            danger: true,
            onTap: () => unawaited(Future.sync(onClose)),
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
    final hoverBg = widget.danger
        ? AppColors.of(context).danger
        : scheme.surfaceContainerHighest;
    final bg = _hover ? hoverBg : hoverBg.withValues(alpha: 0);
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
            duration: kMotionFast,
            width: 34,
            height: kDesktopTitleBarHeight - 1,
            color: bg,
            child: Icon(widget.icon, size: 14, color: fg),
          ),
        ),
      ),
    );
  }
}
