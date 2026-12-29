import 'package:flutter_test/flutter_test.dart';
import 'package:rsterm/src/features/files/file_preview_policy.dart';

void main() {
  test('grid preview budgets stay bounded and remote is stricter', () {
    final remote = directoryPreviewBudget('remote');
    final local = directoryPreviewBudget('right');
    expect(remote, 2);
    expect(local, 6);
    expect(remote, lessThan(local));
    expect(local, lessThanOrEqualTo(directoryPreviewBatchPathLimit));
    expect(directoryPreviewEntryLimit, inInclusiveRange(1, 8));
    expect(remoteDirectoryPreviewDelay, greaterThan(Duration.zero));
  });
}
