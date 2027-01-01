import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/app/app_tokens.dart';
import 'package:rsterm/src/app/theme.dart';
import 'package:rsterm/src/shared/motion.dart';
import 'package:rsterm/src/shared/text_selection_controls.dart';

void main() {
  test('sidebar and file toolbar buttons share one compact size', () {
    expect(AppSizes.sidebarTabWidth, AppSizes.toolbarButton);
    expect(AppSizes.sidebarTabHeight, AppSizes.toolbarButton);
    expect(AppSizes.sidebarTabIcon, AppSizes.toolbarIcon);
    expect(AppSizes.toolbarButton, lessThanOrEqualTo(30));
  });

  test('theme registers semantic colors for both brightness modes', () {
    final light = buildAppTheme(brightness: Brightness.light);
    final dark = buildAppTheme(brightness: Brightness.dark);
    expect(light.extension<AppColors>(), AppColors.light);
    expect(dark.extension<AppColors>(), AppColors.dark);
    expect(AppColors.light.success, isNot(AppColors.dark.success));
    expect(light.splashFactory, InkRipple.splashFactory);
    expect(dark.splashFactory, InkRipple.splashFactory);
  });

  test('scrollbar theme thickens on hover and drag and allows dragging', () {
    final theme = buildAppTheme(brightness: Brightness.dark);
    final scrollbarTheme = theme.scrollbarTheme;
    expect(scrollbarTheme.interactive, isTrue);
    final thickness = scrollbarTheme.thickness!;
    final idle = thickness.resolve(const {})!;
    final hovered = thickness.resolve(const {WidgetState.hovered})!;
    final dragged = thickness.resolve(const {WidgetState.dragged})!;
    expect(hovered, greaterThan(idle));
    expect(dragged, greaterThan(idle));
    expect(dragged, lessThanOrEqualTo(idle * 1.5));
  });

  test('touch text selection handles are larger than Material defaults', () {
    final touch = appTouchTextSelectionControls;
    final material = materialTextSelectionControls;
    final touchSize = touch.getHandleSize(14);
    final materialSize = material.getHandleSize(14);
    expect(touchSize.width, greaterThan(materialSize.width));
    expect(touchSize.height, greaterThan(materialSize.height));
    expect(touchSize, const Size.square(appTouchSelectionHandleSize));
  });

  test('android keeps Skia fallback for settings rendering stability', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(manifest, contains('io.flutter.embedding.android.EnableImpeller'));
    expect(manifest, contains('android:value="false"'));
  });

  test('motion tokens keep feedback fast and ordered', () {
    expect(kMotionFast, lessThan(kMotionNormal));
    expect(kMotionNormal, lessThan(kMotionSlow));
    expect(kMotionReverse, lessThanOrEqualTo(kMotionNormal));
    expect(kMotionSlow.inMilliseconds, lessThanOrEqualTo(200));
  });
}
