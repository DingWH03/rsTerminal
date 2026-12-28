import 'package:rsterm/src/rust/api/types.dart';

/// Test fixture matching the Rust-provided syntax palette DTO shape.
SyntaxPaletteData testSyntaxPalette() => const SyntaxPaletteData(
  keyword: 0xFF7C3AED,
  typeName: 0xFF1D4ED8,
  string: 0xFF15803D,
  comment: 0xFF6B7280,
  number: 0xFFC2410C,
  operatorColor: 0xFF0E7490,
  bracket: 0xFFB45309,
  key: 0xFF1D4ED8,
  logError: 0xFFDC2626,
  logWarning: 0xFFB45309,
  logInfo: 0xFF2563EB,
  logSuccess: 0xFF15803D,
  logDebug: 0xFF6B7280,
);
