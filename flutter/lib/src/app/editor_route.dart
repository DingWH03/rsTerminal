/// Shared route helpers for the standalone web editor page.
///
/// Kept free of platform imports so both web entry points and unit tests can
/// use the same rules.
bool isEditorPageRoute(Uri uri) =>
    uri.path == '/editor' ||
    uri.path == '/editor/' ||
    uri.queryParameters['page'] == 'editor';

/// Build the `/editor` URL while preserving auth/query parameters. When an
/// [editId] is supplied the editor page focuses that document on boot.
Uri editorPageUri(Uri base, {String? editId}) {
  final params = Map<String, String>.from(base.queryParameters)..remove('page');
  if (editId != null && editId.isNotEmpty) {
    params['edit'] = editId;
  } else {
    params.remove('edit');
  }
  return base.replace(
    path: '/editor',
    queryParameters: params.isEmpty ? null : params,
  );
}

String editorPageUrl(Uri base, {String? editId}) =>
    editorPageUri(base, editId: editId).toString();
