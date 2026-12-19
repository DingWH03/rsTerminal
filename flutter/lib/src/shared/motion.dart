import 'package:material_ui/material_ui.dart';

/// Fast Android-style app-open zoom transition.
const Duration kQuickZoomDuration = Duration(milliseconds: 190);
const Duration kQuickZoomReverseDuration = Duration(milliseconds: 130);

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
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return quickZoomTransition(child, curved);
  }
}
