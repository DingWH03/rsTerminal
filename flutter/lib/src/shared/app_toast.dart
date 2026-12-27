import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../app/app_tokens.dart';
import 'motion.dart';

enum AppToastKind { info, success, warning, error }

class AppToastAction {
  const AppToastAction({required this.label, required this.onPressed});
  final String label;
  final VoidCallback onPressed;
}

/// Show a compact frosted toast at the top-center of the screen.
///
/// Unlike Material SnackBars this floats above the chrome (title bar) instead
/// of covering the active terminal/file area. Only one toast is visible at a
/// time; repeated calls replace the previous one immediately.
void showAppToast(
  BuildContext context,
  String message, {
  AppToastKind kind = AppToastKind.info,
  Duration? duration,
  AppToastAction? action,
  IconData? icon,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null || message.trim().isEmpty) return;
  _AppToastController.show(
    overlay,
    message: message,
    kind: kind,
    duration:
        duration ??
        (kind == AppToastKind.error || kind == AppToastKind.warning
            ? const Duration(milliseconds: 2400)
            : const Duration(milliseconds: 1500)),
    action: action,
    icon: icon,
  );
}

class _AppToastController {
  static OverlayEntry? _entry;

  static void show(
    OverlayState overlay, {
    required String message,
    required AppToastKind kind,
    required Duration duration,
    AppToastAction? action,
    IconData? icon,
  }) {
    final previous = _entry;
    if (previous != null && previous.mounted) previous.remove();
    _entry = null;
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (context) => _AppToastView(
        message: message,
        kind: kind,
        duration: duration,
        action: action,
        icon: icon,
        onDismissed: () {
          if (identical(_entry, entry)) _entry = null;
          if (entry.mounted) entry.remove();
        },
      ),
    );
    _entry = entry;
    overlay.insert(entry);
  }
}

class _AppToastView extends StatefulWidget {
  const _AppToastView({
    required this.message,
    required this.kind,
    required this.duration,
    required this.action,
    required this.icon,
    required this.onDismissed,
  });

  final String message;
  final AppToastKind kind;
  final Duration duration;
  final AppToastAction? action;
  final IconData? icon;
  final VoidCallback onDismissed;

  @override
  State<_AppToastView> createState() => _AppToastViewState();
}

class _AppToastViewState extends State<_AppToastView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: kMotionNormal,
    reverseDuration: kMotionReverse,
  );
  Timer? _timer;
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _controller.forward();
    _timer = Timer(widget.duration, _dismiss);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _dismiss() async {
    if (_dismissing) return;
    _dismissing = true;
    _timer?.cancel();
    if (!mounted) return;
    await _controller.reverse();
    if (mounted) widget.onDismissed();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = AppColors.of(context);
    final (icon, tint) = switch (widget.kind) {
      AppToastKind.info => (widget.icon ?? Icons.info_outline, scheme.primary),
      AppToastKind.success => (
        widget.icon ?? Icons.check_circle_outline,
        colors.success,
      ),
      AppToastKind.warning => (
        widget.icon ?? Icons.warning_amber_rounded,
        colors.warning,
      ),
      AppToastKind.error => (widget.icon ?? Icons.error_outline, scheme.error),
    };
    final curved = CurvedAnimation(
      parent: _controller,
      curve: kMotionCurve,
      reverseCurve: kMotionReverseCurve,
    );
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.only(top: 10, left: 16, right: 16),
          child: Align(
            alignment: Alignment.topCenter,
            child: FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, -.35),
                  end: Offset.zero,
                ).animate(curved),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadii.plate),
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                      child: Material(
                        color: scheme.surfaceContainerHighest.withValues(
                          alpha: .82,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(AppRadii.plate),
                            border: Border.all(
                              color: scheme.outlineVariant.withValues(
                                alpha: .55,
                              ),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: .16),
                                blurRadius: 14,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(icon, size: 15, color: tint),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Text(
                                  widget.message,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    height: 1.25,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              if (widget.action != null) ...[
                                const SizedBox(width: 8),
                                TextButton(
                                  onPressed: () {
                                    final action = widget.action!;
                                    unawaited(
                                      _dismiss().then((_) {
                                        action.onPressed();
                                      }),
                                    );
                                  },
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(0, 24),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    textStyle: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  child: Text(widget.action!.label),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
