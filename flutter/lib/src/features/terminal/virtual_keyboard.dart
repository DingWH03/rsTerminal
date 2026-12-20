import 'package:material_ui/material_ui.dart';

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
    required this.onBytes,
    required this.onText,
    required this.modifiers,
    this.onHide,
    this.keyboardMode = 'full',
  });

  final ValueChanged<List<int>> onBytes;
  final ValueChanged<String> onText;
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

  void _bytes(List<int> bytes) => widget.onBytes(bytes);

  void _text(String value) {
    // Modifiers (including Ctrl/Alt combined with the Android IME) are applied
    // by TerminalPage/TerminalSurface; screen-keyboard input never triggers app
    // shortcuts.
    widget.onText(_shift ? value.toUpperCase() : value);
  }

  void _fkey(int n) {
    if (n <= 4) {
      _bytes([0x1b, 0x4f, 0x50 + n - 1]);
    } else if (n <= 10) {
      _bytes([0x1b, 0x5b, ...('${n + 10}~').codeUnits]);
    } else {
      _bytes([0x1b, 0x5b, ...('${n + 12}~').codeUnits]);
    }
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
              _k('Esc', () => _bytes([0x1b])),
              for (var i = 1; i <= 12; i++) _k('F$i', () => _fkey(i), flex: 1),
            ]),
            const SizedBox(height: 3),
            _row([
              _k('Tab', () => _bytes([0x09])),
              _k('⌫', () => _bytes([0x7f])),
              _k('Del', () => _bytes([0x1b, 0x5b, 0x33, 0x7e])),
              _k('Ins', () => _bytes([0x1b, 0x5b, 0x32, 0x7e])),
              _k('↑', () => _bytes([0x1b, 0x5b, 0x41])),
              _k('↓', () => _bytes([0x1b, 0x5b, 0x42])),
              _k('←', () => _bytes([0x1b, 0x5b, 0x44])),
              _k('→', () => _bytes([0x1b, 0x5b, 0x43])),
              _k('Hom', () => _bytes([0x1b, 0x5b, 0x48])),
              _k('End', () => _bytes([0x1b, 0x5b, 0x46])),
              _k('PU', () => _bytes([0x1b, 0x5b, 0x35, 0x7e])),
              _k('PD', () => _bytes([0x1b, 0x5b, 0x36, 0x7e])),
              _k('↵', () => _bytes([0x0d]), flex: 2),
            ]),
          ] else ...[
            _row([
              _k('Esc', () => _bytes([0x1b])),
              for (var i = 1; i <= 10; i++)
                _k(
                  _shift ? _shiftedDigit(i) : '$i',
                  () => _text(_shift ? _shiftedDigit(i) : '$i'),
                ),
              _k('⌫', () => _bytes([0x7f]), flex: 2),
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
                _k('⇧', () => setState(() => widget.modifiers.shift = !_shift), active: _shift),
                for (final c in 'zxcvbnm'.split(''))
                  _k(_shift ? c.toUpperCase() : c, () => _text(c)),
                _k('⌫', () => _bytes([0x7f]), flex: 2),
              ]),
            ] else ...[
              _row([
                for (final c in r'!@#$%^&*()'.split('')) _k(c, () => _text(c)),
              ]),
              const SizedBox(height: 3),
              _row([
                _k('⇧', () => setState(() => widget.modifiers.shift = !_shift), active: _shift),
                for (final c in r'~|{}<>?"+'.split('')) _k(c, () => _text(c)),
                _k('⌫', () => _bytes([0x7f]), flex: 2),
              ]),
            ],
            const SizedBox(height: 3),
            _row([
              _k('Tab', () => _bytes([0x09])),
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
              _k('↵', () => _bytes([0x0d]), flex: 2),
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
