import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/app_file_icons.dart';
import '../../app/app_tokens.dart';

/// Compact modified time for the two-line file row. Full timestamp is shown in
/// a tooltip.
int? _epochSeconds(Object? value) {
  if (value == null) return null;
  if (value is BigInt) return value.toInt();
  if (value is num) return value.toInt();
  return int.tryParse('$value');
}

String formatFileTime(Object? seconds, bool isZh) {
  final epoch = _epochSeconds(seconds);
  if (epoch == null) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
  final now = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final sameDay =
      d.year == now.year && d.month == now.month && d.day == now.day;
  if (sameDay) {
    return '${isZh ? '今天' : 'Today'} ${two(d.hour)}:${two(d.minute)}';
  }
  if (d.year == now.year) {
    return '${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

String? formatOwnerGroup(String? owner, String? group) {
  final o = (owner ?? '').trim();
  final g = (group ?? '').trim();
  if (o.isEmpty && g.isEmpty) return null;
  return '${o.isEmpty ? '—' : o}:${g.isEmpty ? '—' : g}';
}

String formatFileFullTime(Object? seconds) {
  final epoch = _epochSeconds(seconds);
  if (epoch == null) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
}

/// Immediate tap/long-press surface for file rows.
///
/// Deliberately avoids ink splashes and double-tap recognizers: registering a
/// double-tap recognizer delays every single click until the double-tap
/// timeout expires, and splash animations make selection feel sluggish. Double
/// clicks are detected manually by the file page from consecutive taps.
class _FileTapSurface extends StatefulWidget {
  const _FileTapSurface({
    required this.child,
    this.color = Colors.transparent,
    this.hoverColor,
    this.borderRadius = const BorderRadius.all(Radius.circular(6)),
    this.border,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapDown,
  });

  final Widget child;
  final Color color;
  final Color? hoverColor;
  final BorderRadius borderRadius;
  final BoxBorder? border;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GestureTapDownCallback? onSecondaryTapDown;

  @override
  State<_FileTapSurface> createState() => _FileTapSurfaceState();
}

class _FileTapSurfaceState extends State<_FileTapSurface> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final color = _hovered ? (widget.hoverColor ?? widget.color) : widget.color;
    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onSecondaryTapDown: widget.onSecondaryTapDown,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            borderRadius: widget.borderRadius,
            border: widget.border,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class FileEntryTile extends StatelessWidget {
  const FileEntryTile({
    super.key,
    required this.name,
    required this.isDir,
    required this.modifiedLabel,
    required this.modifiedTooltip,
    required this.sizeLabel,
    this.isSymlink = false,
    this.permissions,
    this.ownerGroup,
    this.reserveChevronGutter = true,
    this.compact = false,
    this.depth = 0,
    this.expanded = false,
    this.showChevron = false,
    this.loadingChildren = false,
    this.selected = false,
    this.dropHover = false,
    this.dragging = false,
    this.pathHint,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.onToggleExpand,
  });

  final String name;
  final bool isDir;
  final bool isSymlink;
  final String modifiedLabel;
  final String modifiedTooltip;
  final String sizeLabel;
  final String? permissions;
  final String? ownerGroup;
  final bool reserveChevronGutter;

  /// Dense two-line row used by the compact sidebar file panel.
  final bool compact;
  final int depth;
  final bool expanded;
  final bool showChevron;
  final bool loadingChildren;
  final bool selected;
  final bool dropHover;
  final bool dragging;
  final String? pathHint;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GestureTapDownCallback? onSecondaryTapDown;
  final VoidCallback? onToggleExpand;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final iconColor = isDir
        ? AppColors.of(context).warning
        : scheme.onSurfaceVariant;
    final bg = dropHover
        ? scheme.primary.withValues(alpha: .18)
        : selected
        ? scheme.secondaryContainer.withValues(alpha: .55)
        : Colors.transparent;
    final row = _FileTapSurface(
      color: bg,
      hoverColor: dropHover || selected
          ? bg
          : scheme.onSurface.withValues(alpha: .06),
      borderRadius: BorderRadius.circular(
        compact ? AppRadii.control : AppRadii.small,
      ),
      border: dropHover
          ? Border.all(color: scheme.primary.withValues(alpha: .6))
          : null,
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTapDown: onSecondaryTapDown,
      child: SizedBox(
        height: compact ? 38 : 44,
        child: Padding(
          padding: EdgeInsets.only(
            left: 2 + depth * 14.0,
            right: compact ? 4 : 6,
            top: compact ? 2 : 3,
            bottom: compact ? 2 : 3,
          ),
          child: Row(
            children: [
              if (showChevron)
                SizedBox(
                  width: 15,
                  height: compact ? 32 : 36,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onToggleExpand,
                    child: AppFileGlyphIcon(
                      expanded
                          ? AppFileGlyph.chevronDown
                          : AppFileGlyph.chevronRight,
                      size: compact ? 16 : 17,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                )
              else if (reserveChevronGutter)
                const SizedBox(width: 15),
              AppFileGlyphIcon(
                isDir ? AppFileGlyph.folder : AppFileGlyph.file,
                size: compact ? 19 : 20,
                color: iconColor,
                filled: isDir,
              ),
              SizedBox(width: compact ? 4 : 5),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 12 : 12.5,
                              fontWeight: FontWeight.w500,
                              height: 1.15,
                            ),
                          ),
                        ),
                        if (isSymlink)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: AppFileGlyphIcon(
                              AppFileGlyph.link,
                              size: 14,
                              color: scheme.primary,
                            ),
                          ),
                        if (pathHint != null && pathHint!.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 170),
                            child: Text(
                              pathHint!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: compact ? 9.8 : 10.2,
                                height: 1.1,
                                color: scheme.onSurfaceVariant.withValues(
                                  alpha: .78,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 1),
                    Row(
                      children: [
                        Expanded(
                          child: Tooltip(
                            message: [
                              modifiedTooltip,
                              if (permissions != null &&
                                  permissions!.isNotEmpty)
                                permissions!,
                              if (ownerGroup != null && ownerGroup!.isNotEmpty)
                                ownerGroup!,
                            ].join('  '),
                            waitDuration: const Duration(milliseconds: 500),
                            child: Text(
                              [
                                modifiedLabel,
                                if (permissions != null &&
                                    permissions!.isNotEmpty)
                                  permissions!,
                                if (ownerGroup != null &&
                                    ownerGroup!.isNotEmpty)
                                  ownerGroup!,
                              ].join('  '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: compact ? 10 : 10.2,
                                height: 1.1,
                                color: scheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text(
                            sizeLabel,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: compact ? 10 : 10.2,
                              height: 1.1,
                              color: scheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (dragging) return Opacity(opacity: .45, child: row);
    return row;
  }
}

class FileLoadingRow extends StatelessWidget {
  const FileLoadingRow({super.key, required this.depth});

  final int depth;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 30,
      child: Padding(
        padding: EdgeInsets.only(left: 30 + depth * 16.0),
        child: Row(
          children: [
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.6),
            ),
            const SizedBox(width: 8),
            Text(
              AppScope.l10n(context).t('loading'),
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class FileGridTile extends StatelessWidget {
  const FileGridTile({
    super.key,
    required this.name,
    required this.isDir,
    required this.modifiedLabel,
    required this.modifiedTooltip,
    required this.sizeLabel,
    this.isSymlink = false,
    this.childrenPreview = const [],
    this.selected = false,
    this.dropHover = false,
    this.dragging = false,
    this.pathHint,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapDown,
  });

  final String name;
  final bool isDir;
  final String modifiedLabel;
  final String modifiedTooltip;
  final String sizeLabel;
  final bool isSymlink;
  final List<String> childrenPreview;
  final bool selected;
  final bool dropHover;
  final bool dragging;
  final String? pathHint;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GestureTapDownCallback? onSecondaryTapDown;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = dropHover
        ? scheme.primary.withValues(alpha: .18)
        : selected
        ? scheme.secondaryContainer.withValues(alpha: .55)
        : Colors.transparent;
    final tile = _FileTapSurface(
      color: bg,
      hoverColor: dropHover || selected
          ? bg
          : scheme.onSurface.withValues(alpha: .06),
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTapDown: onSecondaryTapDown,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: isDir && childrenPreview.isNotEmpty
                  ? Container(
                      padding: const EdgeInsets.fromLTRB(6, 5, 6, 4),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest.withValues(
                          alpha: .55,
                        ),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (final child in childrenPreview.take(3))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 1),
                              child: Text(
                                child,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 9.5,
                                  height: 1.15,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                      ),
                    )
                  : Stack(
                      alignment: Alignment.center,
                      children: [
                        AppFileGlyphIcon(
                          isDir ? AppFileGlyph.folder : AppFileGlyph.file,
                          size: 40,
                          color: isDir
                              ? AppColors.of(context).warning
                              : scheme.onSurfaceVariant,
                          filled: isDir,
                        ),
                        if (isSymlink)
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: Container(
                              padding: const EdgeInsets.all(1),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHigh,
                                shape: BoxShape.circle,
                              ),
                              child: AppFileGlyphIcon(
                                AppFileGlyph.link,
                                size: 13,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 4),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                height: 1.15,
              ),
            ),
            const SizedBox(height: 1),
            Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: modifiedTooltip,
                    waitDuration: const Duration(milliseconds: 500),
                    child: Text(
                      modifiedLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9.3,
                        height: 1.1,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  sizeLabel,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 9.3,
                    height: 1.1,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (dragging) return Opacity(opacity: .45, child: tile);
    return tile;
  }
}

class FileDetailRow extends StatelessWidget {
  const FileDetailRow({
    super.key,
    required this.name,
    required this.isDir,
    required this.modifiedLabel,
    required this.modifiedTooltip,
    required this.sizeLabel,
    this.isSymlink = false,
    this.permissions,
    this.ownerGroup,
    this.permissionsWidth = 140,
    this.modifiedWidth = 108,
    this.sizeWidth = 64,
    this.reserveChevronGutter = true,
    this.depth = 0,
    this.expanded = false,
    this.loadingChildren = false,
    this.selected = false,
    this.dropHover = false,
    this.dragging = false,
    this.pathHint,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.onToggleExpand,
  });

  final String name;
  final bool isDir;
  final bool isSymlink;
  final String modifiedLabel;
  final String modifiedTooltip;
  final String sizeLabel;
  final String? permissions;
  final String? ownerGroup;
  final double permissionsWidth;
  final double modifiedWidth;
  final double sizeWidth;
  final bool reserveChevronGutter;
  final int depth;
  final bool expanded;
  final bool loadingChildren;
  final bool selected;
  final bool dropHover;
  final bool dragging;
  final String? pathHint;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GestureTapDownCallback? onSecondaryTapDown;
  final VoidCallback? onToggleExpand;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = dropHover
        ? scheme.primary.withValues(alpha: .18)
        : selected
        ? scheme.secondaryContainer.withValues(alpha: .55)
        : Colors.transparent;
    final row = _FileTapSurface(
      color: bg,
      hoverColor: dropHover || selected
          ? bg
          : scheme.onSurface.withValues(alpha: .06),
      borderRadius: BorderRadius.circular(5),
      border: dropHover
          ? Border.all(color: scheme.primary.withValues(alpha: .6))
          : null,
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTapDown: onSecondaryTapDown,
      child: SizedBox(
        height: 34,
        child: Padding(
          padding: EdgeInsets.only(left: 2 + depth * 14.0, right: 6),
          child: Row(
            children: [
              if (isDir)
                SizedBox(
                  width: 15,
                  height: 30,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onToggleExpand,
                    child: AppFileGlyphIcon(
                      expanded
                          ? AppFileGlyph.chevronDown
                          : AppFileGlyph.chevronRight,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                )
              else if (reserveChevronGutter)
                const SizedBox(width: 15),
              AppFileGlyphIcon(
                isDir ? AppFileGlyph.folder : AppFileGlyph.file,
                size: 19,
                color: isDir
                    ? AppColors.of(context).warning
                    : scheme.onSurfaceVariant,
                filled: isDir,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (isSymlink)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: AppFileGlyphIcon(
                          AppFileGlyph.link,
                          size: 14,
                          color: scheme.primary,
                        ),
                      ),
                    if (pathHint != null && pathHint!.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 170),
                        child: Text(
                          pathHint!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: .78,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (permissions != null && permissions!.isNotEmpty) ...[
                const SizedBox(width: 8),
                SizedBox(
                  width: permissionsWidth,
                  child: Tooltip(
                    message: [
                      permissions!,
                      if (ownerGroup != null && ownerGroup!.isNotEmpty)
                        ownerGroup!,
                    ].join('  '),
                    waitDuration: const Duration(milliseconds: 500),
                    child: Text(
                      [
                        permissions!,
                        if (ownerGroup != null && ownerGroup!.isNotEmpty)
                          ownerGroup!,
                      ].join('  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontFamily: 'RsTerminalMono',
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              SizedBox(
                width: modifiedWidth,
                child: Tooltip(
                  message: modifiedTooltip,
                  waitDuration: const Duration(milliseconds: 500),
                  child: Text(
                    modifiedLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: sizeWidth,
                child: Text(
                  sizeLabel,
                  maxLines: 1,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (dragging) return Opacity(opacity: .45, child: row);
    return row;
  }
}
