// Pure launch-mode helpers for the desktop main app and standalone editor.

/// True when an executable filename denotes the copied Windows/Linux editor
/// launcher (`rsTerminalEditor.exe`, `rsTerminalEditor` or `rsTerminal-editor`).
///
/// The editor process still accepts `--editor` explicitly; this fallback keeps
/// the Windows portable launcher executable working when started by
/// double-click without arguments.
bool isEditorExecutablePath(String path) {
  final normalized = path.replaceAll('\\', '/');
  final name = normalized
      .substring(normalized.lastIndexOf('/') + 1)
      .toLowerCase();
  return name == 'rsterminaleditor.exe' ||
      name == 'rsterminaleditor' ||
      name == 'rsterminal-editor';
}
