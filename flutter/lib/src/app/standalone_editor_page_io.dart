bool get standaloneEditorPageSupported => false;

bool openStandaloneEditorPage({String? editId}) => false;

String? takeStandaloneEditorFocus() => null;

void clearStandaloneEditorFocus(String? editId) {}

void registerStandaloneEditorLifecycle({
  required void Function(String editId) onFocus,
  required Future<void> Function() onPageHide,
}) {}

void closeCurrentPage() {}
