import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rsterm/src/app/l10n.dart';
import 'package:rsterm/src/features/files/file_activity_footer.dart';
import 'package:rsterm/src/rust/api/types.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shows pending file count, every file and open job progress', (
    tester,
  ) async {
    final l10n = await L10n.load('en');
    String? cancelledJob;
    var cancelledTransfer = false;
    final transfer = TransferData(
      active: true,
      progress: 0.5,
      label: 'Upload backup',
      statusMessage: null,
      failed: false,
      cancelled: false,
      queued: 0,
      pendingFiles: 2,
      files: [
        TransferFileData(
          name: 'alpha.bin',
          state: 'done',
          progress: 1,
          bytesDone: BigInt.from(10),
          totalBytes: BigInt.from(10),
        ),
        TransferFileData(
          name: 'beta.bin',
          state: 'running',
          progress: 0.25,
          bytesDone: BigInt.from(5),
          totalBytes: BigInt.from(20),
        ),
      ],
      tasks: const [],
    );
    final job = FileOpenJobData(
      jobId: 'job-1',
      sessionId: 's1',
      pane: 'remote',
      name: 'notes.txt',
      remote: true,
      stage: 'reading',
      bytesDone: BigInt.from(40),
      totalBytes: BigInt.from(100),
      cancelRequested: false,
      done: false,
      error: null,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: FileActivityFooter(
              l10n: l10n,
              storageTotal: BigInt.from(1000),
              storageAvail: BigInt.from(400),
              transfer: transfer,
              openJobs: [job],
              onCancelTransfer: () => cancelledTransfer = true,
              onCancelOpenJob: (id) => cancelledJob = id,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('Upload backup'), findsOneWidget);
    expect(find.textContaining('2 file(s) pending'), findsOneWidget);
    expect(find.text('alpha.bin'), findsOneWidget);
    expect(find.text('beta.bin'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(find.textContaining('notes.txt'), findsOneWidget);
    expect(find.textContaining('Reading file'), findsOneWidget);
    expect(find.text('40%'), findsOneWidget);
    expect(find.textContaining('Storage 60%'), findsOneWidget);

    await tester.tap(find.byTooltip('Stop'));
    expect(cancelledTransfer, isTrue);
    await tester.tap(find.byTooltip('Cancel'));
    expect(cancelledJob, 'job-1');
  });
}
