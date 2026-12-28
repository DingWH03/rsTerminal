/// Bounded grid-preview policy shared by renderer and contract tests.
///
/// The grid requests previews only for tiles built by `GridView.builder`
/// (visible/near viewport), batched into one backend call per pane. Remote
/// SFTP panes use a smaller budget and delayed trigger to avoid N+1 readdir
/// bursts, while local panes can prefetch a few more visible folders.
const int directoryPreviewBatchPathLimit = 12;
const int directoryPreviewEntryLimit = 4;
const Duration remoteDirectoryPreviewDelay = Duration(milliseconds: 120);

int directoryPreviewBudget(String pane) => pane == 'remote' ? 2 : 6;
