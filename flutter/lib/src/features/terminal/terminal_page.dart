import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import 'terminal_surface.dart';
import 'virtual_keyboard.dart';

class TerminalPage extends StatefulWidget {
  const TerminalPage({super.key, required this.sessionId});

  final String sessionId;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  late final TerminalSurfaceController _surface = TerminalSurfaceController();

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

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final session = controller.sessionById(widget.sessionId);
    if (session == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final profile = controller.profileById(session.profileId);
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final keyboardVisible = controller.virtualKeyboardVisible;

    return Column(
      children: [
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
        if (keyboardVisible)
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
                  controller.hideVirtualKeyboard();
                  _surface.requestFocus();
                },
              ),
            ),
          ),
      ],
    );
  }
}
