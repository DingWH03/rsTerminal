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

/// On-screen terminal keyboard with compact Full and Special layouts.
///
/// The visual shell is intentionally self-contained and stateless with respect
/// to terminal encoding: every key delegates through `onSpecialKey`/`onText`
/// into the shared [TerminalInputController] pipeline.
class VirtualKeyboardPanel extends StatefulWidget {
  const VirtualKeyboardPanel({
    super.key,
    required this.onSpecialKey,
    required this.onText,
    required this.modifiers,
    this.onHide,
    this.keyboardMode = 'full',
    this.fullLabel = 'Full Keyboard',
    this.specialLabel = 'Function Keys',
    this.hideLabel = 'Hide keyboard',
  });

  final void Function(LogicalKeyboardKey key, TerminalModifiers modifiers)
  onSpecialKey;
  final void Function(String text, TerminalModifiers modifiers) onText;
  final TerminalModifierState modifiers;
  final VoidCallback? onHide;
  final String keyboardMode;
  final String fullLabel;
  final String specialLabel;
  final String hideLabel;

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

  static const List<LogicalKeyboardKey> _functionKeys = [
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
    widget.onSpecialKey(key, _modifiers);
  }

  void _text(String value) {
    widget.onText(value, _modifiers);
  }

  void _fkey(int number) => _specialKey(_functionKeys[number - 1]);

  void _toggleMode(_Mode mode) {
    if (_mode == mode) return;
    setState(() => _mode = mode);
  }

  void _toggleShift() {
    setState(() => widget.modifiers.shift = !_shift);
  }

  void _toggleLayer() {
    setState(() {
      _layer = _layer == _Layer.alpha ? _Layer.symbols : _Layer.alpha;
      widget.modifiers.shift = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: scheme.outlineVariant.withValues(alpha: .8)),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildToolbar(context),
            const SizedBox(height: 6),
            if (_mode == _Mode.special)
              ..._buildSpecialLayout()
            else
              ..._buildFullLayout(),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 28,
      child: Row(
        children: [
          Container(
            height: 28,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            clipBehavior: Clip.antiAlias,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ModeButton(
                  icon: Icons.keyboard_outlined,
                  tooltip: widget.fullLabel,
                  selected: _mode == _Mode.full,
                  onTap: () => _toggleMode(_Mode.full),
                ),
                _ModeButton(
                  icon: Icons.functions,
                  tooltip: widget.specialLabel,
                  selected: _mode == _Mode.special,
                  onTap: () => _toggleMode(_Mode.special),
                ),
              ],
            ),
          ),
          const Spacer(),
          _ToolbarChip(
            label: 'Ctrl',
            active: _ctrl,
            onTap: () => setState(() => widget.modifiers.ctrl = !_ctrl),
          ),
          const SizedBox(width: 4),
          _ToolbarChip(
            label: 'Alt',
            active: _alt,
            onTap: () => setState(() => widget.modifiers.alt = !_alt),
          ),
          const SizedBox(width: 4),
          _ToolbarChip(label: '⇧', active: _shift, onTap: _toggleShift),
          if (_mode == _Mode.full) ...[
            const SizedBox(width: 4),
            _ToolbarChip(
              label: 'Fn',
              active: _showFn,
              onTap: () => setState(() => _showFn = !_showFn),
            ),
          ],
          if (widget.onHide != null) ...[
            const SizedBox(width: 4),
            Tooltip(
              message: widget.hideLabel,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(7),
                  onTap: widget.onHide,
                  child: SizedBox(
                    width: 28,
                    height: 28,
                    child: Icon(
                      Icons.keyboard_arrow_down,
                      size: 19,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildFullLayout() {
    final shifting = _shift;
    return [
      _row([
        _key('Esc', () => _specialKey(LogicalKeyboardKey.escape), flex: 13),
        for (var digit = 1; digit <= 10; digit++)
          _key(
            shifting ? _shiftedDigit(digit) : '${digit % 10}',
            () => _text(shifting ? _shiftedDigit(digit) : '${digit % 10}'),
            flex: 10,
          ),
      ]),
      const SizedBox(height: 5),
      if (_layer == _Layer.alpha) ...[
        _row([
          for (final char in 'qwertyuiop'.split(''))
            _key(shifting ? char.toUpperCase() : char, () => _text(char)),
        ]),
        const SizedBox(height: 5),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9),
          child: _row([
            for (final char in 'asdfghjkl'.split(''))
              _key(shifting ? char.toUpperCase() : char, () => _text(char)),
          ]),
        ),
        const SizedBox(height: 5),
        _row([
          _key(
            '⇧',
            _toggleShift,
            flex: 13,
            active: shifting,
            kind: _KeyKind.function,
          ),
          for (final char in 'zxcvbnm'.split(''))
            _key(shifting ? char.toUpperCase() : char, () => _text(char)),
          _key(
            '⌫',
            () => _specialKey(LogicalKeyboardKey.backspace),
            flex: 14,
            kind: _KeyKind.function,
          ),
        ]),
      ] else ...[
        _row([
          for (final char in r'!@#$%^&*()'.split(''))
            _key(char, () => _text(char)),
        ]),
        const SizedBox(height: 5),
        _row([
          for (final char in const [
            '-',
            '_',
            '=',
            '+',
            '[',
            ']',
            '{',
            '}',
            '|',
            '\\',
          ])
            _key(char, () => _text(char)),
        ]),
        const SizedBox(height: 5),
        _row([
          for (final char in const [
            '~',
            '`',
            ';',
            ':',
            "'",
            '"',
            '<',
            '>',
            '/',
            '?',
          ])
            _key(char, () => _text(char)),
        ]),
      ],
      const SizedBox(height: 5),
      if (_showFn && _layer == _Layer.alpha) ...[
        _buildFunctionStrip(),
        const SizedBox(height: 5),
      ],
      _buildBottomRow(
        leading: [
          _key(
            'Tab',
            () => _specialKey(LogicalKeyboardKey.tab),
            flex: 14,
            kind: _KeyKind.function,
          ),
          _key(
            _layer == _Layer.alpha ? '?123' : 'ABC',
            _toggleLayer,
            flex: 14,
            active: _layer == _Layer.symbols,
          ),
        ],
        trailing: _layer == _Layer.symbols
            ? [
                _key(
                  '⌫',
                  () => _specialKey(LogicalKeyboardKey.backspace),
                  flex: 13,
                  kind: _KeyKind.function,
                ),
              ]
            : const [],
      ),
    ];
  }

  List<Widget> _buildSpecialLayout() {
    return [
      _row([
        _key('Esc', () => _specialKey(LogicalKeyboardKey.escape)),
        _key('Tab', () => _specialKey(LogicalKeyboardKey.tab)),
        _key('⌫', () => _specialKey(LogicalKeyboardKey.backspace)),
        _key('Ins', () => _specialKey(LogicalKeyboardKey.insert)),
        _key('Del', () => _specialKey(LogicalKeyboardKey.delete)),
        _key('Hom', () => _specialKey(LogicalKeyboardKey.home)),
        _key('End', () => _specialKey(LogicalKeyboardKey.end)),
        _key('PU', () => _specialKey(LogicalKeyboardKey.pageUp)),
        _key('PD', () => _specialKey(LogicalKeyboardKey.pageDown)),
      ]),
      const SizedBox(height: 5),
      _row([
        for (var number = 1; number <= 6; number++)
          _key('F$number', () => _fkey(number)),
      ]),
      const SizedBox(height: 5),
      _row([
        for (var number = 7; number <= 12; number++)
          _key('F$number', () => _fkey(number)),
      ]),
      const SizedBox(height: 5),
      _row([
        _key('←', () => _specialKey(LogicalKeyboardKey.arrowLeft), flex: 11),
        _key('↑', () => _specialKey(LogicalKeyboardKey.arrowUp), flex: 11),
        _key('↓', () => _specialKey(LogicalKeyboardKey.arrowDown), flex: 11),
        _key('→', () => _specialKey(LogicalKeyboardKey.arrowRight), flex: 11),
        _key('Space', () => _text(' '), flex: 30),
        _key(
          '↵',
          () => _specialKey(LogicalKeyboardKey.enter),
          flex: 16,
          kind: _KeyKind.accent,
        ),
      ]),
    ];
  }

  Widget _buildBottomRow({
    required List<Widget> leading,
    required List<Widget> trailing,
  }) {
    return _row([
      ...leading,
      _key(',', () => _text(','), flex: 9),
      _key('Space', () => _text(' '), flex: 32),
      _key('.', () => _text('.'), flex: 9),
      ...trailing,
      _key(
        '↵',
        () => _specialKey(LogicalKeyboardKey.enter),
        flex: 15,
        kind: _KeyKind.accent,
      ),
    ]);
  }

  Widget _buildFunctionStrip() {
    return SizedBox(
      height: 34,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var number = 1; number <= 12; number++) ...[
              if (number > 1) const SizedBox(width: 4),
              SizedBox(
                width: 44,
                height: 34,
                child: _Key(
                  label: 'F$number',
                  onTap: () => _fkey(number),
                  kind: _KeyKind.function,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _shiftedDigit(int number) =>
      const ['!', '@', '#', '\$', '%', '^', '&', '*', '(', ')'][number - 1];

  Widget _row(List<Widget> keys) => Row(
    children: [
      for (var index = 0; index < keys.length; index++) ...[
        if (index > 0) const SizedBox(width: 4),
        Expanded(
          flex: keys[index] is _Key ? (keys[index] as _Key).flex : 1,
          child: keys[index],
        ),
      ],
    ],
  );

  Widget _key(
    String label,
    VoidCallback onTap, {
    int flex = 1,
    bool active = false,
    _KeyKind kind = _KeyKind.normal,
  }) =>
      _Key(label: label, flex: flex, active: active, kind: kind, onTap: onTap);
}

enum _KeyKind { normal, function, accent }

class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: selected ? scheme.primaryContainer : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 30,
            height: 28,
            child: Icon(
              icon,
              size: 16,
              color: selected
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolbarChip extends StatelessWidget {
  const _ToolbarChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: active ? scheme.primaryContainer : scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(7),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 28,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: active
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({
    required this.label,
    required this.onTap,
    this.flex = 1,
    this.active = false,
    this.kind = _KeyKind.normal,
  });

  final String label;
  final VoidCallback onTap;
  final int flex;
  final bool active;
  final _KeyKind kind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final Color background;
    final Color foreground;
    if (active) {
      background = scheme.primaryContainer;
      foreground = scheme.onPrimaryContainer;
    } else if (kind == _KeyKind.accent) {
      background = scheme.secondaryContainer;
      foreground = scheme.onSecondaryContainer;
    } else if (kind == _KeyKind.function) {
      background = scheme.surfaceContainerHigh;
      foreground = scheme.onSurfaceVariant;
    } else {
      background = scheme.surfaceContainerHighest;
      foreground = scheme.onSurface;
    }
    return SizedBox(
      height: 34,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: kind == _KeyKind.normal ? 12.5 : 11.5,
                    fontWeight: FontWeight.w600,
                    fontFamily: kind == _KeyKind.normal
                        ? 'RsTerminalMono'
                        : null,
                    color: foreground,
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
