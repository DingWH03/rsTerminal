/// Process-local counters for Flutter-side caches shown in settings diagnostics.
///
/// Values are updated by the owning caches; the diagnostics page reads them
/// alongside the Rust engine snapshot so both sides stay transparent.
class ClientMemoryDiagnostics {
  static const int glyphCacheMaxEntries = 1024;
  static const int glyphCacheMaxWeight = 1 << 20;

  static int glyphCacheEntries = 0;
  static int glyphCacheWeight = 0;
  static int taskSwitcherTerminalFrames = 0;
  static int taskSwitcherFileFrames = 0;
  static int taskSwitcherSnapshots = 0;
  static int taskSwitcherTerminalCells = 0;
  static int taskSwitcherFileEntries = 0;

  static void updateGlyphCache({required int entries, required int weight}) {
    glyphCacheEntries = entries;
    glyphCacheWeight = weight;
  }

  static void updateTaskSwitcher({
    required int terminalFrames,
    required int fileFrames,
    required int snapshots,
    required int terminalCells,
    required int fileEntries,
  }) {
    taskSwitcherTerminalFrames = terminalFrames;
    taskSwitcherFileFrames = fileFrames;
    taskSwitcherSnapshots = snapshots;
    taskSwitcherTerminalCells = terminalCells;
    taskSwitcherFileEntries = fileEntries;
  }

  /// Test hook to isolate diagnostics between widget tests.
  static void reset() {
    glyphCacheEntries = 0;
    glyphCacheWeight = 0;
    taskSwitcherTerminalFrames = 0;
    taskSwitcherFileFrames = 0;
    taskSwitcherSnapshots = 0;
    taskSwitcherTerminalCells = 0;
    taskSwitcherFileEntries = 0;
  }
}
