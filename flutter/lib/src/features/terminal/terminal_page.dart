import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/app.dart';
import '../../app/app_controller.dart';
import '../../shared/disconnected_overlay.dart';
import 'key_encoder.dart';
import 'terminal_status_bar.dart';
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
  final TerminalModifierState _modifiers = TerminalModifierState();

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
    final hasModifiers = _modifiers.ctrl || _modifiers.alt || _modifiers.shift;
    if (hasModifiers) {
      final bytes = encodeTerminalText(
        text,
        ctrl: _modifiers.ctrl,
        alt: _modifiers.alt,
        shift: _modifiers.shift,
      );
      if (bytes != null) {
        _controller.bridge.sendBytes(widget.sessionId, bytes);
      }
    } else {
      _controller.bridge.sendText(widget.sessionId, text);
    }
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
    final scheme = Theme.of(context).colorScheme;
    final keyboardVisible = controller.virtualKeyboardVisible;
    final systemKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final disconnected = isSessionDisconnected(session);

    return Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              TerminalSurface(
                key: ValueKey(widget.sessionId),
                sessionId: widget.sessionId,
                surfaceController: _surface,
                onCopy: _copy,
                onPaste: _paste,
                modifiers: _modifiers,
              ),
              if (disconnected)
                Positioned.fill(
                  child: DisconnectedSessionOverlay(
                    message: session.disconnectMessage,
                    onReconnect: () =>
                        unawaited(controller.reconnect(widget.sessionId)),
                    onClose: () =>
                        unawaited(controller.closeSession(widget.sessionId)),
                  ),
                ),
            ],
          ),
        ),
        if (controller.prefs.terminalStatusBar &&
            !keyboardVisible &&
            !systemKeyboardOpen)
          TerminalStatusBar(sessionId: widget.sessionId),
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
                modifiers: _modifiers,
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
