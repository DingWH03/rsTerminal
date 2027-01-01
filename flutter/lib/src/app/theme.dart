import 'platform_info.dart';

import 'package:material_ui/material_ui.dart';

import '../shared/motion.dart';
import 'app_tokens.dart';

/// Keep CJK glyphs on one consistent family on every platform. On Windows
/// mixed fallback selection (Segoe UI vs. DejaVuSansMono) previously caused
/// some Chinese labels to render with different shapes/weights.
List<String> get appFontFamilyFallback {
  if (appIsWindows) {
    return const ['Microsoft YaHei UI', 'Microsoft YaHei'];
  }
  if (appIsMacOS) {
    return const ['PingFang SC', 'Hiragino Sans GB'];
  }
  if (appIsLinux) {
    return const ['Noto Sans CJK SC', 'Noto Sans SC', 'WenQuanYi Micro Hei'];
  }
  if (appIsWeb) {
    // Bundled locally under flutter/web/fonts so CanvasKit never depends on
    // the external Google Fonts fallback CDN.
    return const ['RsCjkFallback'];
  }
  return const [];
}

String? get appDefaultFontFamily => appIsWindows ? 'Microsoft YaHei UI' : null;

/// Material 3 theme for RsTerminal.
///
/// The palette leans on a cool blue/teal accent, matching the old egui chrome
/// while giving the Flutter app a consistent, modern surface hierarchy.
ThemeData buildAppTheme({required Brightness brightness, Color? seed}) {
  final scheme = ColorScheme.fromSeed(
    seedColor: seed ?? AppColors.seed,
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
  final colors = brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;
  final scrollbarIdle = appIsAndroid ? 4.0 : 8.0;
  final scrollbarActive = appIsAndroid ? 6.0 : 10.0;
  return base.copyWith(
    extensions: [colors],
    scrollbarTheme: ScrollbarThemeData(
      // Allow thumb/track dragging on touch platforms as well as desktop.
      interactive: true,
      thickness: WidgetStateProperty.resolveWith((states) {
        final active =
            states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.dragged);
        return active ? scrollbarActive : scrollbarIdle;
      }),
    ),
    // Android defaults to the shader-based InkSparkle splash, which has shown
    // rendering corruption on some Android GPU/Impeller combinations. Use the
    // canvas-safe ripple consistently across platforms.
    splashFactory: InkRipple.splashFactory,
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
        borderRadius: BorderRadius.circular(AppRadii.plate),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .62)),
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
        borderRadius: BorderRadius.circular(AppRadii.control),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.control),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.control),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.large),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .7)),
      ),
      insetPadding: const EdgeInsets.all(12),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: const WidgetStatePropertyAll(Size(0, 30)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        ),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
        ),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
      ),
    ),
    switchTheme: SwitchThemeData(
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    checkboxTheme: CheckboxThemeData(
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
        ),
        minimumSize: const Size(0, AppSizes.inputHeight),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
        ),
        minimumSize: const Size(0, AppSizes.inputHeight),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
        ),
        minimumSize: const Size(0, AppSizes.toolbarButton),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(AppSizes.toolbarButton, AppSizes.toolbarButton),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
        ),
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
