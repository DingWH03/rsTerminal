import 'package:flutter/widgets.dart';

import '../../app/app.dart';

/// Single pointer/touch policy shared by the file manager and sidebar files.
///
/// The explicit input-mode preference is the source of truth. Actual pointer
/// kind is only used as a safety guard against starting a native file drag
/// with a touch pointer; it must not switch menu presentation or scroll rules
/// on its own.
class FileInteractionPolicy {
  const FileInteractionPolicy({required this.touch});

  factory FileInteractionPolicy.of(BuildContext context) =>
      FileInteractionPolicy(
        touch: AppScope.of(context).prefs.inputMode == 'touch',
      );

  final bool touch;

  bool get allowExternalDrag => !touch;
  bool get allowLongPressMenu => touch;
  bool get allowSecondaryMenu => !touch;
  bool get useTouchMenu => touch;
}
