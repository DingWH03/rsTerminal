import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_tokens.dart';

import '../../app/l10n.dart';

class EditorTabItem {
  const EditorTabItem({
    required this.id,
    required this.title,
    required this.active,
    required this.dirty,
    this.tooltip,
  });

  final String id;
  final String title;
  final bool active;
  final bool dirty;
  final String? tooltip;
}

/// Compact horizontally scrollable tab strip with edge navigation arrows.
///
/// The strip supports touch/trackpad drag, mouse drag and vertical mouse wheel
/// mapped to horizontal scrolling so many open files stay reachable.
class EditorTabBar extends StatefulWidget {
  const EditorTabBar({
    super.key,
    required this.l10n,
    required this.items,
    required this.onSelected,
    required this.onClosed,
  });

  final L10n l10n;
  final List<EditorTabItem> items;
  final ValueChanged<String> onSelected;
  final ValueChanged<String> onClosed;

  @override
  State<EditorTabBar> createState() => _EditorTabBarState();
}

class _EditorTabBarState extends State<EditorTabBar> {
  final ScrollController _scroll = ScrollController();
  final Map<String, GlobalKey> _itemKeys = {};
  bool _canScrollLeft = false;
  bool _canScrollRight = false;
  String? _lastActiveId;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_refreshArrows);
    _scheduleAfterLayout();
  }

  @override
  void didUpdateWidget(covariant EditorTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final activeId = widget.items
        .where((item) => item.active)
        .map((item) => item.id)
        .firstOrNull;
    final changedActive = activeId != _lastActiveId;
    _lastActiveId = activeId;
    if (changedActive && activeId != null) {
      _scheduleAfterLayout(() => _revealTab(activeId));
    } else {
      _scheduleAfterLayout();
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_refreshArrows);
    _scroll.dispose();
    super.dispose();
  }

  void _scheduleAfterLayout([VoidCallback? action]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      action?.call();
      _refreshArrows();
    });
  }

  void _refreshArrows() {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    final canLeft = position.pixels > 0.5;
    final canRight =
        position.pixels < position.maxScrollExtent - 0.5 &&
        position.maxScrollExtent > 0.5;
    if (canLeft != _canScrollLeft || canRight != _canScrollRight) {
      setState(() {
        _canScrollLeft = canLeft;
        _canScrollRight = canRight;
      });
    }
  }

  Future<void> _revealTab(String id) async {
    final context = _itemKeys[id]?.currentContext;
    if (context == null) return;
    await Scrollable.ensureVisible(
      context,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  void _scrollTabs(int direction) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final step = math.max(120.0, position.viewportDimension * 0.65);
    final target = (position.pixels + direction * step).clamp(
      0.0,
      position.maxScrollExtent,
    );
    unawaited(
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scroll.hasClients) return;
    final delta = event.scrollDelta.dy != 0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta == 0) return;
    final position = _scroll.position;
    final target = (position.pixels + delta).clamp(
      0.0,
      position.maxScrollExtent,
    );
    unawaited(
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = widget.l10n;
    return Container(
      height: 34,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          _TabScrollButton(
            key: const ValueKey('editor-tab-scroll-left'),
            icon: Icons.chevron_left,
            tooltip: l10n.t('editor_tab_scroll_left'),
            enabled: _canScrollLeft,
            onTap: () => _scrollTabs(-1),
          ),
          Expanded(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(
                dragDevices: {
                  PointerDeviceKind.touch,
                  PointerDeviceKind.mouse,
                  PointerDeviceKind.trackpad,
                  PointerDeviceKind.stylus,
                },
                scrollbars: false,
              ),
              child: Listener(
                onPointerSignal: _handlePointerSignal,
                child: SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Row(
                    children: [
                      for (final item in widget.items)
                        _buildTab(context, item, l10n),
                    ],
                  ),
                ),
              ),
            ),
          ),
          _TabScrollButton(
            key: const ValueKey('editor-tab-scroll-right'),
            icon: Icons.chevron_right,
            tooltip: l10n.t('editor_tab_scroll_right'),
            enabled: _canScrollRight,
            onTap: () => _scrollTabs(1),
          ),
        ],
      ),
    );
  }

  Widget _buildTab(BuildContext context, EditorTabItem item, L10n l10n) {
    final key = _itemKeys.putIfAbsent(item.id, GlobalKey.new);
    final scheme = Theme.of(context).colorScheme;
    final title = Tooltip(
      message: item.tooltip ?? item.title,
      waitDuration: const Duration(milliseconds: 550),
      child: Text(
        item.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: item.active ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
    );
    return Padding(
      key: key,
      padding: const EdgeInsets.only(right: 2, top: 3, bottom: 3),
      child: Material(
        key: ValueKey('editor-tab-${item.id}'),
        color: item.active
            ? scheme.secondaryContainer
            : scheme.surfaceContainerHigh.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(7),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => widget.onSelected(item.id),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 190),
            child: Padding(
              padding: const EdgeInsets.only(left: 7, right: 1),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.edit_document, size: 14, color: scheme.primary),
                  const SizedBox(width: 4),
                  Flexible(child: title),
                  if (item.dirty) ...[
                    const SizedBox(width: 4),
                    Semantics(
                      label: l10n.t('editor_tab_unsaved'),
                      child: Container(
                        key: ValueKey('editor-tab-dirty-${item.id}'),
                        width: 6.5,
                        height: 6.5,
                        decoration: BoxDecoration(
                          color: AppColors.of(context).warning,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ],
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: IconButton(
                      tooltip: l10n.t('close'),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 24,
                        height: 24,
                      ),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(24, 24),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => widget.onClosed(item.id),
                      icon: const Icon(Icons.close, size: 13),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TabScrollButton extends StatelessWidget {
  const _TabScrollButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 26,
      height: 34,
      child: IconButton(
        tooltip: tooltip,
        onPressed: enabled ? onTap : null,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 26, height: 30),
        style: IconButton.styleFrom(
          minimumSize: const Size(26, 30),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: scheme.onSurfaceVariant,
          disabledForegroundColor: scheme.onSurfaceVariant.withValues(
            alpha: .28,
          ),
        ),
        icon: Icon(icon, size: 17),
      ),
    );
  }
}
