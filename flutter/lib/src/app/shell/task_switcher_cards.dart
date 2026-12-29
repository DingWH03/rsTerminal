part of '../shell.dart';

class _TaskCard extends StatefulWidget {
  const _TaskCard({
    super.key,
    this.previewKey,
    required this.controller,
    required this.session,
    required this.number,
    required this.preview,
    required this.active,
    required this.showClose,
    this.onTap,
    this.onClose,
    this.onSecondaryTapDown,
  });

  final GlobalKey? previewKey;
  final AppController controller;
  final SessionInfo session;
  final int number;
  final Widget preview;
  final bool active;
  final bool showClose;
  final VoidCallback? onTap;
  final VoidCallback? onClose;
  final GestureTapDownCallback? onSecondaryTapDown;

  @override
  State<_TaskCard> createState() => _TaskCardState();
}

class _TaskCardState extends State<_TaskCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final session = widget.session;
    final l10n = widget.controller.l10n;
    final active = widget.active;
    final highlighted = active || _hover;
    final colors = AppColors.of(context);
    final stateColor = session.state == 'connected'
        ? colors.success
        : session.state == 'connecting'
        ? colors.warning
        : scheme.error;
    final kindColor = session.kind == 'files'
        ? scheme.primary
        : connectionColor(context, session.connType);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: highlighted ? 4 : 1,
        shadowColor: Colors.black.withValues(alpha: .24),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: active
                ? scheme.primary
                : highlighted
                ? scheme.outline.withValues(alpha: .65)
                : scheme.outlineVariant.withValues(alpha: .65),
            width: active ? 1.8 : 1,
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: InkWell(
                onTap: widget.onTap,
                onSecondaryTapDown: widget.onSecondaryTapDown,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: KeyedSubtree(
                        key: widget.previewKey,
                        child: widget.preview,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.fromLTRB(9, 7, 9, 8),
                      color: scheme.surfaceContainerHigh,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Icon(
                                session.kind == 'files'
                                    ? Icons.folder_outlined
                                    : connectionIcon(session.connType),
                                size: 14,
                                color: kindColor,
                              ),
                              const SizedBox(width: 5),
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: stateColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  '${widget.number}. ${session.displayIdentity(l10n)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (active) ...[
                                const SizedBox(width: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.primary,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    l10n.t('task_switcher_current'),
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onPrimary,
                                    ),
                                  ),
                                ),
                              ],
                              if (session.unread > 0) ...[
                                const SizedBox(width: 4),
                                Badge(label: Text('${session.unread}')),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            session.state == 'connected'
                                ? session.sessionSubtitle()
                                : l10n.t(
                                    session.state == 'connecting'
                                        ? 'connecting'
                                        : 'disconnected',
                                  ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: scheme.onSurfaceVariant,
                              fontFamily: session.kind == 'terminal'
                                  ? 'RsTerminalMono'
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.showClose)
              Positioned(
                top: 6,
                right: 6,
                child: Tooltip(
                  message: l10n.t('close'),
                  child: Material(
                    color: Colors.black.withValues(alpha: .5),
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: widget.onClose,
                      child: const SizedBox(
                        width: 26,
                        height: 26,
                        child: Icon(Icons.close, size: 15, color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TerminalThumbnailPainter extends CustomPainter {
  const _TerminalThumbnailPainter({required this.frame, required this.theme});

  final TerminalFrame frame;
  final ThemeColors theme;

  bool _rowHasContent(int row) {
    final cellCount = frame.cells.length;
    for (var col = 0; col < frame.cols; col++) {
      final index = row * frame.cols + col;
      if (index < 0 || index >= cellCount) break;
      if (frame.cellFlagsAt(index) & 0x80 != 0) continue;
      final code = frame.cellCodeAt(index);
      if (code != 0 && code != 32) return true;
    }
    return false;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Color(theme.bg));
    if (frame.cols <= 0 || frame.rows <= 0 || frame.cells.isEmpty) return;
    final fontSize = size.height < 72 ? 7.0 : 8.5;
    final lineHeight = fontSize * 1.28;
    final charWidth = fontSize * 0.64;
    final maxLines = (size.height / lineHeight).floor().clamp(1, frame.rows);
    final maxChars = (size.width / charWidth).floor().clamp(1, frame.cols);
    final rows = <int>[];
    for (var row = 0; row < frame.rows; row++) {
      if (_rowHasContent(row)) rows.add(row);
    }
    if (rows.isEmpty) return;
    final visible = rows.length > maxLines
        ? rows.sublist(rows.length - maxLines)
        : rows;
    final cache = <String, TextPainter>{};
    final cellCount = frame.cells.length;
    for (var line = 0; line < visible.length; line++) {
      final row = visible[line];
      final y = line * lineHeight;
      final rowIndex = row * frame.cols;
      var col = 0;
      while (col < maxChars) {
        final index = rowIndex + col;
        if (index < 0 || index >= cellCount) break;
        final rawCode = frame.cellCodeAt(index);
        if (rawCode == 0 ||
            rawCode == 32 ||
            (frame.cellFlagsAt(index) & 0x80 != 0)) {
          col++;
          continue;
        }
        final fg = frame.cellFgAt(index);
        final flags = frame.cellFlagsAt(index) & 0x7F;
        final start = col;
        final buffer = StringBuffer();
        while (col < maxChars) {
          final nextIndex = rowIndex + col;
          if (nextIndex < 0 || nextIndex >= cellCount) break;
          final nextFlags = frame.cellFlagsAt(nextIndex);
          if (nextFlags & 0x80 != 0) {
            col++;
            continue;
          }
          if (frame.cellFgAt(nextIndex) != fg || (nextFlags & 0x7F) != flags) {
            break;
          }
          final rawNext = frame.cellCodeAt(nextIndex);
          final code = rawNext == 0 ? 32 : rawNext;
          buffer.writeCharCode(code);
          col++;
        }
        if (buffer.isEmpty) continue;
        final style = TextStyle(
          fontFamily: 'RsTerminalMono',
          fontFamilyFallback: appFontFamilyFallback,
          fontSize: fontSize,
          height: 1,
          color: Color(fg),
          fontWeight: flags & 1 != 0 ? FontWeight.w700 : FontWeight.w400,
          fontStyle: flags & 2 != 0 ? FontStyle.italic : FontStyle.normal,
        );
        final key = '$fg|$flags';
        final tp = cache.putIfAbsent(
          key,
          () => TextPainter(textDirection: TextDirection.ltr, maxLines: 1),
        );
        tp.text = TextSpan(text: buffer.toString(), style: style);
        tp.layout();
        tp.paint(canvas, Offset(start * charWidth, y));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TerminalThumbnailPainter old) {
    return old.frame.revision != frame.revision ||
        old.frame.rows != frame.rows ||
        old.frame.cols != frame.cols ||
        old.theme.bg != theme.bg;
  }
}

class _FilesThumbnail extends StatelessWidget {
  const _FilesThumbnail({required this.frame});

  final FileManagerFrame? frame;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final current = frame;
    if (current == null) {
      return ColoredBox(
        color: scheme.surfaceContainerLow,
        child: Center(
          child: Icon(
            Icons.folder_open_outlined,
            color: scheme.onSurfaceVariant,
            size: 28,
          ),
        ),
      );
    }
    final panes = current.panes.take(2).toList();
    return ColoredBox(
      color: scheme.surfaceContainerLow,
      child: Row(
        children: [
          for (var i = 0; i < panes.length; i++) ...[
            if (i > 0) Container(width: 1, color: scheme.outlineVariant),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(7, 24, 7, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          panes[i].pane == 'remote'
                              ? Icons.cloud_outlined
                              : Icons.folder_outlined,
                          size: 11,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            panes[i].cwd,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9.5,
                              color: scheme.onSurfaceVariant,
                              fontFamily: 'RsTerminalMono',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    for (final entry in panes[i].entries.take(4))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Row(
                          children: [
                            Icon(
                              entry.isDir
                                  ? Icons.folder_outlined
                                  : Icons.insert_drive_file_outlined,
                              size: 10,
                              color: entry.isDir
                                  ? AppColors.of(context).warning
                                  : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                entry.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 9.5),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
