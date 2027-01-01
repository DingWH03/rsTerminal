// Shared contract for the native and Web bridges.
// Both bridge_io.dart and bridge_web.dart extend this class so analyzer checks
// that method names, parameters and return types stay in sync.
import 'dart:async';
import 'dart:typed_data';

import '../rust/api/types.dart';

abstract class BridgeContract {
  bool get isRemote;
  dynamic get remoteClient;
  void Function()? get onUserInput;
  set onUserInput(void Function()? value);
  void Function(String message)? onTransportError;

  /// Optional push stream fired when the backend receives new session output
  /// or state changes. Native bridges use this to wake the runtime loop
  /// immediately; the Web bridge keeps its long-poll model and returns null.
  Stream<void>? get runtimeWakeEvents => null;
  Future<void> authenticate();
  Future<BootstrapData> bootstrap();
  Future<String?> diagnosticsLogPath();
  Future<String?> diagnosticsLogTail({
    int maxLines = 160,
    int maxBytes = 16384,
  });
  Future<MemoryDiagnosticsData> memoryDiagnostics();
  Future<OpResult> savePrefs(PrefsData prefs);
  Future<OpResult> saveConnection(ConnectionData data);
  Future<OpResult> importSshConfig();
  Future<OpResult> openExternalUrl(String url);
  Future<ImportedThemeData> readTerminalTheme(String path);
  Future<OpResult> importTerminalFont(String path);
  Future<OpResult> setConnectionPassword(String id, String password);
  Future<OpResult> deleteConnection(String id);
  Future<OpResult> toggleConnectionFavorite(String id);
  Future<OpResult> saveProfile(ProfileData data);
  Future<OpResult> deleteProfile(String id);
  Future<OpResult> setDefaultProfile(String id);
  Future<OpResult> saveUser(UserData data);
  Future<OpResult> setUserPassword(String id, String password);
  Future<OpResult> deleteUser(String id);
  Future<OpResult> enableDatabaseEncryption(String password);
  Future<OpResult> changeDatabasePassword({
    required String currentPassword,
    required String newPassword,
  });
  Future<OpResult> disableDatabaseEncryption(String password);
  Future<OpResult> generateSshKey({
    required String name,
    required String algorithm,
    String? passphrase,
    bool savePassphrase = false,
  });
  Future<OpResult> importSshKey({
    required String name,
    required String path,
    String? passphrase,
    bool savePassphrase = false,
  });
  Future<OpResult> unlockSshKey(
    String id,
    String passphrase, {
    required bool save,
  });
  Future<OpResult> clearSshKeyPassphrase(String id);
  Future<List<SystemSshKeyData>> listSystemSshKeys();
  Future<OpResult> renameSshKey(String id, String name);
  Future<OpResult> deleteSshKey(String id);
  Future<OpResult> exportSshKey({
    required String id,
    required String path,
    bool overwrite = false,
  });
  Future<OpResult> exportSshKeyToSystem({
    required String id,
    required String filename,
    bool overwrite = false,
  });
  Future<OpResult> saveCommand(CommandData data);
  Future<OpResult> deleteCommand(String id);
  Future<OpResult> connect(String connectionId);
  Future<OpResult> connectTemporary(ConnectionData data);
  Future<OpResult> resolveHostKeyPrompt(String id, bool accept);
  Future<OpResult> openLocalTerminal({String? shell, String? workingDir});
  Future<List<SessionInfo>> sessions();
  Future<void> focusSession(String id);
  Future<OpResult> reorderSession(String id, int index);
  Future<OpResult> closeSession(String id);
  Future<OpResult> duplicateSession(String id);
  Future<RuntimeDelta> tick({bool editorOnly = false});

  /// Async frame fetch so frame projection, copying and FFI serialization
  /// stay off the Flutter UI isolate.
  Future<TerminalFrame?> terminalFrameAsync(String id);

  /// Fetch PNG bytes for one image content id referenced by a frame.
  Future<Uint8List?> terminalImageAsync(String id, int imageId);
  Future<int> terminalFilesRevision(String id);
  void sendBytes(String id, Uint8List bytes);
  void sendText(String id, String text);
  Future<void> paste(String id, String text);
  Future<void> resize(String id, int rows, int cols);
  Future<void> setTerminalCellPixels(String id, int width, int height);
  int scroll(String id, int offset);
  Future<void> switchPort(String id, int port);
  Future<String> selectionText(
    String id,
    int startLine,
    int startCol,
    int endLine,
    int endCol, {
    bool rectangular = false,
  });
  Future<List<TextSearchMatchData>> terminalSearch(
    String id,
    String query,
    bool caseSensitive, {
    bool regex = false,
  });
  void sendMouse(
    String id,
    int button,
    int col,
    int row,
    bool release,
    bool motion,
    int pixelX,
    int pixelY,
  );
  void sendWheel(String id, int delta);
  Future<SessionFilesData?> terminalFiles(String id);
  Future<OpResult> terminalFilesEnter(String id, String name);
  Future<OpResult> terminalFilesUp(String id);
  Future<OpResult> terminalFilesNavigate(String id, String path);
  Future<OpResult> terminalFilesRename(
    String id,
    String oldName,
    String newName,
  );
  Future<OpResult> terminalFilesDelete(String id, List<String> names);
  Future<EntryInfoData?> terminalFilesInfo(String id, String name);
  Future<BigInt> terminalFilesDirSize(String id, String name);
  Future<FileDragData> terminalFilesPrepareDrag(String id, List<String> names);
  Future<FileDragChunkData> filesDragStreamRead(String streamId, int maxBytes);
  void filesDragStreamClose(String streamId);
  Future<OpResult> terminalFilesImportExternal(
    String id,
    String destDir,
    List<String> paths, {
    bool cut = false,
    String conflict = 'rename',
  });
  Future<OpResult> terminalFilesMoveCopy(
    String id,
    List<String> names,
    String destDir, {
    bool cut = false,
    String conflict = 'rename',
  });
  Future<OpResult> terminalFilesSetPermissions(
    String id,
    String name,
    int mode,
  );
  Future<OpResult> terminalFilesSetOwner(
    String id,
    String name,
    String owner,
    String group,
  );
  Future<OpResult> openFileManager({String? connectionId, String? initialPath});
  Future<FileManagerFrame?> filesFrame(String id);
  Future<int> filesRevision(String id);
  Future<TransferData?> filesTransfer(String id);
  Future<OpResult> filesNavigate(String id, String pane, String path);
  Future<OpResult> filesRefresh(String id);
  Future<FileOpenData> terminalFilesOpen(
    String id,
    String name, {
    bool withChooser = false,
  });
  Future<FileOpenStartData> beginTerminalFileOpen(
    String id,
    String name, {
    String openMode = 'default',
  });
  Future<FileOpenStartData> beginFilesOpen(
    String id,
    String pane,
    String name, {
    String openMode = 'default',
  });
  Future<FileOpenData> takeFileOpenResult(
    String jobId, {
    bool includeContent = true,
  });
  Future<OpResult> cancelFileOpen(String jobId);
  Future<EditorSnapshotData> editorSnapshot();
  Future<OpResult> muteTextEditMonitor(String sessionId, String editId);
  Future<List<String>> filesAutocomplete(String id, String pane, String input);
  Future<List<FileSearchResultData>> filesSearch(
    String id,
    String pane, {
    required String query,
    required bool regex,
    required bool caseSensitive,
    required bool showHidden,
    bool recursive = true,
  });
  Future<OpResult> filesSearchCancel(String id);
  Future<List<FileEntryData>> filesListChildren(
    String id,
    String pane,
    String path,
  );
  Future<List<DirectoryPreviewData>> filesPreviewChildren(
    String id,
    String pane,
    List<String> paths, {
    int limit = 4,
  });
  Future<List<String>> filesCheckConflicts(
    String id,
    String targetPane,
    String destDir,
    List<String> names,
  );
  Future<List<String>> filesCheckClipboardConflicts(
    String id,
    String targetPane,
    String destDir,
  );
  Future<FileDragData> filesPrepareDrag(
    String id,
    String pane,
    List<String> names,
  );
  Future<OpResult> filesImportExternal(
    String id,
    String pane,
    String destDir,
    List<String> paths, {
    bool cut = false,
    String conflict = 'rename',
  });
  Future<OpResult> filesSetOptions(
    String id,
    String pane, {
    required String sortKey,
    required bool sortAsc,
    required bool showHidden,
    required String filter,
  });
  Future<OpResult> filesCreateDir(String id, String pane, String name);
  Future<OpResult> filesRename(
    String id,
    String pane,
    String oldName,
    String newName,
  );
  Future<OpResult> filesDelete(String id, String pane, List<String> names);
  Future<OpResult> filesSetClipboard(
    String id,
    String pane,
    List<String> names,
    bool cut,
  );
  Future<OpResult> filesPaste(
    String id,
    String pane, {
    String conflict = 'rename',
  });
  Future<OpResult> filesPasteInto(
    String id,
    String sourcePane,
    List<String> names,
    String targetPane,
    String destDir,
    bool cut, {
    String conflict = 'rename',
  });
  Future<EntryInfoData?> filesInfo(String id, String pane, String name);
  Future<BigInt> filesDirSize(String id, String pane, String name);
  Future<OpResult> filesSetPermissions(
    String id,
    String pane,
    String name,
    int mode,
  );
  Future<OpResult> filesSetOwner(
    String id,
    String pane,
    String name,
    String owner,
    String group,
  );
  Future<FileOpenData> filesOpen(
    String id,
    String pane,
    String name, {
    bool withChooser = false,
  });
  Future<FileSaveResultData> filesSaveText(
    String id,
    String pane,
    String name, {
    required String content,
    required BigInt expectedSize,
    required String expectedModified,
    bool force = false,
  });
  Future<List<ExternalOpenData>> filesPollExternal(String id);
  Future<TextPageData> filesTextPage(String id, String editId, int pageIndex);
  Future<TextEditApplyResultData> filesTextApplyEdit(
    String id,
    String editId,
    int pageIndex,
    int start,
    int end,
    String replacement, {
    BigInt? expectedRevision,
  });
  Future<TextEditApplyResultData> filesTextApplyEdits(
    String id,
    String editId,
    int pageIndex,
    List<TextEditOperationData> edits, {
    BigInt? expectedRevision,
  });
  Future<List<TextHighlightSpanData>> filesTextSearchHighlights(
    String id,
    String editId,
    int pageIndex,
    String query, {
    required bool caseSensitive,
    required bool wholeWord,
    required bool useRegex,
    required int rangeStart,
    required int rangeEnd,
    int limit = 4000,
  });
  Future<FileOpenData> filesTextReload(String id, String editId);
  Future<FileSaveResultData> filesTextSave(
    String id,
    String editId, {
    required BigInt expectedSize,
    required String expectedModified,
    bool force = false,
  });
  Future<TextSearchResultData> filesTextSearch(
    String id,
    String editId, {
    required String query,
    required bool caseSensitive,
    bool wholeWord = false,
    bool useRegex = false,
    required bool allPages,
    required int pageIndex,
    int offset = 0,
    int limit = 100,
  });
  Future<TextHighlightData> filesTextHighlight(
    String id,
    String editId,
    int pageIndex,
    int rangeStart,
    int rangeEnd,
  );

  /// Per-page newline counts used for global line numbering across pages.
  Future<List<int>> filesTextLayout(String id, String editId);
  Future<OpResult> filesTextClose(String id, String editId);
  Future<FileSaveResultData> filesCommitExternal(
    String id,
    String openId, {
    bool force = false,
  });
  Future<OpResult> filesTransferCancel(String id);
  Future<OpResult> filesTransferClear(String id);
  Future<OpResult> filesTransferRetry(String id);
  Future<MonitorData> monitor(String id);
  Future<int> monitorRevision(String id);
  Future<List<SerialPortData>> serialPorts();
  Future<List<String>> scanBle();
  Future<void> logMessage({
    required String level,
    required String target,
    required String message,
  });
}

/// Validates that a page revision is present and positive before it crosses
/// any bridge boundary. Zero is never a valid page revision.
BigInt requireExpectedRevision(BigInt? revision) {
  if (revision == null || revision <= BigInt.zero) {
    throw ArgumentError.value(
      revision,
      'expectedRevision',
      'must be a positive page revision',
    );
  }
  return revision;
}
