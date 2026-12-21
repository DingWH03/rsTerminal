import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

import '../shared/motion.dart';

/// Keep CJK glyphs on one consistent family on every platform. On Windows
/// mixed fallback selection (Segoe UI vs. DejaVuSansMono) previously caused
/// some Chinese labels to render with different shapes/weights.
List<String> get appFontFamilyFallback {
  if (Platform.isWindows) {
    return const ['Microsoft YaHei UI', 'Microsoft YaHei'];
  }
  if (Platform.isMacOS) {
    return const ['PingFang SC', 'Hiragino Sans GB'];
  }
  if (Platform.isLinux) {
    return const ['Noto Sans CJK SC', 'Noto Sans SC', 'WenQuanYi Micro Hei'];
  }
  return const [];
}

String? get appDefaultFontFamily =>
    Platform.isWindows ? 'Microsoft YaHei UI' : null;

/// Material 3 theme for RsTerminal.
///
/// The palette leans on a cool blue/teal accent, matching the old egui chrome
/// while giving the Flutter app a consistent, modern surface hierarchy.
ThemeData buildAppTheme({required Brightness brightness, Color? seed}) {
  final scheme = ColorScheme.fromSeed(
    seedColor: seed ?? const Color(0xFF3B8EEA),
    brightness: brightness,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    fontFamily: appDefaultFontFamily,
    fontFamilyFallback: appFontFamilyFallback,
  );
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 1,
      centerTitle: false,
      titleTextStyle: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
      toolbarHeight: 46,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      indicatorColor: scheme.secondaryContainer,
      selectedIconTheme: IconThemeData(color: scheme.onSecondaryContainer),
      unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      labelType: NavigationRailLabelType.all,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .6)),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: .7),
      space: 1,
      thickness: 1,
    ),
    listTileTheme: ListTileThemeData(
      dense: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      minVerticalPadding: 2,
      minLeadingWidth: 22,
      selectedTileColor: scheme.secondaryContainer.withValues(alpha: .55),
      iconColor: scheme.onSurfaceVariant,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: .45),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      side: BorderSide(color: scheme.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 450),
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(6),
      ),
      textStyle: TextStyle(color: scheme.onInverseSurface, fontSize: 12),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.linux: QuickZoomPageTransitionsBuilder(),
        TargetPlatform.windows: QuickZoomPageTransitionsBuilder(),
        TargetPlatform.macOS: QuickZoomPageTransitionsBuilder(),
        TargetPlatform.android: QuickZoomPageTransitionsBuilder(),
      },
    ),
  );
}

Color argb(int value) => Color(value);

Color withAlpha(Color c, double alpha) => c.withValues(alpha: alpha);
