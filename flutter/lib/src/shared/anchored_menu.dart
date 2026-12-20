import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Shared anchored dropdown menu used by the app menu bar and file manager.
sealed class AnchoredMenuEntry {
  const AnchoredMenuEntry();
}

class AnchoredMenuItem extends AnchoredMenuEntry {
  const AnchoredMenuItem({
    required this.label,
    required this.onSelected,
    this.icon,
    this.checked,
    this.leading,
    this.trailing,
    this.enabled = true,
  });

  final String label;
  final VoidCallback onSelected;
  final IconData? icon;
  final bool? checked;

  /// Custom leading widget, e.g. a sort direction arrow.
  final Widget? leading;
  final Widget? trailing;
  final bool enabled;
}

class AnchoredMenuDivider extends AnchoredMenuEntry {
  const AnchoredMenuDivider();
}

class _AnchoredMenuRow extends StatelessWidget {
  const _AnchoredMenuRow({required this.item});

  final AnchoredMenuItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget? leading = item.leading;
    if (leading == null) {
      final checked = item.checked;
      if (checked != null) {
        if (checked) {
          leading = Icon(Icons.check, size: 15, color: scheme.primary);
        }
      } else if (item.icon != null) {
        leading = Icon(item.icon, size: 15, color: scheme.onSurfaceVariant);
      }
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
              style: TextStyle(
                fontSize: 12.5,
                color: item.enabled
                    ? scheme.onSurface
                    : scheme.onSurface.withValues(alpha: .38),
              ),
            ),
          ),
          ?item.trailing,
        ],
      ),
    );
  }
}

ShapeBorder _menuShape(ColorScheme scheme) => RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(8),
  side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .55)),
);

class AnchoredMenuButton extends StatefulWidget {
  const AnchoredMenuButton({
    super.key,
    required this.tooltip,
    required this.entries,
    required this.child,
    this.menuWidth = 220,
  });

  final String tooltip;
  final List<AnchoredMenuEntry> entries;
  final Widget child;
  final double menuWidth;

  @override
  State<AnchoredMenuButton> createState() => _AnchoredMenuButtonState();
}

class _AnchoredMenuButtonState extends State<AnchoredMenuButton>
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
      if (entry is AnchoredMenuItem && entry.enabled) entry.onSelected();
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
  final List<AnchoredMenuEntry> entries;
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
                if (entries[i] case final AnchoredMenuItem item)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(5),
                      hoverColor: scheme.onSurface.withValues(alpha: .08),
                      onTap: item.enabled ? () => onSelected(i) : null,
                      child: SizedBox(
                        height: 31,
                        child: _AnchoredMenuRow(item: item),
                      ),
                    ),
                  )
                else if (entries[i] is AnchoredMenuDivider)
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
