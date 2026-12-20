import 'dart:async';

import 'package:desktop_multi_window/desktop_multi_window.dart';

import '../rust/api/types.dart';

/// Argument passed to the detached editor window's Flutter entrypoint.
const String kEditorWindowArgument = 'rsterm-editor-v1';

/// Channel registered by the main engine for editor-window handshakes.
const String kEditorBridgeChannel = 'rsterm.editorBridge';

Map<String, dynamic> textEditEventToMap(TextEditEventData event) => {
  'sessionId': event.sessionId,
  'editId': event.editId,
  'name': event.name,
  'kind': event.kind,
  'message': event.message,
};

TextEditEventData? textEditEventFromMap(Object? raw) {
  if (raw is! Map) return null;
  final sessionId = raw['sessionId'];
  final editId = raw['editId'];
  final name = raw['name'];
  final kind = raw['kind'];
  if (sessionId is! String ||
      editId is! String ||
      name is! String ||
      kind is! String) {
    return null;
  }
  final message = raw['message'];
  return TextEditEventData(
    sessionId: sessionId,
    editId: editId,
    name: name,
    kind: kind,
    message: message is String ? message : null,
  );
}

/// Creates, focuses and talks to the detached text-editor window.
///
/// Only used from the main desktop window. Operations are serialized so rapid
/// double-clicks cannot create multiple editor windows.
class EditorWindowManager {
  EditorWindowManager._();

  static final EditorWindowManager instance = EditorWindowManager._();

  Future<void> _serial = Future.value();
  String? _windowId;
  final List<Map<String, dynamic>> _pendingEvents = [];

  Future<void> ensureAndFocus({bool refresh = true}) {
    final next = _serial.then((_) => _ensureAndFocus(refresh));
    _serial = next.catchError((_) {});
    return next;
  }

  Future<void> _ensureAndFocus(bool refresh) async {
    try {
      final windows = await WindowController.getAll();
      WindowController? existing;
      for (final window in windows) {
        if (window.arguments == kEditorWindowArgument) {
          existing = window;
          break;
        }
      }
      if (existing == null) {
        final created = await WindowController.create(
          const WindowConfiguration(
            arguments: kEditorWindowArgument,
            hiddenAtLaunch: true,
          ),
        );
        _windowId = created.windowId;
        try {
          await created.show();
        } catch (_) {}
        try {
          await created.invokeMethod('focus');
        } catch (_) {}
        if (refresh) {
          try {
            await created.invokeMethod('refresh');
          } catch (_) {}
        }
        return;
      }
      _windowId = existing.windowId;
      try {
        await existing.invokeMethod('focus');
      } catch (_) {
        try {
          await existing.show();
        } catch (_) {}
      }
      if (refresh) {
        try {
          await existing.invokeMethod('refresh');
        } catch (_) {}
      }
    } catch (_) {
      // Desktop multi-window is unavailable; fall back silently.
    }
  }

  Future<bool> _invoke(String method, Object? arguments) async {
    final id = _windowId;
    if (id == null) return false;
    try {
      await WindowController.fromWindowId(id).invokeMethod(method, arguments);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> sendTextEditEvent(TextEditEventData event) async {
    final payload = textEditEventToMap(event);
    if (await _invoke('textEditEvent', payload)) return;
    _pendingEvents.add(payload);
  }

  Future<void> syncPrefs(String language, String uiTheme) async {
    await _invoke('prefs', {'language': language, 'uiTheme': uiTheme});
  }

  List<Map<String, dynamic>> drainPendingEvents() {
    final pending = List<Map<String, dynamic>>.of(_pendingEvents);
    _pendingEvents.clear();
    return pending;
  }
}
