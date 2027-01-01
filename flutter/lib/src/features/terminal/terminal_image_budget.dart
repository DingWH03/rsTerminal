import 'dart:math' as math;

/// Global cap for decoded terminal image pixels across all surfaces/bridges.
///
/// The budget only tracks pixels that are currently retained by a surface's
/// decoded image map. Images evicted on scroll/session change release their
/// pixels immediately; when a new image cannot fit, the decoder shrinks the
/// target width (down to a small floor) before retrying/denying the decode.
class TerminalImagePixelBudget {
  static const int defaultMaxPixels = 64 * 1024 * 1024;
  static int _maxPixels = defaultMaxPixels;
  static int _usedPixels = 0;

  static int get maxPixels => _maxPixels;
  static int get usedPixels => _usedPixels;

  static void configure({int? maxPixels, bool reset = false}) {
    if (maxPixels != null) {
      _maxPixels = math.max(1, maxPixels);
    }
    if (reset) _usedPixels = 0;
    if (_usedPixels > _maxPixels) _usedPixels = _maxPixels;
  }

  static bool tryReserve(int pixels) {
    if (pixels <= 0) return true;
    final next = _usedPixels + pixels;
    if (next > _maxPixels) return false;
    _usedPixels = next;
    return true;
  }

  static void release(int pixels) {
    if (pixels <= 0) return;
    _usedPixels = math.max(0, _usedPixels - pixels);
  }
}
