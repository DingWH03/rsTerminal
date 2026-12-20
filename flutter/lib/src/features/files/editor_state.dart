import 'package:material_ui/material_ui.dart';

import '../../rust/api/types.dart';

/// Flutter-side handle for one open Rust text edit session.
class EditorDocumentHandle {
  EditorDocumentHandle(this.data);

  final FileOpenData data;

  final ValueNotifier<bool> dirty = ValueNotifier(false);
  final ValueNotifier<bool> saving = ValueNotifier(false);
  final ValueNotifier<bool> reloading = ValueNotifier(false);

  Future<void> Function()? requestClose;
  Future<bool> Function()? reloadFromDisk;

  String get editId => data.editId;

  void disposeNotifiers() {
    dirty.dispose();
    saving.dispose();
    reloading.dispose();
  }
}
