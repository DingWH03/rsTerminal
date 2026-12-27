import 'package:material_ui/material_ui.dart';

import '../../app/app.dart';
import '../../app/models.dart';
import '../../rust/api/types.dart';
import '../../shared/ui.dart';
import '../../shared/widgets.dart';

Future<void> editProfile(BuildContext context, ProfileData? existing) async {
  final controller = AppScope.of(context);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) =>
        _ProfileEditor(controller: controller, existing: existing),
  );
}

class _ProfileEditor extends StatefulWidget {
  const _ProfileEditor({required this.controller, required this.existing});
  final AppController controller;
  final ProfileData? existing;

  @override
  State<_ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<_ProfileEditor> {
  late ProfileData _draft;
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _font;
  late final TextEditingController _separators;

  @override
  void initState() {
    super.initState();
    _draft = widget.existing ?? newProfile();
    _name = TextEditingController(text: _draft.name);
    _description = TextEditingController(text: _draft.description);
    _font = TextEditingController(text: _draft.terminalFont);
    _separators = TextEditingController(text: _draft.wordSeparators);
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _font.dispose();
    _separators.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.controller.l10n;
    final screen = MediaQuery.sizeOf(context);
    final dialogHeight = (screen.height - 40).clamp(320.0, 600.0);
    return AppDialogFrame(
      title: widget.existing == null
          ? l10n.t('profile_dialog_new_title')
          : l10n.t('profile_dialog_edit_title'),
      maxWidth: 620,
      fixedHeight: dialogHeight,
      scrollable: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.t('cancel')),
        ),
        FilledButton(onPressed: _save, child: Text(l10n.t('save'))),
      ],
      child: ListView(
        children: [
          AppSection(
            title: l10n.t('settings_profile_name'),
            icon: Icons.info_outline,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LabeledField(
                  label: l10n.t('settings_profile_name'),
                  child: TextField(controller: _name, autofocus: true),
                ),
                LabeledField(
                  label: l10n.t('settings_profile_description'),
                  child: TextField(controller: _description),
                ),
              ],
            ),
          ),
          appSectionGap,
          AppSection(
            title: l10n.t('settings_tab_appearance'),
            icon: Icons.palette_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _slider(
                        l10n.t('settings_font_size'),
                        _draft.fontSize,
                        8,
                        32,
                        (v) => setState(
                          () => _draft = _draft.copyWith(fontSize: v),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _slider(
                        l10n.t('settings_line_spacing'),
                        _draft.lineSpacing,
                        .8,
                        2,
                        (v) => setState(
                          () => _draft = _draft.copyWith(lineSpacing: v),
                        ),
                      ),
                    ),
                  ],
                ),
                _slider(
                  l10n.t('settings_cell_width'),
                  _draft.cellWidthScale,
                  .7,
                  1.5,
                  (v) => setState(
                    () => _draft = _draft.copyWith(cellWidthScale: v),
                  ),
                ),
                LabeledField(
                  label: l10n.t('settings_terminal_font'),
                  hint: l10n.t('settings_terminal_font_auto'),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _font,
                          decoration: const InputDecoration(
                            hintText: '/path/to/monospace.ttf',
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      OutlinedButton.icon(
                        onPressed: _importFont,
                        icon: const Icon(Icons.upload_file_outlined, size: 15),
                        label: Text(l10n.t('settings_import_font')),
                      ),
                    ],
                  ),
                ),
                LabeledField(
                  label: l10n.t('settings_cursor_style'),
                  child: DropdownButtonFormField<String>(
                    initialValue: _draft.cursorStyle,
                    items: [
                      for (final entry in const {
                        'bar': 'cursor_bar',
                        'block': 'cursor_block',
                        'underline': 'cursor_underline',
                        'bar_blink': 'cursor_bar_blink',
                        'block_blink': 'cursor_block_blink',
                        'underline_blink': 'cursor_underline_blink',
                      }.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(l10n.t(entry.value)),
                        ),
                    ],
                    onChanged: (v) => setState(
                      () => _draft = _draft.copyWith(cursorStyle: v),
                    ),
                  ),
                ),
              ],
            ),
          ),
          appSectionGap,
          AppSection(
            title: l10n.t('settings_tab_theme'),
            icon: Icons.color_lens_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LabeledField(
                  label: l10n.t('settings_theme_preset'),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final name in terminalThemePresetNames)
                        ActionChip(
                          label: Text(name),
                          onPressed: () => setState(
                            () => _draft = _draft.copyWith(
                              theme: presetTheme(name),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OutlinedButton.icon(
                      onPressed: _importTheme,
                      icon: const Icon(Icons.palette_outlined, size: 15),
                      label: Text(l10n.t('settings_import_theme')),
                    ),
                  ),
                ),
                _themeColors(l10n),
              ],
            ),
          ),
          appSectionGap,
          AppSection(
            title: l10n.t('settings_tab_behavior'),
            icon: Icons.tune,
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LabeledField(
                  label: l10n.t('settings_terminal_type'),
                  child: DropdownButtonFormField<String>(
                    initialValue: _draft.terminalType,
                    items: const [
                      DropdownMenuItem(
                        value: 'xterm256',
                        child: Text('xterm-256color'),
                      ),
                      DropdownMenuItem(value: 'xterm', child: Text('xterm')),
                      DropdownMenuItem(
                        value: 'screen256',
                        child: Text('screen-256color'),
                      ),
                      DropdownMenuItem(value: 'screen', child: Text('screen')),
                      DropdownMenuItem(
                        value: 'tmux256',
                        child: Text('tmux-256color'),
                      ),
                      DropdownMenuItem(value: 'tmux', child: Text('tmux')),
                    ],
                    onChanged: (v) => setState(
                      () => _draft = _draft.copyWith(terminalType: v),
                    ),
                  ),
                ),
                LabeledField(
                  label: l10n.t('settings_bell'),
                  child: DropdownButtonFormField<String>(
                    initialValue: _draft.bell,
                    items: [
                      DropdownMenuItem(
                        value: 'off',
                        child: Text(l10n.t('settings_bell_off')),
                      ),
                      DropdownMenuItem(
                        value: 'visual',
                        child: Text(l10n.t('settings_bell_visual')),
                      ),
                      DropdownMenuItem(
                        value: 'audible',
                        child: Text(l10n.t('settings_bell_audible')),
                      ),
                      DropdownMenuItem(
                        value: 'both',
                        child: Text(l10n.t('settings_bell_both')),
                      ),
                    ],
                    onChanged: (v) =>
                        setState(() => _draft = _draft.copyWith(bell: v)),
                  ),
                ),
                _slider(
                  l10n.t('settings_scrollback_lines'),
                  _draft.scrollbackLines.toDouble(),
                  1000,
                  100000,
                  (v) => setState(
                    () => _draft = _draft.copyWith(scrollbackLines: v.round()),
                  ),
                  divisions: 99,
                ),
                LabeledField(
                  label: l10n.t('settings_default_keyboard'),
                  child: SegmentedButton<String>(
                    expandedInsets: EdgeInsets.zero,
                    segments: [
                      ButtonSegment(
                        value: 'full',
                        label: Text(l10n.t('settings_keyboard_full')),
                      ),
                      ButtonSegment(
                        value: 'special',
                        label: Text(l10n.t('settings_keyboard_special')),
                      ),
                    ],
                    selected: {_draft.keyboardMode},
                    onSelectionChanged: (v) => setState(
                      () => _draft = _draft.copyWith(keyboardMode: v.first),
                    ),
                  ),
                ),
                AppSwitchRow(
                  title: l10n.t('settings_bold_is_bright'),
                  value: _draft.boldIsBright,
                  onChanged: (v) =>
                      setState(() => _draft = _draft.copyWith(boldIsBright: v)),
                ),
                AppSwitchRow(
                  title: l10n.t('settings_bracketed_paste'),
                  value: _draft.enableBracketedPaste,
                  onChanged: (v) => setState(
                    () => _draft = _draft.copyWith(enableBracketedPaste: v),
                  ),
                ),
                AppSwitchRow(
                  title: l10n.t('settings_sgr_mouse'),
                  value: _draft.enableSgrMouse,
                  onChanged: (v) => setState(
                    () => _draft = _draft.copyWith(enableSgrMouse: v),
                  ),
                ),
                AppSwitchRow(
                  title: l10n.t('settings_auto_wrap'),
                  value: _draft.autoWrap,
                  onChanged: (v) =>
                      setState(() => _draft = _draft.copyWith(autoWrap: v)),
                ),
                LabeledField(
                  label: l10n.t('settings_word_separators'),
                  hint: l10n.t('settings_word_separators_desc'),
                  child: TextField(controller: _separators),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged, {
    int? divisions,
  }) {
    return LabeledField(
      label: '$label  ${value.toStringAsFixed(value >= 100 ? 0 : 2)}',
      child: Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        divisions: divisions ?? ((max - min) * 10).round(),
        onChanged: onChanged,
      ),
    );
  }

  Widget _themeColors(dynamic l10n) {
    final t = _draft.theme;
    final entries = <(String, int, int Function(int))>[
      ('theme_bg', t.bg, (v) => t.copyWith(bg: v).bg),
      ('theme_fg', t.fg, (v) => t.copyWith(fg: v).fg),
      ('theme_cursor', t.cursor, (v) => t.copyWith(cursor: v).cursor),
      (
        'theme_selection',
        t.selection,
        (v) => t.copyWith(selection: v).selection,
      ),
      ('theme_black', t.black, (v) => t.copyWith(black: v).black),
      ('theme_red', t.red, (v) => t.copyWith(red: v).red),
      ('theme_green', t.green, (v) => t.copyWith(green: v).green),
      ('theme_yellow', t.yellow, (v) => t.copyWith(yellow: v).yellow),
      ('theme_blue', t.blue, (v) => t.copyWith(blue: v).blue),
      ('theme_magenta', t.magenta, (v) => t.copyWith(magenta: v).magenta),
      ('theme_cyan', t.cyan, (v) => t.copyWith(cyan: v).cyan),
      ('theme_white', t.white, (v) => t.copyWith(white: v).white),
      (
        'theme_bright_black',
        t.brightBlack,
        (v) => t.copyWith(brightBlack: v).brightBlack,
      ),
      (
        'theme_bright_red',
        t.brightRed,
        (v) => t.copyWith(brightRed: v).brightRed,
      ),
      (
        'theme_bright_green',
        t.brightGreen,
        (v) => t.copyWith(brightGreen: v).brightGreen,
      ),
      (
        'theme_bright_yellow',
        t.brightYellow,
        (v) => t.copyWith(brightYellow: v).brightYellow,
      ),
      (
        'theme_bright_blue',
        t.brightBlue,
        (v) => t.copyWith(brightBlue: v).brightBlue,
      ),
      (
        'theme_bright_magenta',
        t.brightMagenta,
        (v) => t.copyWith(brightMagenta: v).brightMagenta,
      ),
      (
        'theme_bright_cyan',
        t.brightCyan,
        (v) => t.copyWith(brightCyan: v).brightCyan,
      ),
      (
        'theme_bright_white',
        t.brightWhite,
        (v) => t.copyWith(brightWhite: v).brightWhite,
      ),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final entry in entries)
            Tooltip(
              message: l10n.t(entry.$1),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () async {
                  final color = await pickColor(context, entry.$2);
                  if (color == null) return;
                  setState(() {
                    _draft = _draft.copyWith(
                      theme: _setThemeColor(_draft.theme, entry.$1, color),
                    );
                  });
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 34,
                      height: 26,
                      decoration: BoxDecoration(
                        color: Color(entry.$2),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: Theme.of(context).dividerColor,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    SizedBox(
                      width: 54,
                      child: Text(
                        l10n.t(entry.$1),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 8.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  ThemeColors _setThemeColor(ThemeColors t, String key, int v) {
    switch (key) {
      case 'theme_bg':
        return t.copyWith(bg: v);
      case 'theme_fg':
        return t.copyWith(fg: v);
      case 'theme_cursor':
        return t.copyWith(cursor: v);
      case 'theme_selection':
        return t.copyWith(selection: v);
      case 'theme_black':
        return t.copyWith(black: v);
      case 'theme_red':
        return t.copyWith(red: v);
      case 'theme_green':
        return t.copyWith(green: v);
      case 'theme_yellow':
        return t.copyWith(yellow: v);
      case 'theme_blue':
        return t.copyWith(blue: v);
      case 'theme_magenta':
        return t.copyWith(magenta: v);
      case 'theme_cyan':
        return t.copyWith(cyan: v);
      case 'theme_white':
        return t.copyWith(white: v);
      case 'theme_bright_black':
        return t.copyWith(brightBlack: v);
      case 'theme_bright_red':
        return t.copyWith(brightRed: v);
      case 'theme_bright_green':
        return t.copyWith(brightGreen: v);
      case 'theme_bright_yellow':
        return t.copyWith(brightYellow: v);
      case 'theme_bright_blue':
        return t.copyWith(brightBlue: v);
      case 'theme_bright_magenta':
        return t.copyWith(brightMagenta: v);
      case 'theme_bright_cyan':
        return t.copyWith(brightCyan: v);
      case 'theme_bright_white':
        return t.copyWith(brightWhite: v);
      default:
        return t;
    }
  }

  Future<String?> _promptPath({
    required String title,
    required String label,
    required String hint,
  }) async {
    final l10n = widget.controller.l10n;
    return showDialog<String>(
      context: context,
      builder: (context) => _PathPromptDialog(
        title: title,
        label: label,
        hint: hint,
        confirmLabel: l10n.t('import'),
        cancelLabel: l10n.t('cancel'),
      ),
    );
  }

  Future<void> _importTheme() async {
    final l10n = widget.controller.l10n;
    final path = await _promptPath(
      title: l10n.t('theme_import_path_title'),
      label: l10n.t('theme_import_path_label'),
      hint: l10n.t('theme_import_path_hint'),
    );
    if (path == null || path.isEmpty || !mounted) return;
    final imported = await widget.controller.readTerminalTheme(path);
    if (!mounted) return;
    if (imported == null) {
      showAppToast(
        context,
        widget.controller.lastError ?? l10n.t('theme_import_failed'),
        kind: AppToastKind.error,
      );
      return;
    }
    setState(() => _draft = _draft.copyWith(theme: imported.theme));
    showAppToast(
      context,
      l10n.t('theme_imported', {'name': imported.name}),
      kind: AppToastKind.success,
    );
  }

  Future<void> _importFont() async {
    final l10n = widget.controller.l10n;
    final path = await _promptPath(
      title: l10n.t('font_import_path_title'),
      label: l10n.t('font_import_path_label'),
      hint: l10n.t('font_import_path_hint'),
    );
    if (path == null || path.isEmpty || !mounted) return;
    final imported = await widget.controller.importTerminalFont(path);
    if (!mounted) return;
    if (imported == null) {
      showAppToast(
        context,
        widget.controller.lastError ?? l10n.t('save_failed'),
        kind: AppToastKind.error,
      );
      return;
    }
    _font.text = imported;
    setState(() => _draft = _draft.copyWith(terminalFont: imported));
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return;
    final data = _draft.copyWith(
      name: _name.text.trim(),
      description: _description.text,
      terminalFont: _font.text.trim(),
      wordSeparators: _separators.text,
    );
    final ok = await widget.controller.saveProfile(data);
    if (ok && mounted) Navigator.of(context).pop();
  }
}

Future<int?> pickColor(BuildContext context, int initial) async {
  final l10n = AppScope.l10n(context);
  final controller = TextEditingController(
    text: (initial & 0xFFFFFFFF).toRadixString(16),
  );
  final palette = [
    0xFF000000,
    0xFF1E1E1E,
    0xFF282A36,
    0xFF2E3440,
    0xFFFFFFFF,
    0xFFDCDCDC,
    0xFFCD3131,
    0xFFF14C4C,
    0xFF0DBC79,
    0xFF23D18B,
    0xFFE5E510,
    0xFFF5F543,
    0xFF2472C8,
    0xFF3B8EEA,
    0xFFBC3FBC,
    0xFFD670D6,
    0xFF11A8CD,
    0xFF29B8DB,
    0xFFD99A2B,
    0xFF3FB27F,
  ];
  var selected = initial;
  final result = await showDialog<int>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        return AppDialogFrame(
          title: l10n.t('color'),
          maxWidth: 380,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.t('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, selected),
              child: Text(l10n.t('ok')),
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final c in palette)
                    InkWell(
                      onTap: () {
                        setState(() => selected = c);
                        controller.text = (c & 0xFFFFFFFF).toRadixString(16);
                      },
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: Color(c),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: selected == c
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(context).dividerColor,
                            width: selected == c ? 2 : 1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                decoration: InputDecoration(
                  labelText: l10n.t('color_hex_label'),
                  hintText: 'FF3B8EEA',
                ),
                onChanged: (v) {
                  final parsed = int.tryParse(v, radix: 16);
                  if (parsed != null) {
                    setState(
                      () => selected = parsed <= 0xFFFFFF
                          ? 0xFF000000 | parsed
                          : parsed,
                    );
                  }
                },
              ),
              const SizedBox(height: 10),
              Container(
                height: 36,
                decoration: BoxDecoration(
                  color: Color(selected),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
  controller.dispose();
  return result;
}

class _PathPromptDialog extends StatefulWidget {
  const _PathPromptDialog({
    required this.title,
    required this.label,
    required this.hint,
    required this.confirmLabel,
    required this.cancelLabel,
  });

  final String title;
  final String label;
  final String hint;
  final String confirmLabel;
  final String cancelLabel;

  @override
  State<_PathPromptDialog> createState() => _PathPromptDialogState();
}

class _PathPromptDialogState extends State<_PathPromptDialog> {
  final TextEditingController _path = TextEditingController();

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _path.text.trim();
    if (value.isEmpty) return;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AppDialogFrame(
      title: widget.title,
      maxWidth: 470,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
      child: LabeledField(
        label: widget.label,
        hint: widget.hint,
        child: TextField(
          controller: _path,
          autofocus: true,
          onSubmitted: (_) => _submit(),
        ),
      ),
    );
  }
}
