import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../app/l10n.dart';
import '../../app/platform_services.dart';
import '../../rust/api/types.dart';
import '../../shared/widgets.dart';
import 'terminal_surface.dart';
import 'virtual_keyboard.dart';

class TerminalPage extends StatefulWidget {
  const TerminalPage({
    super.key,
    required this.sessionId,
    this.compactHeader = false,
    this.maximized = false,
    this.onClose,
    this.onToggleMaximize,
  });

  final String sessionId;
  final bool compactHeader;
  final bool maximized;
  final VoidCallback? onClose;
  final VoidCallback? onToggleMaximize;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  late final TerminalSurfaceController _surface = TerminalSurfaceController();
  bool _showVirtualKeyboard = false;

  @override
  void dispose() {
    _surface.dispose();
    super.dispose();
  }

  AppController get _controller => AppScope.of(context);

  Future<void> _copy() async {
    if (!_surface.hasSelection) return;
    await _surface.copyToClipboard();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_controller.l10n.t('copied'))));
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    _controller.bridge.paste(widget.sessionId, text);
    _surface.requestFocus();
  }

  void _send(List<int> bytes) {
    _controller.bridge.sendBytes(widget.sessionId, Uint8List.fromList(bytes));
    _surface.requestFocus();
  }

  void _sendText(String text) {
    _controller.bridge.sendText(widget.sessionId, text);
    _surface.requestFocus();
  }

  void _toggleVirtualKeyboard() {
    setState(() => _showVirtualKeyboard = !_showVirtualKeyboard);
    _surface.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final session = controller.sessionById(widget.sessionId);
    final l10n = controller.l10n;
    if (session == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final profile = controller.profileById(session.profileId);
    final showTouchActions =
        NativePlatform.instance.isAndroid ||
        controller.prefs.inputMode == 'touch';
    final color = connectionColor(context, session.connType);
    final scheme = Theme.of(context).colorScheme;
    final stateLabel = switch (session.state) {
      'connected' => l10n.t('connected'),
      'connecting' => l10n.t('connecting'),
      'lost' || 'error' => l10n.t('disconnected'),
      'closed' => l10n.t('disconnected'),
      _ => session.state,
    };
    final stateColor = session.state == 'connected'
        ? const Color(0xFF3FB27F)
        : session.state == 'connecting'
        ? const Color(0xFFD99A2B)
        : scheme.error;

    return Column(
      children: [
        _toolbar(
          context,
          controller,
          session,
          l10n,
          color,
          stateLabel,
          stateColor,
          scheme,
          showTouchActions,
        ),
        if (session.disconnectMessage != null)
          MaterialBanner(
            backgroundColor: scheme.errorContainer,
            content: Text(
              session.disconnectMessage!,
              style: TextStyle(color: scheme.onErrorContainer),
            ),
            actions: [
              TextButton(
                onPressed: () => controller.reconnect(widget.sessionId),
                child: Text(l10n.t('reconnect')),
              ),
            ],
          ),
        Expanded(
          child: TerminalSurface(
            key: ValueKey(widget.sessionId),
            sessionId: widget.sessionId,
            surfaceController: _surface,
            onCopy: _copy,
            onPaste: _paste,
          ),
        ),
        if (_showVirtualKeyboard)
          ExcludeFocus(
            child: Container(
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                border: Border(top: BorderSide(color: scheme.outlineVariant)),
              ),
              child: VirtualKeyboardPanel(
                keyboardMode: profile?.keyboardMode ?? 'full',
                onBytes: _send,
                onText: _sendText,
                onHide: () {
                  setState(() => _showVirtualKeyboard = false);
                  _surface.requestFocus();
                },
              ),
            ),
          ),
      ],
    );
  }

  Widget _toolbar(
    BuildContext context,
    AppController controller,
    SessionInfo session,
    L10n l10n,
    Color color,
    String stateLabel,
    Color stateColor,
    ColorScheme scheme,
    bool showTouchActions,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 560;
        final ultraNarrow = constraints.maxWidth < 360;
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
          ),
          child: Row(
            children: [
              if (!widget.compactHeader) ...[
                Icon(connectionIcon(session.connType), size: 16, color: color),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    session.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ] else
                const Spacer(),
              if (!narrow && !widget.compactHeader) ...[
                StatusPill(label: stateLabel, color: stateColor),
                if (session.cwd != null) ...[
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: Text(
                      session.cwd!,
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
              ] else
                Tooltip(
                  message: stateLabel,
                  child: Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: stateColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              if (session.ports.length > 1) ...[
                const SizedBox(width: 4),
                DropdownButton<int>(
                  value: session.activePort,
                  underline: const SizedBox.shrink(),
                  isDense: true,
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurface),
                  items: [
                    for (final p in session.ports)
                      DropdownMenuItem(
                        value: p.port,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              p.name,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            if (p.unread > 0) ...[
                              const SizedBox(width: 4),
                              Badge(label: Text('${p.unread}')),
                            ],
                          ],
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      controller.bridge.switchPort(widget.sessionId, v);
                      _surface.refresh();
                    }
                  },
                ),
              ],
              if (showTouchActions && !ultraNarrow) ...[
                ExcludeFocus(
                  child: _TerminalIconButton(
                    icon: Icons.copy_all_outlined,
                    tooltip: l10n.t('copy'),
                    onPressed: _copy,
                  ),
                ),
                ExcludeFocus(
                  child: _TerminalIconButton(
                    icon: Icons.content_paste_outlined,
                    tooltip: l10n.t('paste'),
                    onPressed: _paste,
                  ),
                ),
                ExcludeFocus(
                  child: _TerminalIconButton(
                    icon: _showVirtualKeyboard
                        ? Icons.keyboard_hide
                        : Icons.keyboard,
                    tooltip: l10n.t('terminal_keyboard_toggle'),
                    onPressed: _toggleVirtualKeyboard,
                  ),
                ),
              ],
              PopupMenuButton<String>(
                tooltip: l10n.t('menu_view'),
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.more_vert, size: 18),
                onOpened: _surface.hideInput,
                onSelected: (v) async {
                  switch (v) {
                    case 'reconnect':
                      await controller.reconnect(widget.sessionId);
                    case 'duplicate':
                      await controller.duplicateSession(widget.sessionId);
                    case 'close':
                      await controller.closeSession(widget.sessionId);
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'reconnect',
                    child: Text(l10n.t('reconnect')),
                  ),
                  PopupMenuItem(
                    value: 'duplicate',
                    child: Text(l10n.t('duplicate')),
                  ),
                  PopupMenuItem(value: 'close', child: Text(l10n.t('close'))),
                ],
              ),
              if (widget.onToggleMaximize != null)
                ExcludeFocus(
                  child: _TerminalIconButton(
                    icon: widget.maximized
                        ? Icons.close_fullscreen
                        : Icons.open_in_full,
                    tooltip: l10n.t(widget.maximized ? 'restore' : 'maximize'),
                    onPressed: widget.onToggleMaximize,
                  ),
                ),
              if (widget.onClose != null)
                ExcludeFocus(
                  child: _TerminalIconButton(
                    icon: Icons.close,
                    tooltip: l10n.t('close_session'),
                    onPressed: widget.onClose,
                    color: scheme.error,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _TerminalIconButton extends StatelessWidget {
  const _TerminalIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 18, color: color),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      style: IconButton.styleFrom(
        minimumSize: const Size(32, 32),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      ),
    );
  }
}
