import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/app/editor_launch.dart';

void main() {
  test('recognizes standalone editor launcher executable names', () {
    expect(
      isEditorExecutablePath(
        r'C:\Program Files\RsTerminal\rsTerminalEditor.exe',
      ),
      isTrue,
    );
    expect(
      isEditorExecutablePath('/usr/lib/rsTerminal/rsTerminalEditor'),
      isTrue,
    );
    expect(isEditorExecutablePath('/usr/bin/rsTerminal-editor'), isTrue);
    expect(
      isEditorExecutablePath(r'C:\Program Files\RsTerminal\rsterm.exe'),
      isFalse,
    );
    expect(isEditorExecutablePath('/usr/lib/rsTerminal/rsterm'), isFalse);
  });
}
