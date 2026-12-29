import 'package:material_ui/material_ui.dart';

import '../../rust/api/types.dart';

/// Flutter-side handle for one open Rust text edit session.
class EditorCursorInfo {
  const EditorCursorInfo({
    required this.line,
    required this.column,
    required this.lineCount,
  });

  final int line;
  final int column;
  final int lineCount;
}

class EditorDocumentHandle {
  EditorDocumentHandle(this.data);

  final FileOpenData data;

  final ValueNotifier<bool> dirty = ValueNotifier(false);
  final ValueNotifier<bool> saving = ValueNotifier(false);
  final ValueNotifier<bool> reloading = ValueNotifier(false);
  final ValueNotifier<EditorCursorInfo> cursor = ValueNotifier(
    const EditorCursorInfo(line: 1, column: 1, lineCount: 1),
  );

  Future<void> Function()? requestClose;
  Future<bool> Function()? reloadFromDisk;
  Future<bool> Function()? save;
  Future<void> Function()? flushForClose;
  VoidCallback? undo;
  VoidCallback? redo;
  VoidCallback? cut;
  VoidCallback? copy;
  VoidCallback? paste;
  VoidCallback? selectAll;
  VoidCallback? focusEditor;
  VoidCallback? focusSearch;
  Future<void> Function()? findNext;
  Future<void> Function()? findPrev;

  String get editId => data.editId;

  void disposeNotifiers() {
    dirty.dispose();
    saving.dispose();
    reloading.dispose();
    cursor.dispose();
  }
}
