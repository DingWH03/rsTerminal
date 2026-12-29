/// Horizontal placement of one terminal glyph inside its grid cell span.
class TerminalGlyphPlacement {
  const TerminalGlyphPlacement({required this.dx, required this.scaleX});

  final double dx;
  final double scaleX;
}

/// Fit a glyph inside [cellX, cellX + cellWidth] without stretching it wider
/// than its natural size. Fallback CJK glyphs are often narrower than two
/// mono cells; centering them preserves their natural square aspect ratio
/// instead of making Chinese characters look squat. Oversized symbol/emoji
/// glyphs are compressed only as much as needed to stay inside the cell.
TerminalGlyphPlacement placeTerminalGlyph({
  required double cellX,
  required double cellWidth,
  required double glyphWidth,
}) {
  if (glyphWidth <= 0.01 || cellWidth <= 0.01) {
    return TerminalGlyphPlacement(dx: cellX, scaleX: 1.0);
  }
  final scaleX = glyphWidth > cellWidth ? cellWidth / glyphWidth : 1.0;
  final renderedWidth = glyphWidth * scaleX;
  return TerminalGlyphPlacement(
    dx: cellX + (cellWidth - renderedWidth) / 2,
    scaleX: scaleX,
  );
}
