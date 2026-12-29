import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/features/terminal/terminal_glyph_layout.dart';

void main() {
  test('wide fallback glyphs are centered without horizontal stretching', () {
    final placement = placeTerminalGlyph(
      cellX: 10,
      cellWidth: 16.86,
      glyphWidth: 14,
    );
    expect(placement.scaleX, 1.0);
    expect(placement.dx, closeTo(11.43, 0.001));
  });

  test('oversized glyphs are compressed to stay inside their cells', () {
    final placement = placeTerminalGlyph(
      cellX: 4,
      cellWidth: 10,
      glyphWidth: 20,
    );
    expect(placement.scaleX, 0.5);
    expect(placement.dx, 4);
  });

  test('matching and zero-width glyphs keep their cell origin', () {
    final matching = placeTerminalGlyph(
      cellX: 7,
      cellWidth: 8.43,
      glyphWidth: 8.43,
    );
    expect(matching.scaleX, 1.0);
    expect(matching.dx, 7);
    final empty = placeTerminalGlyph(cellX: 3, cellWidth: 8.43, glyphWidth: 0);
    expect(empty.scaleX, 1.0);
    expect(empty.dx, 3);
  });
}
