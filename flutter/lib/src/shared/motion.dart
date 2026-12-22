import 'package:material_ui/material_ui.dart';

/// Unified motion tokens: fast hover feedback, normal selection/expansion and
/// a slightly longer route transition. Curves stay ease-out so movement feels
/// crisp instead of sluggish.
const Duration kMotionFast = Duration(milliseconds: 90);
const Duration kMotionNormal = Duration(milliseconds: 140);
const Duration kMotionSlow = Duration(milliseconds: 190);
const Duration kMotionReverse = Duration(milliseconds: 110);
const Curve kMotionCurve = Curves.easeOutCubic;
const Curve kMotionReverseCurve = Curves.easeInCubic;

/// Fast Android-style app-open zoom transition.
const Duration kQuickZoomDuration = kMotionSlow;
const Duration kQuickZoomReverseDuration = kMotionReverse;

Widget quickZoomTransition(Widget child, Animation<double> animation) {
  return FadeTransition(
    opacity: animation,
    child: ScaleTransition(
      scale: Tween<double>(begin: 0.88, end: 1.0).animate(animation),
      child: child,
    ),
  );
}

class QuickZoomPageTransitionsBuilder extends PageTransitionsBuilder {
  const QuickZoomPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: kMotionCurve,
      reverseCurve: kMotionReverseCurve,
    );
    return quickZoomTransition(child, curved);
  }
}
