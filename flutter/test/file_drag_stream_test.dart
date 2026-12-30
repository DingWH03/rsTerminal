import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/features/files/file_drag.dart';
import 'package:rsterm/src/rust/api/types.dart';
import 'package:super_clipboard/super_clipboard.dart';

class _CancelNotifier extends ChangeNotifier {
  void cancel() => notifyListeners();
}

class _FakeProgress implements WriteProgress {
  final _CancelNotifier _cancel = _CancelNotifier();
  @override
  Listenable get onCancel => _cancel;
  @override
  void updateProgress(double fraction) {}
  void cancel() => _cancel.cancel();
}

class _FakeSink implements EventSink<Uint8List> {
  final bytes = BytesBuilder();
  final addSizes = <int>[];
  final errors = <Object>[];
  int closeCalls = 0;

  @override
  void add(Uint8List event) {
    addSizes.add(event.length);
    bytes.add(event);
  }
  @override
  void addError(Object error, [StackTrace? stackTrace]) => errors.add(error);
  @override
  void close() {
    closeCalls++;
  }
}

FileDragStreamData _file(int size) => FileDragStreamData(
  streamId: 'stream-1',
  name: 'remote.bin',
  size: BigInt.from(size),
);

void main() {
  test(
    'virtual file stream pumps chunks, closes sink and releases handle',
    () async {
      final sink = _FakeSink();
      final progress = _FakeProgress();
      final closed = <String>[];
      final calls = <int>[];
      await streamVirtualFile(
        file: _file(5),
        readChunk: (streamId, maxBytes) async {
          calls.add(maxBytes);
          return calls.length == 1
              ? FileDragChunkData(
                  data: Uint8List.fromList([1, 2, 3]),
                  done: false,
                )
              : FileDragChunkData(data: Uint8List.fromList([4, 5]), done: true);
        },
        closeStream: closed.add,
        sinkProvider: ({required int fileSize}) {
          expect(fileSize, 5);
          return sink;
        },
        progress: progress,
        chunkBytes: 1024,
      );
      expect(sink.bytes.takeBytes(), [1, 2, 3, 4, 5]);
      expect(sink.errors, isEmpty);
      expect(sink.closeCalls, 1);
      expect(closed, ['stream-1']);
      expect(calls, [1024, 1024]);
    },
  );

  test(
    'virtual file stream slices large chunks into bounded sink writes',
    () async {
      final sink = _FakeSink();
      final progress = _FakeProgress();
      final payload = Uint8List.fromList(
        List<int>.generate(40 * 1024, (index) => index & 0xff),
      );
      await streamVirtualFile(
        file: _file(payload.length),
        readChunk: (_, _) async =>
            FileDragChunkData(data: payload, done: true),
        closeStream: (_) {},
        sinkProvider: ({required int fileSize}) => sink,
        progress: progress,
        chunkBytes: 1024 * 1024,
      );
      expect(sink.addSizes, [16 * 1024, 16 * 1024, 8 * 1024]);
      expect(sink.bytes.takeBytes(), payload);
      expect(sink.closeCalls, 1);
    },
  );

  test('virtual file stream reports read errors to the sink', () async {
    final sink = _FakeSink();
    final closed = <String>[];
    await streamVirtualFile(
      file: _file(1),
      readChunk: (_, _) async => FileDragChunkData(
        data: Uint8List(0),
        done: true,
        error: 'permission denied',
      ),
      closeStream: closed.add,
      sinkProvider: ({required int fileSize}) => sink,
      progress: _FakeProgress(),
    );
    expect(sink.errors.single.toString(), contains('permission denied'));
    expect(sink.closeCalls, 0);
    expect(closed, ['stream-1']);
  });

  test(
    'virtual file stream stops on cancel and closes the stream handle',
    () async {
      final sink = _FakeSink();
      final progress = _FakeProgress();
      final closed = <String>[];
      var reads = 0;
      await streamVirtualFile(
        file: _file(10),
        readChunk: (_, _) async {
          reads++;
          progress.cancel();
          return FileDragChunkData(data: Uint8List.fromList([1]), done: false);
        },
        closeStream: closed.add,
        sinkProvider: ({required int fileSize}) => sink,
        progress: progress,
      );
      expect(reads, 1);
      expect(sink.bytes.length, 0);
      expect(sink.closeCalls, 0);
      expect(closed, ['stream-1']);
    },
  );

  testWidgets('unsupported virtual-file platforms release stream handles', (
    tester,
  ) async {
    if (Platform.isWindows) return;
    final closed = <String>[];
    String? error;
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) {
            context = ctx;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    final result = await configureFileDrag(
      context: context,
      position: Offset.zero,
      devicePixelRatio: 1,
      names: const ['remote.bin'],
      localData: null,
      allowedOperations: const [],
      prepare: () => FileDragData(paths: const [], virtualFiles: [_file(5)]),
      readStream: (_, _) async =>
          FileDragChunkData(data: Uint8List(0), done: true),
      closeStream: closed.add,
      onError: (message) => error = message,
    );
    expect(result, isNull);
    expect(error, contains('not supported'));
    expect(closed, ['stream-1']);
  });
}
