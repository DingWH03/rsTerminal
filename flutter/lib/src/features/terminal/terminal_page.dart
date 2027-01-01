import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/app.dart';
import '../../app/platform_info.dart';
import '../../shared/app_toast.dart';
import '../../rust/api/types.dart';
import '../../shared/disconnected_overlay.dart';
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
  final TextEditingController _searchQuery = TextEditingController();
  final FocusNode _searchFocus = FocusNode(debugLabel: 'terminal-search');
  bool _searchVisible = false;
  bool? _wasDisconnected;
  bool _editorWasVisible = false;
  bool _searchCaseSensitive = false;
  bool _searchRegex = false;
  List<TextSearchMatchData> _searchMatches = const [];
  int _searchIndex = 0;
  int _searchSeq = 0;
  Timer? _searchDebounce;
  bool _keyboardFullActive = false;
  String? _keyboardProfileMode;

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchQuery.dispose();
    _searchFocus.dispose();
    _surface.dispose();
    super.dispose();
  }

  AppController get _controller => AppScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = _controller.terminalSearchVisible;
    if (visible == _searchVisible) return;
    _searchVisible = visible;
    if (visible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controller.terminalSearchVisible) {
          _searchFocus.requestFocus();
        }
      });
    } else {
      _searchDebounce?.cancel();
      _searchSeq++;
      _searchMatches = const [];
      _searchIndex = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _surface.requestFocus();
      });
    }
  }

  void _openSearch() {
    if (_controller.terminalSearchVisible) {
      _searchFocus.requestFocus();
    } else {
      _controller.setTerminalSearchVisible(true);
    }
  }

  void _closeSearch() => _controller.setTerminalSearchVisible(false);

  void _scheduleSearch() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 180), () {
      _searchDebounce = null;
      if (mounted) unawaited(_runSearch());
    });
  }

  Future<void> _submitSearch() async {
    _searchDebounce?.cancel();
    _searchDebounce = null;
    await _runSearch();
    if (!mounted || _searchMatches.isEmpty) return;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    _selectMatch(_searchIndex + (shift ? -1 : 1));
  }

  Future<void> _runSearch() async {
    final query = _searchQuery.text;
    final seq = ++_searchSeq;
    if (query.isEmpty) {
      setState(() {
        _searchMatches = const [];
        _searchIndex = 0;
      });
      return;
    }
    final matches = await _controller.bridge.terminalSearch(
      widget.sessionId,
      query,
      _searchCaseSensitive,
      regex: _searchRegex,
    );
    if (!mounted || seq != _searchSeq) return;
    setState(() {
      _searchMatches = matches;
      _searchIndex = 0;
    });
    if (matches.isNotEmpty) unawaited(_jumpToMatch(matches[0]));
  }

  Future<void> _jumpToMatch(TextSearchMatchData match) async {
    TerminalFrame? frame;
    try {
      frame = await _controller.bridge.terminalFrameAsync(widget.sessionId);
    } catch (_) {
      frame = null;
    }
    if (!mounted || frame == null) return;
    final maxScroll = frame.maxScrollOffset.toInt();
    final targetStart = (match.pageIndex.toInt() - frame.rows ~/ 3).clamp(
      0,
      maxScroll,
    );
    final offset = (maxScroll - targetStart).clamp(0, maxScroll);
    _controller.bridge.scroll(widget.sessionId, offset);
    _surface.refresh();
  }

  void _selectMatch(int index) {
    if (_searchMatches.isEmpty) return;
    final total = _searchMatches.length;
    final next = (index % total + total) % total;
    setState(() => _searchIndex = next);
    unawaited(_jumpToMatch(_searchMatches[next]));
  }

  void _findNextMatch() {
    if (!_searchVisible) return;
    if (_searchMatches.isEmpty) {
      unawaited(_runSearch());
      return;
    }
    _selectMatch(_searchIndex + 1);
  }

  void _findPrevMatch() {
    if (!_searchVisible) return;
    if (_searchMatches.isEmpty) {
      unawaited(_runSearch());
      return;
    }
    _selectMatch(_searchIndex - 1);
  }

  Future<void> _copy() async {
    if (!_surface.hasSelection) return;
    final copied = await _surface.copyToClipboard();
    if (!mounted) return;
    showAppToast(
      context,
      _controller.l10n.t(copied ? 'copied' : 'terminal_copy_failed'),
      kind: copied ? AppToastKind.success : AppToastKind.error,
    );
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    if (_controller.prefs.terminalConfirmPaste &&
        (text.contains('\n') || text.contains('\r'))) {
      final l10n = _controller.l10n;
      final lines = text.split(RegExp(r'\r\n|\r|\n')).length;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.t('terminal_paste_multiline_title')),
          content: Text(
            l10n.t('terminal_paste_multiline_body', {'count': lines}),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l10n.t('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.t('terminal_paste_multiline_confirm')),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
    }
    await _controller.bridge.paste(widget.sessionId, text);
    if (!mounted) return;
    _surface.requestFocus();
  }

  Future<void> _openLink(String url) async {
    final l10n = _controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.t('terminal_link_open_title')),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SelectableText(
                url,
                style: const TextStyle(
                  fontFamily: 'RsTerminalMono',
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.t('terminal_link_open_warning'),
                style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.t('terminal_link_open_confirm')),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final result = await _controller.bridge.openExternalUrl(url);
    if (!mounted) return;
    if (!result.ok) {
      showAppToast(
        context,
        result.message ?? l10n.t('terminal_link_open_failed'),
        kind: AppToastKind.error,
      );
    }
    _surface.requestFocus();
  }

  Widget _buildSearchBar(AppController controller) {
    final l10n = controller.l10n;
    final scheme = Theme.of(context).colorScheme;
    final total = _searchMatches.length;
    final status = _searchQuery.text.isEmpty
        ? ''
        : total == 0
        ? l10n.t('terminal_search_no_results')
        : l10n.t('terminal_search_count', {
            'current': _searchIndex + 1,
            'total': total,
          });
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          _closeSearch();
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.f3) {
          if (HardwareKeyboard.instance.isShiftPressed) {
            _findPrevMatch();
          } else {
            _findNextMatch();
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Material(
        color: scheme.surfaceContainerHigh,
        elevation: 4,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 520,
          height: 34,
          child: Row(
            children: [
              const SizedBox(width: 8),
              Icon(Icons.search, size: 15, color: scheme.onSurfaceVariant),
              const SizedBox(width: 4),
              Expanded(
                child: TextField(
                  controller: _searchQuery,
                  focusNode: _searchFocus,
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: l10n.t('terminal_search_hint'),
                    hintStyle: const TextStyle(fontSize: 12),
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                  onChanged: (_) => _scheduleSearch(),
                  onSubmitted: (_) => unawaited(_submitSearch()),
                ),
              ),
              if (status.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    status,
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              Tooltip(
                message: l10n.t('terminal_search_case'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    setState(
                      () => _searchCaseSensitive = !_searchCaseSensitive,
                    );
                    unawaited(_runSearch());
                  },
                  child: Container(
                    width: 26,
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _searchCaseSensitive
                          ? scheme.primary.withValues(alpha: .18)
                          : null,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      l10n.t('terminal_search_case'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: _searchCaseSensitive
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
              Tooltip(
                message: l10n.t('terminal_search_regex'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    setState(() => _searchRegex = !_searchRegex);
                    unawaited(_runSearch());
                  },
                  child: Container(
                    width: 26,
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _searchRegex
                          ? scheme.primary.withValues(alpha: .18)
                          : null,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '.*',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _searchRegex
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: l10n.t('terminal_search_prev'),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                onPressed: total == 0
                    ? null
                    : () => _selectMatch(_searchIndex - 1),
                icon: const Icon(Icons.keyboard_arrow_up, size: 18),
              ),
              IconButton(
                tooltip: l10n.t('terminal_search_next'),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                onPressed: total == 0
                    ? null
                    : () => _selectMatch(_searchIndex + 1),
                icon: const Icon(Icons.keyboard_arrow_down, size: 18),
              ),
              IconButton(
                tooltip: l10n.t('terminal_search_close'),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                onPressed: _closeSearch,
                icon: const Icon(Icons.close, size: 16),
              ),
              const SizedBox(width: 2),
            ],
          ),
        ),
      ),
    );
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
    final systemKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final disconnected = isSessionDisconnected(session);
    final searchOpen = controller.terminalSearchVisible;
    final profileKeyboardMode = profile?.keyboardMode ?? 'special';
    if (_keyboardProfileMode != profileKeyboardMode) {
      _keyboardProfileMode = profileKeyboardMode;
      _keyboardFullActive = profileKeyboardMode != 'special';
    }
    final touchUi = appIsAndroid || controller.prefs.inputMode == 'touch';
    final suppressSystemIme = keyboardVisible && _keyboardFullActive && touchUi;

    void restoreTerminalFocus() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_controller.terminalSearchVisible) {
          _surface.requestFocus();
        }
      });
    }

    if (_wasDisconnected == true && !disconnected) {
      restoreTerminalFocus();
    }
    _wasDisconnected = disconnected;
    if (_editorWasVisible && !controller.editorVisible) {
      restoreTerminalFocus();
    }
    _editorWasVisible = controller.editorVisible;

    final terminalBackground = profile != null
        ? Color(profile.theme.bg)
        : scheme.surface;
    return ColoredBox(
      color: terminalBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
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
                  onFind: _openSearch,
                  onFindNext: _findNextMatch,
                  onFindPrev: _findPrevMatch,
                  onOpenLink: _openLink,
                  searchMatches: searchOpen ? _searchMatches : const [],
                  searchCurrentIndex: _searchIndex,
                  modifiers: _modifiers,
                  suppressSystemIme: suppressSystemIme,
                ),
                if (searchOpen)
                  Positioned(
                    top: 6,
                    left: 10,
                    right: 16,
                    child: Center(child: _buildSearchBar(controller)),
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
              child: VirtualKeyboardPanel(
                keyboardMode: profile?.keyboardMode ?? 'special',
                modifiers: _modifiers,
                fullLabel: l10n.t('settings_keyboard_full'),
                specialLabel: l10n.t('settings_keyboard_special'),
                hideLabel: l10n.t('terminal_keyboard_hide'),
                onSpecialKey: _surface.sendVirtualKey,
                onText: _surface.sendVirtualText,
                onFullLayoutChanged: (full) {
                  if (!mounted) return;
                  if (_keyboardFullActive != full) {
                    setState(() => _keyboardFullActive = full);
                  }
                  if (full) {
                    _surface.hideInput();
                  } else if (controller.virtualKeyboardVisible) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted &&
                          controller.virtualKeyboardVisible &&
                          !_keyboardFullActive) {
                        _surface.showInput();
                      }
                    });
                  }
                },
                onHide: () {
                  controller.hideVirtualKeyboard();
                  _surface.requestFocus();
                },
              ),
            ),
        ],
      ),
    );
  }
}
