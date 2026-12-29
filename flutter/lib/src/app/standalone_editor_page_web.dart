import 'dart:async';

import 'package:web/web.dart' as web;

import 'editor_route.dart';

const _editorFocusStorageKey = 'rsterm-editor-focus';
web.Window? _editorWindow;

bool get standaloneEditorPageSupported => true;

bool openStandaloneEditorPage({String? editId}) {
  if (editId != null && editId.isNotEmpty) {
    try {
      web.window.localStorage.setItem(_editorFocusStorageKey, editId);
    } catch (_) {}
  }
  final existing = _editorWindow;
  if (existing != null && !existing.closed) {
    existing.focus();
    return true;
  }
  final win = web.window.open(
    editorPageUrl(Uri.base, editId: editId),
    'rsterm-editor',
  );
  if (win == null) return false;
  _editorWindow = win;
  return true;
}

String? takeStandaloneEditorFocus() {
  try {
    final value = web.window.localStorage.getItem(_editorFocusStorageKey);
    return value == null || value.isEmpty ? null : value;
  } catch (_) {
    return null;
  }
}

void clearStandaloneEditorFocus(String? editId) {
  try {
    if (editId == null ||
        web.window.localStorage.getItem(_editorFocusStorageKey) == editId) {
      web.window.localStorage.removeItem(_editorFocusStorageKey);
    }
  } catch (_) {}
}

void registerStandaloneEditorLifecycle({
  required void Function(String editId) onFocus,
  required Future<void> Function() onPageHide,
}) {
  web.EventStreamProviders.storageEvent.forTarget(web.window).listen((event) {
    if (event.key != _editorFocusStorageKey) return;
    final editId = event.newValue;
    if (editId != null && editId.isNotEmpty) onFocus(editId);
  });
  web.EventStreamProviders.pageHideEvent
      .forTarget(web.window)
      .listen((_) => unawaited(onPageHide()));
}

void closeCurrentPage() {
  web.window.close();
}
