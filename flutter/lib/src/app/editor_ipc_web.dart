import '../rust/api/types.dart';
import 'app_controller.dart';

String editorEndpointPath(String configDir) => '';

class EditorIpcServer {
  EditorIpcServer._();

  static final EditorIpcServer instance = EditorIpcServer._();

  String? get endpointPath => null;
  bool get hasClients => false;

  Future<void> start(AppController controller) async {}
  Future<void> stop() async {}
  Future<bool> requestCloseDocuments({
    String? sessionId,
    Duration timeout = const Duration(seconds: 30),
  }) async => true;
  void notifyDocumentsChanged({String? focusEditId}) {}
  void notifyFocus(String? editId) {}
  void notifyPrefs(PrefsData prefs) {}
  void notifyTextEditEvent(TextEditEventData event) {}
  void rememberOpenDocument(String sessionId, String editId) {}
  Future<void> showSettings() async {}
  Future<void> ensureEditor({String? focusEditId}) async {}
}
