import 'package:web/web.dart' as web;

import 'editor_route.dart';

bool get standaloneEditorPageSupported => true;

void openStandaloneEditorPage({String? editId}) {
  web.window.open(editorPageUrl(Uri.base, editId: editId), 'rsterm-editor');
}

void closeCurrentPage() {
  web.window.close();
}
