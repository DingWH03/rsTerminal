import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../shared/widgets.dart';
import 'terminal_surface.dart';
import 'virtual_keyboard.dart';

class TerminalPage extends StatefulWidget {
  const TerminalPage({
    super.key,
    required this.sessionId,
    this.compactHeader = false,
  });

  final String sessionId;
  final bool compactHeader;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  late final TerminalSurfaceController _surface = TerminalSurfaceController();
  final TextEditingController _softInput = TextEditingController();
  final FocusNode _softFocus = FocusNode();
  bool _showSoftInput = false;

  @override
  void dispose() {
    _surface.dispose();
    _softInput.dispose();
    _softFocus.dispose();
    super.dispose();
  }

  AppController get _controller => AppScope.of(context);

  Future<void> _copy() async {
    await _surface.copyToClipboard();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_controller.l10n.t('copy'))));
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    _controller.bridge.paste(widget.sessionId, text);
  }

  void _send(List<int> bytes) {
    _controller.bridge.sendBytes(widget.sessionId, Uint8List.fromList(bytes));
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final session = controller.sessionById(widget.sessionId);
    final l10n = controller.l10n;
    if (session == null) {
      return const Center(child: CircularProgressIndicator());
    }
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
        if (!widget.compactHeader)
          Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Row(
              children: [
                Icon(connectionIcon(session.connType), size: 16, color: color),
                const SizedBox(width: 6),
                Flexible(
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
                const SizedBox(width: 8),
                StatusPill(label: stateLabel, color: stateColor),
                if (session.cwd != null) ...[
                  const SizedBox(width: 10),
                  Flexible(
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
                const Spacer(),
                if (session.ports.length > 1)
                  DropdownButton<int>(
                    value: session.activePort,
                    underline: const SizedBox.shrink(),
                    isDense: true,
                    items: [
                      for (final p in session.ports)
                        DropdownMenuItem(
                          value: p.port,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                p.name,
                                style: const TextStyle(fontSize: 12),
                              ),
                              if (p.unread > 0) ...[
                                const SizedBox(width: 5),
                                Badge(label: Text('${p.unread}')),
                              ],
                            ],
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        controller.bridge.switchPort(widget.sessionId, v);
                      }
                    },
                  ),
                IconButton(
                  tooltip: l10n.t('copy'),
                  onPressed: _copy,
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                ),
                IconButton(
                  tooltip: l10n.t('paste'),
                  onPressed: _paste,
                  icon: const Icon(Icons.content_paste_outlined, size: 18),
                ),
                IconButton(
                  tooltip: l10n.t('dialog_local_terminal_settings'),
                  onPressed: () =>
                      setState(() => _showSoftInput = !_showSoftInput),
                  icon: Icon(
                    _showSoftInput ? Icons.keyboard_hide : Icons.keyboard,
                    size: 18,
                  ),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert, size: 18),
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
                const SizedBox(width: 4),
              ],
            ),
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
            sessionId: widget.sessionId,
            surfaceController: _surface,
            onCopy: _copy,
            onPaste: _paste,
          ),
        ),
        if (_showSoftInput)
          Container(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              border: Border(top: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Column(
              children: [
                VirtualKeyboardPanel(
                  onBytes: _send,
                  onText: (text) =>
                      _controller.bridge.sendText(widget.sessionId, text),
                  onHide: () => setState(() => _showSoftInput = false),
                ),
                const SizedBox(height: 4),
                TextField(
                  controller: _softInput,
                  focusNode: _softFocus,
                  style: const TextStyle(
                    fontFamily: 'RsTerminalMono',
                    fontSize: 14,
                  ),
                  decoration: InputDecoration(
                    hintText: l10n.t('input_placeholder'),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.keyboard_return, size: 18),
                      onPressed: () {
                        _send([0x0d]);
                        _softInput.clear();
                      },
                    ),
                  ),
                  onChanged: (value) {
                    if (value.isEmpty) return;
                    _controller.bridge.sendText(widget.sessionId, value);
                    _softInput.clear();
                  },
                ),
              ],
            ),
          ),
      ],
    );
  }
}
