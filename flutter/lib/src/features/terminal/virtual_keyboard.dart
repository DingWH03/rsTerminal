import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'terminal_input.dart';

const double _kKeyboardKeyHeight = 24;
const double _kKeyboardRowGap = 3;
const double _kKeyboardKeyRadius = 6;
const double _kKeyboardToolbarHeight = 24;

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
    this.onFullLayoutChanged,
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

  /// Emits whether the full character layout is currently active.
  final ValueChanged<bool>? onFullLayoutChanged;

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
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _notifyFullLayout();
      });
    }
  }

  void _notifyFullLayout() {
    widget.onFullLayoutChanged?.call(_mode == _Mode.full);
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
    _notifyFullLayout();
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
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildToolbar(context),
            const SizedBox(height: 4),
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
      height: _kKeyboardToolbarHeight,
      child: Row(
        children: [
          Container(
            height: _kKeyboardToolbarHeight,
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
          if (_mode == _Mode.special) ...[
            const SizedBox(width: 4),
            Expanded(child: _buildSpecialFunctionStrip()),
          ] else ...[
            const Spacer(),
            _ToolbarChip(
              label: 'Ctrl',
              active: _ctrl,
              onTap: () => setState(() => widget.modifiers.ctrl = !_ctrl),
            ),
            const SizedBox(width: 3),
            _ToolbarChip(
              label: 'Alt',
              active: _alt,
              onTap: () => setState(() => widget.modifiers.alt = !_alt),
            ),
            const SizedBox(width: 3),
            _ToolbarChip(label: '⇧', active: _shift, onTap: _toggleShift),
            const SizedBox(width: 3),
            _ToolbarChip(
              label: 'Fn',
              active: _showFn,
              onTap: () => setState(() => _showFn = !_showFn),
            ),
          ],
          if (widget.onHide != null) ...[
            const SizedBox(width: 3),
            Tooltip(
              message: widget.hideLabel,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(7),
                  onTap: widget.onHide,
                  child: SizedBox(
                    width: _kKeyboardToolbarHeight,
                    height: _kKeyboardToolbarHeight,
                    child: Icon(
                      Icons.keyboard_arrow_down,
                      size: 17,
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

  Widget _buildSpecialFunctionStrip() {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = _kKeyboardRowGap;
        const minKeyWidth = 32.0;
        final neededWidth =
            _functionKeys.length * minKeyWidth +
            (_functionKeys.length - 1) * gap;
        if (constraints.maxWidth >= neededWidth) {
          return Row(
            children: [
              for (var i = 0; i < _functionKeys.length; i++) ...[
                if (i > 0) const SizedBox(width: gap),
                Expanded(
                  child: _Key(
                    key: ValueKey('virtual-key-F${i + 1}'),
                    label: 'F${i + 1}',
                    onTap: () => _fkey(i + 1),
                    kind: _KeyKind.function,
                  ),
                ),
              ],
            ],
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < _functionKeys.length; i++) ...[
                if (i > 0) const SizedBox(width: gap),
                SizedBox(
                  width: minKeyWidth,
                  height: _kKeyboardKeyHeight,
                  child: _Key(
                    key: ValueKey('virtual-key-F${i + 1}'),
                    label: 'F${i + 1}',
                    onTap: () => _fkey(i + 1),
                    kind: _KeyKind.function,
                  ),
                ),
              ],
            ],
          ),
        );
      },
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
      const SizedBox(height: _kKeyboardRowGap),
      if (_layer == _Layer.alpha) ...[
        _row([
          for (final char in 'qwertyuiop'.split(''))
            _key(shifting ? char.toUpperCase() : char, () => _text(char)),
        ]),
        const SizedBox(height: _kKeyboardRowGap),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: _row([
            for (final char in 'asdfghjkl'.split(''))
              _key(shifting ? char.toUpperCase() : char, () => _text(char)),
          ]),
        ),
        const SizedBox(height: _kKeyboardRowGap),
        _row([
          _key(
            '⇧',
            _toggleShift,
            flex: 5,
            active: shifting,
            kind: _KeyKind.function,
          ),
          for (final char in 'zxcvbnm'.split(''))
            _key(
              shifting ? char.toUpperCase() : char,
              () => _text(char),
              flex: 4,
            ),
          _key(
            '⌫',
            () => _specialKey(LogicalKeyboardKey.backspace),
            flex: 5,
            kind: _KeyKind.function,
          ),
        ]),
      ] else ...[
        _row([
          for (final char in r'!@#$%^&*()'.split(''))
            _key(char, () => _text(char)),
        ]),
        const SizedBox(height: _kKeyboardRowGap),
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
        const SizedBox(height: _kKeyboardRowGap),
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
      const SizedBox(height: _kKeyboardRowGap),
      if (_showFn && _layer == _Layer.alpha) ...[
        _buildFunctionStrip(),
        const SizedBox(height: _kKeyboardRowGap),
      ],
      _buildBottomRow(
        leading: [
          _key(
            'Tab',
            () => _specialKey(LogicalKeyboardKey.tab),
            flex: 6,
            kind: _KeyKind.function,
          ),
          _key(
            _layer == _Layer.alpha ? '?123' : 'ABC',
            _toggleLayer,
            flex: 6,
            active: _layer == _Layer.symbols,
          ),
        ],
        trailing: _layer == _Layer.symbols
            ? [
                _key(
                  '⌫',
                  () => _specialKey(LogicalKeyboardKey.backspace),
                  flex: 6,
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
        _key('Ins', () => _specialKey(LogicalKeyboardKey.insert)),
        _key('Del', () => _specialKey(LogicalKeyboardKey.delete)),
        _key('Hom', () => _specialKey(LogicalKeyboardKey.home)),
        _key('End', () => _specialKey(LogicalKeyboardKey.end)),
        _key('PU', () => _specialKey(LogicalKeyboardKey.pageUp)),
        _key(
          '↑',
          () => _specialKey(LogicalKeyboardKey.arrowUp),
          kind: _KeyKind.function,
        ),
        _key('PD', () => _specialKey(LogicalKeyboardKey.pageDown)),
      ]),
      const SizedBox(height: _kKeyboardRowGap),
      _row([
        _key('Tab', () => _specialKey(LogicalKeyboardKey.tab)),
        _key(
          'Ctrl',
          () => setState(() => widget.modifiers.ctrl = !_ctrl),
          active: _ctrl,
          kind: _KeyKind.function,
        ),
        _key(
          'Alt',
          () => setState(() => widget.modifiers.alt = !_alt),
          active: _alt,
          kind: _KeyKind.function,
        ),
        _key('⇧', _toggleShift, active: _shift, kind: _KeyKind.function),
        _key(
          '⌫',
          () => _specialKey(LogicalKeyboardKey.backspace),
          kind: _KeyKind.function,
        ),
        _key(
          '←',
          () => _specialKey(LogicalKeyboardKey.arrowLeft),
          kind: _KeyKind.function,
        ),
        _key(
          '↓',
          () => _specialKey(LogicalKeyboardKey.arrowDown),
          kind: _KeyKind.function,
        ),
        _key(
          '→',
          () => _specialKey(LogicalKeyboardKey.arrowRight),
          kind: _KeyKind.function,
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
      _key(',', () => _text(','), flex: 4),
      _key('Space', () => _text(' '), flex: 16),
      _key('.', () => _text('.'), flex: 4),
      ...trailing,
      _key(
        '↵',
        () => _specialKey(LogicalKeyboardKey.enter),
        flex: 6,
        kind: _KeyKind.accent,
      ),
    ]);
  }

  Widget _buildFunctionStrip() {
    return SizedBox(
      height: _kKeyboardKeyHeight,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var number = 1; number <= 12; number++) ...[
              if (number > 1) const SizedBox(width: _kKeyboardRowGap),
              SizedBox(
                width: 32,
                height: _kKeyboardKeyHeight,
                child: _Key(
                  key: ValueKey('virtual-key-F$number'),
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
        if (index > 0) const SizedBox(width: _kKeyboardRowGap),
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
  }) => _Key(
    key: ValueKey('virtual-key-$label'),
    label: label,
    flex: flex,
    active: active,
    kind: kind,
    onTap: onTap,
  );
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
            width: 26,
            height: _kKeyboardToolbarHeight,
            child: Icon(
              icon,
              size: 15,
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
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: _kKeyboardToolbarHeight,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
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
    super.key,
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
      height: _kKeyboardKeyHeight,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(_kKeyboardKeyRadius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(_kKeyboardKeyRadius),
          onTap: onTap,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: kind == _KeyKind.normal ? 12 : 10.5,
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
