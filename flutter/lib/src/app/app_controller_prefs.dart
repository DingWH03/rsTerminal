part of 'app_controller.dart';

/// Preference and shortcut updates on [AppController].
extension AppControllerPrefsExtension on AppController {
  // ───────────────────────── prefs / catalog ─────────────────────────

  Future<void> savePrefs(PrefsData next) async {
    final res = await bridge.savePrefs(next);
    if (!res.ok) {
      _fail(res.message ?? 'save prefs failed');
      return;
    }
    prefs = next;
    l10n = l10n.withLanguage(next.language);
    _syncShortcuts();
    _syncBackgroundService();
    notifyChanged();
    if (!editorUiHost) {
      EditorIpcServer.instance.notifyPrefs(next);
    }
  }

  void _syncShortcuts() {
    AppShortcutRegistry.instance.applyOverrides({
      for (final item in prefs.shortcuts) item.action: item.chord,
    });
  }

  Future<void> setShortcut(String action, String chord) async {
    final next = [
      ...prefs.shortcuts.where((item) => item.action != action),
      ShortcutData(action: action, chord: chord),
    ];
    await savePrefs(_copyPrefs(shortcuts: next));
  }

  Future<void> resetShortcut(String action) async {
    final next = prefs.shortcuts
        .where((item) => item.action != action)
        .toList(growable: false);
    await savePrefs(_copyPrefs(shortcuts: next));
  }

  Future<void> resetAllShortcuts() async {
    await savePrefs(_copyPrefs(shortcuts: const []));
  }

  Future<void> setLanguage(String code) =>
      savePrefs(_copyPrefs(language: code));
  Future<void> setUiTheme(String theme) =>
      savePrefs(_copyPrefs(uiTheme: theme));
  Future<void> setInputMode(String mode) =>
      savePrefs(_copyPrefs(inputMode: mode));
  Future<void> setFileViewMode(String mode) =>
      savePrefs(_copyPrefs(fileViewMode: mode));
  Future<void> setFilePaneLayout(String mode) =>
      savePrefs(_copyPrefs(filePaneLayout: mode));
  Future<void> setShowHidden(bool value) =>
      savePrefs(_copyPrefs(fileShowHidden: value));
  Future<void> setTerminalStatusBar(bool value) =>
      savePrefs(_copyPrefs(terminalStatusBar: value));
  Future<void> setTerminalAutoHighlight(bool value) =>
      savePrefs(_copyPrefs(terminalAutoHighlight: value));
  Future<void> setTerminalConfirmCopy(bool value) =>
      savePrefs(_copyPrefs(terminalConfirmCopy: value));
  Future<void> setTerminalConfirmPaste(bool value) =>
      savePrefs(_copyPrefs(terminalConfirmPaste: value));
  Future<void> setFileDragMode(String mode) =>
      savePrefs(_copyPrefs(fileDragMode: mode));
  Future<void> setMonitorRemoteFiles(bool value) =>
      savePrefs(_copyPrefs(monitorRemoteFiles: value));
  Future<void> setCheckUpdates(bool value) =>
      savePrefs(_copyPrefs(checkUpdates: value, updateCheckPrompted: true));

  /// Saves the user's choice from the first-run update-check prompt.
  Future<void> resolveUpdateCheckPrompt(bool enabled) =>
      savePrefs(_copyPrefs(checkUpdates: enabled, updateCheckPrompted: true));
  Future<void> setTextOpenMode(String mode) =>
      savePrefs(_copyPrefs(textOpenMode: mode));
  Future<void> setFunctionPaneWidth(double width) =>
      savePrefs(_copyPrefs(functionPaneWidth: width));
  Future<void> setEditorFontSize(double size) =>
      savePrefs(_copyPrefs(editorFontSize: size.clamp(8.0, 32.0)));
  Future<void> adjustEditorFontSize(double delta) =>
      setEditorFontSize(prefs.editorFontSize + delta);
  Future<void> resetEditorFontSize() => setEditorFontSize(12.0);
  Future<void> setEditorShowSearch(bool value) =>
      savePrefs(_copyPrefs(editorShowSearch: value));
  Future<void> setEditorWordWrap(bool value) =>
      savePrefs(_copyPrefs(editorWordWrap: value));
  Future<void> setEditorSearchWidth(double width) =>
      savePrefs(_copyPrefs(editorSearchWidth: width.clamp(160.0, 720.0)));

  /// Apply preferences pushed from the main app into the standalone editor.
  void applyEditorPrefs(PrefsData next) {
    prefs = next;
    l10n = l10n.withLanguage(next.language);
    _syncShortcuts();
    notifyChanged();
  }

  PrefsData _copyPrefs({
    String? language,
    String? uiTheme,
    String? inputMode,
    bool? monitorRemoteFiles,
    bool? checkUpdates,
    bool? updateCheckPrompted,
    String? textOpenMode,
    double? editorFontSize,
    bool? editorShowSearch,
    bool? editorWordWrap,
    double? editorSearchWidth,
    String? fileViewMode,
    String? filePaneLayout,
    bool? fileShowHidden,
    bool? terminalStatusBar,
    bool? terminalAutoHighlight,
    bool? terminalConfirmCopy,
    bool? terminalConfirmPaste,
    String? fileDragMode,
    Uint32List? paneAccentColors,
    double? functionPaneWidth,
    List<ShortcutData>? shortcuts,
  }) {
    return PrefsData(
      language: language ?? prefs.language,
      uiTheme: uiTheme ?? prefs.uiTheme,
      inputMode: inputMode ?? prefs.inputMode,
      monitorRemoteFiles: monitorRemoteFiles ?? prefs.monitorRemoteFiles,
      checkUpdates: checkUpdates ?? prefs.checkUpdates,
      updateCheckPrompted: updateCheckPrompted ?? prefs.updateCheckPrompted,
      textOpenMode: textOpenMode ?? prefs.textOpenMode,
      editorFontSize: editorFontSize ?? prefs.editorFontSize,
      editorShowSearch: editorShowSearch ?? prefs.editorShowSearch,
      editorWordWrap: editorWordWrap ?? prefs.editorWordWrap,
      editorSearchWidth: editorSearchWidth ?? prefs.editorSearchWidth,
      fileViewMode: fileViewMode ?? prefs.fileViewMode,
      filePaneLayout: filePaneLayout ?? prefs.filePaneLayout,
      fileShowHidden: fileShowHidden ?? prefs.fileShowHidden,
      terminalStatusBar: terminalStatusBar ?? prefs.terminalStatusBar,
      terminalAutoHighlight:
          terminalAutoHighlight ?? prefs.terminalAutoHighlight,
      terminalConfirmCopy: terminalConfirmCopy ?? prefs.terminalConfirmCopy,
      terminalConfirmPaste: terminalConfirmPaste ?? prefs.terminalConfirmPaste,
      fileDragMode: fileDragMode ?? prefs.fileDragMode,
      paneAccentColors: paneAccentColors ?? prefs.paneAccentColors,

      functionPaneWidth: functionPaneWidth ?? prefs.functionPaneWidth,
      configDir: prefs.configDir,
      shortcuts: shortcuts ?? prefs.shortcuts,
    );
  }

  ThemeMode get themeMode {
    switch (prefs.uiTheme) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }
}
