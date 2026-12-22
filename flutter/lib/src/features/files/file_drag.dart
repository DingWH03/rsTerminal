import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

import '../../rust/api/types.dart';

/// Compact drag preview that is cheap and reliable to snapshot on every
/// platform (unlike snapshotting a full file row, which can fail for complex
/// rows and leaves the drag without an image).
class FileDragPreview extends StatelessWidget {
  const FileDragPreview({super.key, required this.names});

  final List<String> names;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = names.isEmpty ? '' : names.first.split(RegExp(r'[/\\]')).last;
    final label = names.length > 1 ? '$base +${names.length - 1}' : base;
    return Material(
      color: scheme.surfaceContainerHigh,
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: .28),
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.insert_drive_file_outlined,
              size: 16,
              color: scheme.primary,
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Builds a drag configuration whose filesystem paths are materialized only
/// when an external drop target asks for them.
///
/// Internal drags only use [localData], so starting a drag never waits on
/// remote downloads or filesystem copies, eliminating the UI freezes that
/// occurred when preparing all file paths up-front.
Future<DragConfiguration?> configureLazyFileDrag({
  required DragConfiguration config,
  required DragSession session,
  required List<String> names,
  required Object? localData,
  required Future<FileDragData> Function() prepare,
  required Future<void> Function(String tempDir) cleanupTempDir,
  required void Function(String message) onError,
  void Function(String tempDir)? onTempDir,
}) async {
  if (config.items.isEmpty || names.isEmpty) return null;
  final image = config.items.first.image;
  Future<FileDragData>? prepareFuture;
  String? tempDir;
  var dragDone = false;
  var cleaned = false;

  void cleanup() {
    if (cleaned) return;
    cleaned = true;
    final dir = tempDir;
    tempDir = null;
    if (dir != null) {
      unawaited(cleanupTempDir(dir));
    }
  }

  void onCompleted() {
    dragDone = true;
    session.dragCompleted.removeListener(onCompleted);
    if (tempDir != null) cleanup();
  }

  session.dragCompleted.addListener(onCompleted);

  Future<FileDragData> prepareOnce() async {
    final existing = prepareFuture;
    if (existing != null) return existing;
    final future = prepare();
    prepareFuture = future;
    try {
      final data = await future;
      if (data.tempDir != null) {
        tempDir = data.tempDir;
        onTempDir?.call(data.tempDir!);
        if (dragDone) cleanup();
      }
      return data;
    } catch (e) {
      onError('$e');
      rethrow;
    }
  }

  final items = <DragConfigurationItem>[];
  for (var i = 0; i < names.length; i++) {
    final name = names[i].split(RegExp(r'[/\\]')).last;
    final index = i;
    final item = DragItem(localData: localData, suggestedName: name);
    item.add(
      Formats.fileUri.lazy(() async {
        final data = await prepareOnce();
        if (data.error != null) {
          onError(data.error!);
          throw StateError(data.error!);
        }
        if (index >= data.paths.length) {
          throw StateError('Prepared drag path missing');
        }
        return Uri.file(data.paths[index]);
      }),
    );
    items.add(DragConfigurationItem(item: item, image: image));
  }
  return DragConfiguration(
    items: items,
    allowedOperations: config.allowedOperations,
  );
}
