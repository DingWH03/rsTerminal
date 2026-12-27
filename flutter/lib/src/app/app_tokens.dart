import 'package:material_ui/material_ui.dart';

/// Semantic color tokens shared by every platform surface.
///
/// Feature widgets should use these tokens (or [ColorScheme]) instead of
/// embedding raw color literals so light/dark themes stay consistent.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.success,
    required this.warning,
    required this.info,
    required this.accent,
    required this.ble,
    required this.danger,
  });

  static const Color seed = Color(0xFF3B8EEA);

  static const AppColors light = AppColors(
    success: Color(0xFF2E9A6C),
    warning: Color(0xFFC8891E),
    info: Color(0xFF2F7FD6),
    accent: Color(0xFF7C6BE0),
    ble: Color(0xFF2D93B5),
    danger: Color(0xFFD14343),
  );

  static const AppColors dark = AppColors(
    success: Color(0xFF45C08A),
    warning: Color(0xFFE0A43A),
    info: Color(0xFF4A9BF0),
    accent: Color(0xFFA493FF),
    ble: Color(0xFF4BAFD0),
    danger: Color(0xFFE66767),
  );

  /// Healthy / connected / local sessions and memory metrics.
  final Color success;

  /// Waiting / dirty / disk pressure / directory accents.
  final Color warning;

  /// SSH, file manager and CPU metrics.
  final Color info;

  /// Secondary highlight and network/uptime accents.
  final Color accent;

  /// Bluetooth Low Energy connections.
  final Color ble;

  /// Destructive actions and hard error emphasis.
  final Color danger;

  static AppColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AppColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  AppColors copyWith({
    Color? success,
    Color? warning,
    Color? info,
    Color? accent,
    Color? ble,
    Color? danger,
  }) => AppColors(
    success: success ?? this.success,
    warning: warning ?? this.warning,
    info: info ?? this.info,
    accent: accent ?? this.accent,
    ble: ble ?? this.ble,
    danger: danger ?? this.danger,
  );

  @override
  AppColors lerp(covariant AppColors? other, double t) {
    if (other == null) return this;
    return AppColors(
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      info: Color.lerp(info, other.info, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      ble: Color.lerp(ble, other.ble, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}

/// Shared compact control sizes (logical pixels).
class AppSizes {
  AppSizes._();

  static const double compactButton = 28;
  static const double toolbarButton = 30;
  static const double toolbarIcon = 19;
  static const double inputHeight = 32;
  static const double rowHeight = 34;
  static const double sidebarTabWidth = toolbarButton;
  static const double sidebarTabHeight = toolbarButton;
  static const double sidebarTabIcon = toolbarIcon;
  static const double iconSmall = 16;
  static const double iconMedium = 18;
  static const double iconLarge = 20;
}

/// Shared corner radii.
class AppRadii {
  AppRadii._();

  static const double small = 6;
  static const double control = 8;
  static const double plate = 10;
  static const double pill = 10;
  static const double card = 12;
  static const double large = 14;
}

/// Shared spacing values.
class AppSpace {
  AppSpace._();

  static const double xs = 4;
  static const double sm = 6;
  static const double md = 8;
  static const double lg = 12;
}
