import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/editor_route.dart';

void main() {
  test('recognizes the standalone editor route', () {
    expect(
      isEditorPageRoute(Uri.parse('http://localhost:7337/editor')),
      isTrue,
    );
    expect(
      isEditorPageRoute(Uri.parse('http://localhost:7337/editor/')),
      isTrue,
    );
    expect(
      isEditorPageRoute(Uri.parse('http://localhost:7337/?page=editor')),
      isTrue,
    );
    expect(isEditorPageRoute(Uri.parse('http://localhost:7337/')), isFalse);
    expect(
      isEditorPageRoute(Uri.parse('http://localhost:7337/files')),
      isFalse,
    );
  });

  test('builds editor URLs and preserves auth parameters', () {
    final base = Uri.parse('http://127.0.0.1:7337/?token=abc&lang=zh');
    expect(
      editorPageUrl(base),
      'http://127.0.0.1:7337/editor?token=abc&lang=zh',
    );
    expect(
      editorPageUrl(base, editId: 'edit-42'),
      'http://127.0.0.1:7337/editor?token=abc&lang=zh&edit=edit-42',
    );
  });

  test('drops legacy page parameter and stale edit target', () {
    final legacy = Uri.parse(
      'http://127.0.0.1:7337/?page=editor&token=t&edit=old',
    );
    expect(editorPageUrl(legacy), 'http://127.0.0.1:7337/editor?token=t');
    expect(
      editorPageUrl(legacy, editId: 'new'),
      'http://127.0.0.1:7337/editor?token=t&edit=new',
    );
  });
}
