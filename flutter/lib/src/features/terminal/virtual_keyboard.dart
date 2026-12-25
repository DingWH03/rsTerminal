import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'terminal_input.dart';

/// Sticky modifiers shared between the on-screen keyboard and the Android IME.
/// Screen-keyboard input bypasses application shortcuts and is encoded for the
/// terminal only.
class TerminalModifierState {
  bool ctrl = false;
  bool alt = false;
  bool shift = false;
}

/// On-screen terminal keyboard with Special / Full layouts.
///
/// This is the Flutter-native replacement for the egui virtual keyboard:
/// sticky Ctrl / Shift / Fn, a symbols layer, function keys and arrows.
class VirtualKeyboardPanel extends StatefulWidget {
  const VirtualKeyboardPanel({
    super.key,
    required this.onSpecialKey,
    required this.onText,
    required this.modifiers,
    this.onHide,
    this.keyboardMode = 'full',
  });

  final void Function(LogicalKeyboardKey key, TerminalModifiers modifiers)
  onSpecialKey;
  final void Function(String text, TerminalModifiers modifiers) onText;
  final TerminalModifierState modifiers;
  final VoidCallback? onHide;
  final String keyboardMode;

  @override
  State<VirtualKeyboardPanel> createState() => _VirtualKeyboardPanelState();
}

enum _Mode { special, full }

enum _Layer { alpha, symbols }

class _VirtualKeyboardPanelState extends State<VirtualKeyboardPanel> {
  late _Mode _mode = _modeFor(widget.keyboardMode);
  _Layer _layer = _Layer.alpha;
  bool _showFn = false;

  bool get _shift => widget.modifiers.shift;
  bool get _ctrl => widget.modifiers.ctrl;
  bool get _alt => widget.modifiers.alt;

  static _Mode _modeFor(String mode) =>
      mode == 'special' ? _Mode.special : _Mode.full;

  @override
  void didUpdateWidget(covariant VirtualKeyboardPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keyboardMode != widget.keyboardMode) {
      _mode = _modeFor(widget.keyboardMode);
    }
  }

  TerminalModifiers get _modifiers =>
      TerminalModifiers(ctrl: _ctrl, alt: _alt, shift: _shift);

  void _specialKey(LogicalKeyboardKey key) {
    // Screen-keyboard input bypasses application shortcuts and is encoded by
    // the shared terminal input pipeline.
    widget.onSpecialKey(key, _modifiers);
  }

  void _text(String value) {
    // Modifiers (including Ctrl/Alt combined with the Android IME) are applied
    // by TerminalInputController; screen-keyboard input never triggers app
    // shortcuts.
    widget.onText(value, _modifiers);
  }

  void _fkey(int n) {
    const keys = [
      LogicalKeyboardKey.f1,
      LogicalKeyboardKey.f2,
      LogicalKeyboardKey.f3,
      LogicalKeyboardKey.f4,
      LogicalKeyboardKey.f5,
      LogicalKeyboardKey.f6,
      LogicalKeyboardKey.f7,
      LogicalKeyboardKey.f8,
      LogicalKeyboardKey.f9,
      LogicalKeyboardKey.f10,
      LogicalKeyboardKey.f11,
      LogicalKeyboardKey.f12,
    ];
    _specialKey(keys[n - 1]);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              _tool('Special', _mode == _Mode.special, () {
                setState(() => _mode = _Mode.special);
              }),
              const SizedBox(width: 4),
              _tool('Full', _mode == _Mode.full, () {
                setState(() => _mode = _Mode.full);
              }),
              const Spacer(),
              _tool(
                'Ctrl',
                _ctrl,
                () => setState(() => widget.modifiers.ctrl = !_ctrl),
              ),
              const SizedBox(width: 4),
              _tool(
                'Alt',
                _alt,
                () => setState(() => widget.modifiers.alt = !_alt),
              ),
              const SizedBox(width: 4),
              _tool(
                '⇧',
                _shift,
                () => setState(() => widget.modifiers.shift = !_shift),
              ),
              const SizedBox(width: 4),
              _tool('Fn', _showFn, () => setState(() => _showFn = !_showFn)),
              if (widget.onHide != null) ...[
                const SizedBox(width: 4),
                _tool('▾', false, widget.onHide!),
              ],
            ],
          ),
          const SizedBox(height: 4),
          if (_mode == _Mode.special) ...[
            _row([
              _k('Esc', () => _specialKey(LogicalKeyboardKey.escape)),
              for (var i = 1; i <= 12; i++) _k('F$i', () => _fkey(i), flex: 1),
            ]),
            const SizedBox(height: 3),
            _row([
              _k('Tab', () => _specialKey(LogicalKeyboardKey.tab)),
              _k('⌫', () => _specialKey(LogicalKeyboardKey.backspace)),
              _k('Del', () => _specialKey(LogicalKeyboardKey.delete)),
              _k('Ins', () => _specialKey(LogicalKeyboardKey.insert)),
              _k('↑', () => _specialKey(LogicalKeyboardKey.arrowUp)),
              _k('↓', () => _specialKey(LogicalKeyboardKey.arrowDown)),
              _k('←', () => _specialKey(LogicalKeyboardKey.arrowLeft)),
              _k('→', () => _specialKey(LogicalKeyboardKey.arrowRight)),
              _k('Hom', () => _specialKey(LogicalKeyboardKey.home)),
              _k('End', () => _specialKey(LogicalKeyboardKey.end)),
              _k('PU', () => _specialKey(LogicalKeyboardKey.pageUp)),
              _k('PD', () => _specialKey(LogicalKeyboardKey.pageDown)),
              _k('↵', () => _specialKey(LogicalKeyboardKey.enter), flex: 2),
            ]),
          ] else ...[
            _row([
              _k('Esc', () => _specialKey(LogicalKeyboardKey.escape)),
              for (var i = 1; i <= 10; i++)
                _k(
                  _shift ? _shiftedDigit(i) : '$i',
                  () => _text(_shift ? _shiftedDigit(i) : '$i'),
                ),
              _k('⌫', () => _specialKey(LogicalKeyboardKey.backspace), flex: 2),
            ]),
            if (_showFn) ...[
              const SizedBox(height: 3),
              _row([
                for (var i = 1; i <= 12; i++)
                  _k('F$i', () => _fkey(i), flex: 1),
              ]),
            ],
            const SizedBox(height: 3),
            if (_layer == _Layer.alpha) ...[
              _row([
                for (final c in 'qwertyuiop'.split(''))
                  _k(_shift ? c.toUpperCase() : c, () => _text(c)),
              ]),
              const SizedBox(height: 3),
              _row([
                for (final c in 'asdfghjkl'.split(''))
                  _k(_shift ? c.toUpperCase() : c, () => _text(c)),
              ]),
              const SizedBox(height: 3),
              _row([
                _k(
                  '⇧',
                  () => setState(() => widget.modifiers.shift = !_shift),
                  active: _shift,
                ),
                for (final c in 'zxcvbnm'.split(''))
                  _k(_shift ? c.toUpperCase() : c, () => _text(c)),
                _k(
                  '⌫',
                  () => _specialKey(LogicalKeyboardKey.backspace),
                  flex: 2,
                ),
              ]),
            ] else ...[
              _row([
                for (final c in r'!@#$%^&*()'.split('')) _k(c, () => _text(c)),
              ]),
              const SizedBox(height: 3),
              _row([
                _k(
                  '⇧',
                  () => setState(() => widget.modifiers.shift = !_shift),
                  active: _shift,
                ),
                for (final c in r'~|{}<>?"+'.split('')) _k(c, () => _text(c)),
                _k(
                  '⌫',
                  () => _specialKey(LogicalKeyboardKey.backspace),
                  flex: 2,
                ),
              ]),
            ],
            const SizedBox(height: 3),
            _row([
              _k('Tab', () => _specialKey(LogicalKeyboardKey.tab)),
              _k(_layer == _Layer.alpha ? '#+=' : 'ABC', () {
                setState(() {
                  _layer = _layer == _Layer.alpha
                      ? _Layer.symbols
                      : _Layer.alpha;
                  widget.modifiers.shift = false;
                });
              }, flex: 2),
              for (final c
                  in _layer == _Layer.alpha
                      ? ',./-_='.split('')
                      : ['[', ']', ':', ';', "'", '`', '\\', '"'])
                _k(c, () => _text(c)),
              _k('Space', () => _text(' '), flex: 4),
              _k('↵', () => _specialKey(LogicalKeyboardKey.enter), flex: 2),
            ]),
          ],
        ],
      ),
    );
  }

  String _shiftedDigit(int i) =>
      const ['!', '@', '#', '\$', '%', '^', '&', '*', '(', ')'][i - 1];

  Widget _row(List<Widget> keys) => Row(
    children: [
      for (var i = 0; i < keys.length; i++) ...[
        if (i > 0) const SizedBox(width: 3),
        Expanded(
          flex: keys[i] is _Key ? (keys[i] as _Key).flex : 1,
          child: keys[i],
        ),
      ],
    ],
  );

  Widget _k(
    String label,
    VoidCallback onTap, {
    int flex = 1,
    bool active = false,
  }) => _Key(label: label, flex: flex, active: active, onTap: onTap);

  Widget _tool(String label, bool active, VoidCallback onTap) => InkWell(
    borderRadius: BorderRadius.circular(6),
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: active
            ? Theme.of(context).colorScheme.secondaryContainer
            : Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 11, fontFamily: 'RsTerminalMono'),
      ),
    ),
  );
}

class _Key extends StatelessWidget {
  const _Key({
    required this.label,
    required this.onTap,
    this.flex = 1,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final int flex;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 30,
      child: Material(
        color: active
            ? Theme.of(context).colorScheme.primaryContainer
            : Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: onTap,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12,
                    fontFamily: 'RsTerminalMono',
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
