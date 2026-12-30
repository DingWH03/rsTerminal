import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:super_clipboard/super_clipboard.dart'
    show
        PlatformFormat,
        SimpleFileFormat,
        SimplePlatformCodec,
        SimpleValueFormat,
        VirtualFileEventSinkProvider,
        WriteProgress;
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

import '../../app/platform_info.dart';
import '../../rust/api/types.dart';

Object? _encodeRawBytes(Uint8List value, PlatformFormat format) => value;

final _shellIdListFormat = SimpleValueFormat<Uint8List>(
  windows: SimplePlatformCodec<Uint8List>(
    formats: const ['Shell IDList Array'],
    onEncode: _encodeRawBytes,
  ),
);

final _preferredDropEffectFormat = SimpleValueFormat<Uint8List>(
  windows: SimplePlatformCodec<Uint8List>(
    formats: const ['Preferred DropEffect'],
    onEncode: _encodeRawBytes,
  ),
);

const _virtualFileFormat = SimpleFileFormat(
  mimeTypes: ['application/octet-stream'],
);

Uint8List _dropEffectBytes(int effect) {
  final bytes = Uint8List(4);
  ByteData.sublistView(bytes).setUint32(0, effect, Endian.little);
  return bytes;
}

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

/// Streams one remote file into a native virtual-file provider without
/// materializing a full temporary copy. Runs until EOF, cancellation or error.
Future<void> streamVirtualFile({
  required FileDragStreamData file,
  required Future<FileDragChunkData> Function(String streamId, int maxBytes)
  readChunk,
  required void Function(String streamId) closeStream,
  required VirtualFileEventSinkProvider sinkProvider,
  required WriteProgress progress,
  int chunkBytes = 1024 * 1024,
}) async {
  const writeSliceBytes = 16 * 1024;
  var cancelled = false;
  void onCancel() => cancelled = true;
  progress.onCancel.addListener(onCancel);
  EventSink? sink;
  var closeSink = true;
  try {
    sink = sinkProvider(fileSize: file.size.toInt());
    while (!cancelled) {
      final chunk = await readChunk(file.streamId, chunkBytes);
      if (cancelled) break;
      if (chunk.error != null) {
        throw StateError(chunk.error!);
      }
      // The native virtual-file sink writes in 16 KiB native calls and may
      // spill large streams to temp files synchronously. Slice writes and
      // yield to the event loop so a large remote drag cannot freeze UI
      // painting, input or cancellation.
      final data = chunk.data;
      for (var offset = 0; offset < data.length; offset += writeSliceBytes) {
        if (cancelled) break;
        final end = math.min(offset + writeSliceBytes, data.length);
        final slice = offset == 0 && end == data.length
            ? data
            : Uint8List.sublistView(data, offset, end);
        sink.add(slice);
        if (end < data.length) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      if (cancelled) break;
      if (chunk.done) {
        sink.close();
        closeSink = false;
        break;
      }
    }
  } catch (e) {
    if (!cancelled && sink != null) {
      try {
        sink.addError(e.toString());
      } catch (_) {}
      closeSink = false;
    }
  } finally {
    progress.onCancel.removeListener(onCancel);
    if (sink != null && closeSink && !cancelled) {
      try {
        sink.close();
      } catch (_) {}
    }
    try {
      closeStream(file.streamId);
    } catch (_) {}
  }
}

/// Creates a native drag configuration synchronously for local files (and after
/// async preparation for remote files) with a reliable custom drag image.
Future<DragConfiguration?> configureFileDrag({
  required BuildContext context,
  required Offset position,
  required double devicePixelRatio,
  required List<String> names,
  required Object? localData,
  required List<DropOperation> allowedOperations,
  required FutureOr<FileDragData> Function() prepare,
  required Future<FileDragChunkData> Function(String streamId, int maxBytes)
  readStream,
  required void Function(String streamId) closeStream,
  required void Function(String message) onError,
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
  void closeVirtualStreams() {
    for (final file in data.virtualFiles) {
      try {
        closeStream(file.streamId);
      } catch (_) {}
    }
  }

  if (data.error != null || (data.paths.isEmpty && data.virtualFiles.isEmpty)) {
    closeVirtualStreams();
    onError(data.error ?? 'empty');
    return null;
  }
  if (!context.mounted) {
    closeVirtualStreams();
    return null;
  }
  // Materialized temporary directories are tracked by the Engine per source
  // session and removed only when that session closes, not when the drag ends
  // or the file page is disposed.
  final items = <DragConfigurationItem>[];
  if (data.virtualFiles.isNotEmpty) {
    if (!appIsWindows) {
      closeVirtualStreams();
      onError('virtual file drag is not supported on this platform');
      return null;
    }
    for (var i = 0; i < data.virtualFiles.length; i++) {
      final file = data.virtualFiles[i];
      final item = DragItem(localData: localData, suggestedName: file.name);
      item.addVirtualFile(
        format: _virtualFileFormat,
        provider: (sinkProvider, progress) {
          unawaited(
            streamVirtualFile(
              file: file,
              readChunk: readStream,
              closeStream: closeStream,
              sinkProvider: sinkProvider,
              progress: progress,
            ),
          );
        },
      );
      if (appIsWindows && i == 0) {
        item.add(_preferredDropEffectFormat(_dropEffectBytes(1)));
      }
      final snapshotNames = names.isNotEmpty ? names : [file.name];
      items.add(
        DragConfigurationItem(
          item: item,
          image: buildFileDragSnapshot(
            context,
            snapshotNames,
            position,
            devicePixelRatio,
          ),
        ),
      );
    }
    return DragConfiguration(
      items: items,
      allowedOperations: const [DropOperation.copy],
    );
  }
  for (var i = 0; i < names.length; i++) {
    final name = names[i].split(RegExp(r'[/\\]')).last;
    final item = DragItem(localData: localData, suggestedName: name);
    final path = data.paths.length == names.length
        ? data.paths[i]
        : data.paths.first;
    item.add(Formats.fileUri(Uri.file(path)));
    if (appIsWindows && i == 0) {
      final shellIds = data.shellIdList;
      if (shellIds != null && shellIds.isNotEmpty) {
        item.add(_shellIdListFormat(shellIds));
      }
      final preferMove =
          allowedOperations.contains(DropOperation.move) &&
          !allowedOperations.contains(DropOperation.copy);
      item.add(
        _preferredDropEffectFormat(_dropEffectBytes(preferMove ? 2 : 1)),
      );
    }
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

/// Collects local filesystem paths from a native file drop.
///
/// Callers must await this while their `onPerformDrop` callback is still
/// running: Windows ends the OLE drop operation and invalidates the drop data
/// reader as soon as the callback returns, so deferred reads silently lose
/// the dropped paths.
Future<List<String>> collectDroppedFilePaths(List<DropItem> items) async {
  final futures = <Future<List<String>>>[];
  for (final item in items) {
    if (item.localData != null) continue;
    final reader = item.dataReader;
    if (reader == null || !reader.canProvide(Formats.fileUri)) continue;
    final completer = Completer<List<String>>();
    final progress = reader.getValue<Uri>(
      Formats.fileUri,
      (uri) {
        final path = uri != null && uri.isScheme('file')
            ? uri.toFilePath()
            : null;
        if (!completer.isCompleted) {
          completer.complete(path == null || path.isEmpty ? const [] : [path]);
        }
      },
      onError: (_) {
        if (!completer.isCompleted) completer.complete(const []);
      },
    );
    if (progress == null) {
      if (!completer.isCompleted) completer.complete(const []);
      continue;
    }
    futures.add(
      completer.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => const [],
      ),
    );
  }
  final lists = await Future.wait(futures);
  return lists.expand((e) => e).toList(growable: false);
}
