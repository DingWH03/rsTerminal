import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

import '../../rust/api/types.dart';

/// Renders a small, self-contained drag ghost image synchronously off-screen.
///
/// The default super_drag_and_drop widget snapshotter requires an extra frame
/// to render the ghost during the native drag-start callback, which can fail or
/// stall on Windows and leaves drags without an image. Drawing our own image
/// avoids that race entirely.
TargetedWidgetSnapshot buildFileDragSnapshot(
  BuildContext context,
  List<String> names,
  Offset globalPosition,
  double devicePixelRatio,
) {
  final scheme = Theme.of(context).colorScheme;
  final base = names.isEmpty ? '' : names.first.split(RegExp(r'[/\\]')).last;
  final label = names.length > 1 ? '$base +${names.length - 1}' : base;
  final labelStyle = const TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w500,
    height: 1.1,
  );
  final painter = TextPainter(
    text: TextSpan(
      text: label,
      style: labelStyle.copyWith(color: scheme.onSurface),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: 220);
  const iconWidth = 16.0;
  const gap = 6.0;
  const padX = 10.0;
  final width = (padX * 2 + iconWidth + gap + painter.width).clamp(64.0, 280.0);
  const height = 34.0;
  final dpr = devicePixelRatio <= 0 ? 1.0 : devicePixelRatio;
  final pixelsW = (width * dpr).ceil();
  final pixelsH = (height * dpr).ceil();
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    Rect.fromLTWH(0, 0, pixelsW.toDouble(), pixelsH.toDouble()),
  );
  canvas.scale(dpr, dpr);
  final rect = Rect.fromLTWH(0.5, 0.5, width - 1, height - 1);
  final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(8));
  canvas.drawRRect(
    rrect.shift(const Offset(0, 1.5)),
    ui.Paint()..color = Colors.black.withValues(alpha: .22),
  );
  canvas.drawRRect(rrect, ui.Paint()..color = scheme.surfaceContainerHigh);
  canvas.drawRRect(
    rrect,
    ui.Paint()
      ..color = scheme.outlineVariant.withValues(alpha: .8)
      ..style = ui.PaintingStyle.stroke,
  );
  final iconRect = RRect.fromRectAndRadius(
    Rect.fromLTWH(padX, (height - iconWidth) / 2, iconWidth, iconWidth),
    const Radius.circular(3),
  );
  canvas.drawRRect(
    iconRect,
    ui.Paint()..color = scheme.primary.withValues(alpha: .18),
  );
  final fileIcon = TextPainter(
    text: TextSpan(
      text: String.fromCharCode(Icons.insert_drive_file_outlined.codePoint),
      style: TextStyle(
        fontFamily: Icons.insert_drive_file_outlined.fontFamily,
        package: Icons.insert_drive_file_outlined.fontPackage,
        fontSize: 13,
        color: scheme.primary,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  fileIcon.paint(
    canvas,
    Offset(
      padX + (iconWidth - fileIcon.width) / 2,
      (height - fileIcon.height) / 2,
    ),
  );
  painter.paint(
    canvas,
    Offset(padX + iconWidth + gap, (height - painter.height) / 2),
  );
  final picture = recorder.endRecording();
  final image = picture.toImageSync(pixelsW, pixelsH);
  image.devicePixelRatio = dpr;
  return TargetedWidgetSnapshot(
    WidgetSnapshot.image(image),
    Rect.fromLTWH(
      globalPosition.dx - 18,
      globalPosition.dy - height / 2,
      width,
      height,
    ),
  );
}

/// Creates a native drag configuration synchronously for local files (and after
/// async preparation for remote files) with a reliable custom drag image.
Future<DragConfiguration?> configureFileDrag({
  required BuildContext context,
  required Offset position,
  required double devicePixelRatio,
  required DragSession session,
  required List<String> names,
  required Object? localData,
  required List<DropOperation> allowedOperations,
  required FutureOr<FileDragData> Function() prepare,
  required Future<void> Function(String tempDir) cleanupTempDir,
  required void Function(String message) onError,
  void Function(String tempDir)? onTempDir,
}) async {
  if (names.isEmpty) return null;
  FileDragData data;
  try {
    final result = prepare();
    data = result is Future<FileDragData> ? await result : result;
  } catch (e) {
    onError('$e');
    return null;
  }
  if (data.error != null || data.paths.isEmpty) {
    onError(data.error ?? 'empty');
    return null;
  }
  if (!context.mounted) return null;
  final tempDir = data.tempDir;
  if (tempDir != null) {
    onTempDir?.call(tempDir);
    void onCompleted() {
      session.dragCompleted.removeListener(onCompleted);
      unawaited(cleanupTempDir(tempDir));
    }

    session.dragCompleted.addListener(onCompleted);
  }
  final items = <DragConfigurationItem>[];
  for (var i = 0; i < names.length; i++) {
    final name = names[i].split(RegExp(r'[/\\]')).last;
    final item = DragItem(localData: localData, suggestedName: name);
    final path = data.paths.length == names.length
        ? data.paths[i]
        : data.paths.first;
    item.add(Formats.fileUri(Uri.file(path)));
    items.add(
      DragConfigurationItem(
        item: item,
        image: buildFileDragSnapshot(
          context,
          names,
          position,
          devicePixelRatio,
        ),
      ),
    );
  }
  return DragConfiguration(items: items, allowedOperations: allowedOperations);
}
