import 'package:material_ui/material_ui.dart';

import 'builtin_syntax_highlighter.dart';
import 'syntax_highlighter.dart';

/// Text controller that renders syntax-highlighted spans while preserving the
/// native editing, selection, IME and undo behavior of [TextField].
class HighlightingTextEditingController extends TextEditingController {
  HighlightingTextEditingController({super.text, required this.fileName});

  final String fileName;

  static const int maxHighlightChars = 2 * 1024 * 1024;

  String? _cacheText;
  bool? _cacheDark;
  TextStyle? _cacheBase;
  List<InlineSpan>? _cacheSpans;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle();
    final text = value.text;
    final composing =
        withComposing &&
        value.composing.isValid &&
        !value.composing.isCollapsed;
    if (composing) {
      return TextSpan(
        style: base,
        children: [
          TextSpan(
            text: text,
            style: base.copyWith(decoration: TextDecoration.underline),
          ),
        ],
      );
    }
    if (text.length > maxHighlightChars) {
      return TextSpan(text: text, style: base);
    }
    registerBuiltinSyntaxHighlighters();
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (identical(_cacheText, text) &&
        _cacheDark == dark &&
        _cacheBase == base &&
        _cacheSpans != null) {
      return TextSpan(style: base, children: _cacheSpans);
    }
    final highlighter = SyntaxHighlighterRegistry.instance.forFile(fileName);
    final spans = highlighter == null
        ? <InlineSpan>[TextSpan(text: text, style: base)]
        : highlighter.highlight(
            text,
            baseStyle: base,
            palette: SyntaxPalette.of(
              dark ? Brightness.dark : Brightness.light,
            ),
          );
    _cacheText = text;
    _cacheDark = dark;
    _cacheBase = base;
    _cacheSpans = spans;
    return TextSpan(style: base, children: spans);
  }
}
