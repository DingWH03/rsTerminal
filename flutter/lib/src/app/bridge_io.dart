import 'dart:async';

import 'package:flutter/services.dart';

import '../rust/api/engine.dart';
import '../rust/api/types.dart';
import 'bridge_contract.dart';
import 'editor_ipc.dart';
import 'platform_info.dart';
import 'platform_services.dart';

/// Thin Dart facade over the generated flutter_rust_bridge API.
///
/// Keeping every generated name in one file makes it cheap to regenerate
/// bindings without touching the UI layer.
class Bridge extends BridgeContract {
  Bridge([Engine? this.engine]) : _remote = null;

  Bridge.remote(RemoteEditorClient remote) : engine = null, _remote = remote;

  /// Native engine for the main app/mobile; null for the remote editor client.
  final dynamic engine;
  final RemoteEditorClient? _remote;

  @override
  bool get isRemote => _remote != null;
  @override
  RemoteEditorClient? get remoteClient => _remote;

  /// Invoked after user input is forwarded so the runtime can poll promptly
  /// instead of waiting for the idle backoff interval.
  @override
  void Function()? onUserInput;

  Stream<void>? _runtimeWakeEvents;

  @override
  Stream<void>? get runtimeWakeEvents {
    final current = engine;
    if (current == null) return null;
    return _runtimeWakeEvents ??=
        (current.runtimeWakeStream() as Stream<dynamic>).map<void>((_) {});
  }

  /// Web-only cookie exchange hook; native bridges need no authentication step.
  @override
  Future<void> authenticate() async {}

  @override
  Future<BootstrapData> bootstrap() async => engine.bootstrap();

  @override
  Future<String?> diagnosticsLogPath() async {
    final remote = _remote;
    if (remote != null) return remote.diagnosticsLogPath();
    return engine.diagnosticsLogPath();
  }

  @override
  Future<String?> diagnosticsLogTail({
    int maxLines = 160,
    int maxBytes = 16384,
  }) async {
    final remote = _remote;
    if (remote != null) {
      return remote.diagnosticsLogTail(maxLines: maxLines, maxBytes: maxBytes);
    }
    return engine.diagnosticsLogTail(maxLines: maxLines, maxBytes: maxBytes);
  }

  // ── preferences / catalogue ──
  @override
  Future<MemoryDiagnosticsData> memoryDiagnostics() async {
    if (_remote != null) {
      throw UnsupportedError(
        'Memory diagnostics are only available in the main window',
      );
    }
    return engine.memoryDiagnosticsAsync();
  }

  @override
  Future<OpResult> savePrefs(PrefsData prefs) async {
    final remote = _remote;
    if (remote != null) return remote.savePrefs(prefs);
    return engine.savePrefs(prefs: prefs);
  }

  @override
  Future<OpResult> saveConnection(ConnectionData data) async =>
      engine.saveConnection(data: data);
  @override
  Future<OpResult> importSshConfig() async => engine.importSshConfig();
  @override
  Future<OpResult> openExternalUrl(String url) async {
    if (appIsAndroid) {
      try {
        await NativePlatform.instance.openExternalUrl(url);
        return const OpResult(ok: true);
      } on PlatformException catch (e) {
        return OpResult(ok: false, message: e.message ?? 'Could not open link');
      } catch (e) {
        return OpResult(ok: false, message: e.toString());
      }
    }
    return engine.openExternalUrl(url: url);
  }

  @override
  Future<ImportedThemeData> readTerminalTheme(String path) async =>
      engine.readTerminalTheme(path: path);
  @override
  Future<OpResult> importTerminalFont(String path) async =>
      engine.importTerminalFont(path: path);
  @override
  Future<OpResult> setConnectionPassword(String id, String password) async =>
      engine.setConnectionPassword(id: id, password: password);
  @override
  Future<OpResult> deleteConnection(String id) async =>
      engine.deleteConnection(id: id);
  @override
  Future<OpResult> toggleConnectionFavorite(String id) async =>
      engine.toggleConnectionFavorite(id: id);
  @override
  Future<OpResult> saveProfile(ProfileData data) async =>
      engine.saveProfile(data: data);
  @override
  Future<OpResult> deleteProfile(String id) async =>
      engine.deleteProfile(id: id);
  @override
  Future<OpResult> setDefaultProfile(String id) async =>
      engine.setDefaultProfile(id: id);
  @override
  Future<OpResult> saveUser(UserData data) async => engine.saveUser(data: data);
  @override
  Future<OpResult> setUserPassword(String id, String password) async =>
      engine.setUserPassword(id: id, password: password);
  @override
  Future<OpResult> deleteUser(String id) async => engine.deleteUser(id: id);

  // ── database encryption ──
  @override
  Future<OpResult> enableDatabaseEncryption(String password) async =>
      engine.enableDatabaseEncryption(password: password);
  @override
  Future<OpResult> changeDatabasePassword({
    required String currentPassword,
    required String newPassword,
  }) async => engine.changeDatabasePassword(
    currentPassword: currentPassword,
    newPassword: newPassword,
  );
  @override
  Future<OpResult> disableDatabaseEncryption(String password) async =>
      engine.disableDatabaseEncryption(password: password);

  // ── SSH keys ──
  @override
  Future<OpResult> generateSshKey({
    required String name,
    required String algorithm,
    String? passphrase,
    bool savePassphrase = false,
  }) async => engine.generateSshKey(
    name: name,
    algorithm: algorithm,
    passphrase: passphrase,
    savePassphrase: savePassphrase,
  );
  @override
  Future<OpResult> importSshKey({
    required String name,
    required String path,
    String? passphrase,
    bool savePassphrase = false,
  }) async => engine.importSshKey(
    name: name,
    path: path,
    passphrase: passphrase,
    savePassphrase: savePassphrase,
  );
  @override
  Future<OpResult> unlockSshKey(
    String id,
    String passphrase, {
    required bool save,
  }) async => engine.unlockSshKey(id: id, passphrase: passphrase, save: save);
  @override
  Future<OpResult> clearSshKeyPassphrase(String id) async =>
      engine.clearSshKeyPassphrase(id: id);
  @override
  Future<List<SystemSshKeyData>> listSystemSshKeys() async =>
      engine.listSystemSshKeys();
  @override
  Future<OpResult> renameSshKey(String id, String name) async =>
      engine.renameSshKey(id: id, name: name);
  @override
  Future<OpResult> deleteSshKey(String id) async => engine.deleteSshKey(id: id);
  @override
  Future<OpResult> exportSshKey({
    required String id,
    required String path,
    bool overwrite = false,
  }) async => engine.exportSshKey(id: id, path: path, overwrite: overwrite);
  @override
  Future<OpResult> exportSshKeyToSystem({
    required String id,
    required String filename,
    bool overwrite = false,
  }) async => engine.exportSshKeyToSystem(
    id: id,
    filename: filename,
    overwrite: overwrite,
  );

  @override
  Future<OpResult> saveCommand(CommandData data) async =>
      engine.saveCommand(data: data);
  @override
  Future<OpResult> deleteCommand(String id) async =>
      engine.deleteCommand(id: id);

  // ── sessions ──
  @override
  Future<OpResult> connect(String connectionId) async =>
      engine.connectOffload(connectionId: connectionId);
  @override
  Future<OpResult> connectTemporary(ConnectionData data) async =>
      engine.connectTemporaryOffload(data: data);
  @override
  Future<OpResult> resolveHostKeyPrompt(String id, bool accept) async =>
      engine.resolveHostKeyPrompt(id: id, accept: accept);
  @override
  Future<OpResult> openLocalTerminal({
    String? shell,
    String? workingDir,
  }) async =>
      engine.openLocalTerminalOffload(shell: shell, workingDir: workingDir);
  @override
  Future<List<SessionInfo>> sessions() async => engine.sessions();
  @override
  Future<void> focusSession(String id) async => engine.focusSession(id: id);
  @override
  Future<OpResult> reorderSession(String id, int index) async =>
      engine.reorderSession(id: id, index: index);
  @override
  Future<OpResult> closeSession(String id) async =>
      engine.closeSessionOffload(id: id);
  @override
  Future<OpResult> duplicateSession(String id) async =>
      engine.duplicateSessionOffload(id: id);
  @override
  Future<RuntimeDelta> tick({bool editorOnly = false}) async =>
      engine.tickOffload();

  // ── terminal ──
  @override
  Future<TerminalFrame?> terminalFrameAsync(String id) =>
      engine.terminalFrameAsync(id: id);
  @override
  Future<Uint8List?> terminalImageAsync(String id, int imageId) async {
    final data = await engine.terminalImageAsync(id: id, imageId: imageId);
    if (data == null) return null;
    if (data is Uint8List) return data;
    return Uint8List.fromList((data as List).cast<int>());
  }

  @override
  Future<int> terminalFilesRevision(String id) async =>
      (await engine.terminalFilesRevision(id: id)).toInt();
  @override
  void sendBytes(String id, Uint8List bytes) {
    engine.sendBytes(id: id, bytes: bytes);
    onUserInput?.call();
  }

  @override
  void sendText(String id, String text) {
    engine.sendText(id: id, text: text);
    onUserInput?.call();
  }

  @override
  Future<void> paste(String id, String text) async {
    await engine.paste(id: id, text: text);
    onUserInput?.call();
  }

  @override
  Future<void> resize(String id, int rows, int cols) async {
    await engine.resize(id: id, rows: rows, cols: cols);
    onUserInput?.call();
  }

  @override
  Future<void> setTerminalCellPixels(String id, int width, int height) async {
    engine.setTerminalCellPixels(id: id, width: width, height: height);
  }

  @override
  int scroll(String id, int offset) => engine.scroll(id: id, offset: offset);
  @override
  Future<void> switchPort(String id, int port) async =>
      engine.switchPort(id: id, port: port);
  @override
  Future<String> selectionText(
    String id,
    int startLine,
    int startCol,
    int endLine,
    int endCol, {
    bool rectangular = false,
  }) async => engine.selectionText(
    id: id,
    startLine: startLine,
    startCol: startCol,
    endLine: endLine,
    endCol: endCol,
    rectangular: rectangular,
  );
  @override
  Future<List<TextSearchMatchData>> terminalSearch(
    String id,
    String query,
    bool caseSensitive, {
    bool regex = false,
  }) async => engine.terminalSearchOffload(
    id: id,
    query: query,
    caseSensitive: caseSensitive,
    regex: regex,
  );
  @override
  void sendMouse(
    String id,
    int button,
    int col,
    int row,
    bool release,
    bool motion,
    int pixelX,
    int pixelY,
  ) {
    engine.sendMouse(
      id: id,
      button: button,
      col: col,
      row: row,
      release: release,
      motion: motion,
      pixelX: pixelX,
      pixelY: pixelY,
    );
    onUserInput?.call();
  }

  @override
  void sendWheel(String id, int delta) {
    engine.sendWheel(id: id, delta: delta);
    onUserInput?.call();
  }

  // ── sidebar files ──
  @override
  Future<SessionFilesData?> terminalFiles(String id) async =>
      engine.terminalFiles(id: id);
  @override
  Future<OpResult> terminalFilesEnter(String id, String name) async =>
      engine.terminalFilesEnter(id: id, name: name);
  @override
  Future<OpResult> terminalFilesUp(String id) async =>
      engine.terminalFilesUp(id: id);
  @override
  Future<OpResult> terminalFilesNavigate(String id, String path) async =>
      engine.terminalFilesNavigateOffload(id: id, path: path);
  @override
  Future<OpResult> terminalFilesRename(
    String id,
    String oldName,
    String newName,
  ) async => engine.terminalFilesRenameOffload(
    id: id,
    oldName: oldName,
    newName: newName,
  );
  @override
  Future<OpResult> terminalFilesDelete(String id, List<String> names) async =>
      engine.terminalFilesDeleteOffload(id: id, names: names);
  @override
  Future<EntryInfoData?> terminalFilesInfo(String id, String name) async =>
      engine.terminalFilesInfoOffload(id: id, name: name);
  @override
  Future<BigInt> terminalFilesDirSize(String id, String name) async =>
      engine.terminalFilesDirSizeOffload(id: id, name: name);
  @override
  Future<FileDragData> terminalFilesPrepareDrag(
    String id,
    List<String> names,
  ) async => engine.terminalFilesPrepareDragOffload(id: id, names: names);
  @override
  Future<FileDragChunkData> filesDragStreamRead(
    String streamId,
    int maxBytes,
  ) async =>
      engine.filesDragStreamReadOffload(streamId: streamId, maxBytes: maxBytes);
  @override
  void filesDragStreamClose(String streamId) =>
      unawaited(engine.filesDragStreamClose(streamId: streamId));
  @override
  Future<OpResult> terminalFilesImportExternal(
    String id,
    String destDir,
    List<String> paths, {
    bool cut = false,
    String conflict = 'rename',
  }) async => engine.terminalFilesImportExternalOffload(
    id: id,
    destDir: destDir,
    paths: paths,
    cut: cut,
    conflict: conflict,
  );
  @override
  Future<OpResult> terminalFilesMoveCopy(
    String id,
    List<String> names,
    String destDir, {
    bool cut = false,
    String conflict = 'rename',
  }) async => engine.terminalFilesMoveCopyOffload(
    id: id,
    names: names,
    destDir: destDir,
    cut: cut,
    conflict: conflict,
  );
  @override
  Future<OpResult> terminalFilesSetPermissions(
    String id,
    String name,
    int mode,
  ) async =>
      engine.terminalFilesSetPermissionsOffload(id: id, name: name, mode: mode);
  @override
  Future<OpResult> terminalFilesSetOwner(
    String id,
    String name,
    String owner,
    String group,
  ) async => engine.terminalFilesSetOwnerOffload(
    id: id,
    name: name,
    owner: owner,
    group: group,
  );

  // ── file manager ──
  @override
  Future<OpResult> openFileManager({
    String? connectionId,
    String? initialPath,
  }) async => engine.openFileManagerOffload(
    connectionId: connectionId,
    initialPath: initialPath,
  );
  @override
  Future<FileManagerFrame?> filesFrame(String id) async =>
      engine.filesFrame(id: id);
  @override
  Future<int> filesRevision(String id) async =>
      (await engine.filesRevision(id: id)).toInt();
  @override
  Future<TransferData?> filesTransfer(String id) async {
    if (_remote != null) return null;
    return engine.filesTransfer(id: id);
  }
  @override
  Future<OpResult> filesNavigate(String id, String pane, String path) async =>
      engine.filesNavigateOffload(id: id, pane: pane, path: path);
  @override
  Future<OpResult> filesRefresh(String id) async => engine.filesRefresh(id: id);
  @override
  Future<FileOpenData> terminalFilesOpen(
    String id,
    String name, {
    bool withChooser = false,
  }) async => engine.terminalFilesOpenOffload(
    id: id,
    name: name,
    withChooser: withChooser,
  );
  @override
  Future<FileOpenStartData> beginTerminalFileOpen(
    String id,
    String name, {
    String openMode = 'default',
  }) async =>
      engine.beginTerminalFileOpen(id: id, name: name, openMode: openMode);
  @override
  Future<FileOpenStartData> beginFilesOpen(
    String id,
    String pane,
    String name, {
    String openMode = 'default',
  }) async =>
      engine.beginFilesOpen(id: id, pane: pane, name: name, openMode: openMode);
  @override
  Future<FileOpenData> takeFileOpenResult(
    String jobId, {
    bool includeContent = true,
  }) async =>
      engine.takeFileOpenResult(jobId: jobId, includeContent: includeContent);
  @override
  Future<OpResult> cancelFileOpen(String jobId) async =>
      engine.cancelFileOpenOffload(jobId: jobId);
  @override
  Future<EditorSnapshotData> editorSnapshot() async {
    final remote = _remote;
    return remote != null ? remote.snapshot() : engine.editorSnapshot();
  }

  @override
  Future<OpResult> muteTextEditMonitor(String sessionId, String editId) async {
    final remote = _remote;
    if (remote != null) return remote.muteMonitor(sessionId, editId);
    return engine.muteTextEditMonitor(sessionId: sessionId, editId: editId);
  }

  @override
  Future<List<String>> filesAutocomplete(
    String id,
    String pane,
    String input,
  ) async => engine.filesAutocompleteOffload(id: id, pane: pane, input: input);
  @override
  Future<List<FileSearchResultData>> filesSearch(
    String id,
    String pane, {
    required String query,
    required bool regex,
    required bool caseSensitive,
    required bool showHidden,
    bool recursive = true,
  }) async => engine.filesSearchOffload(
    id: id,
    pane: pane,
    query: query,
    regex: regex,
    caseSensitive: caseSensitive,
    showHidden: showHidden,
    recursive: recursive,
  );
  @override
  Future<OpResult> filesSearchCancel(String id) async =>
      engine.filesSearchCancel(id: id);
  @override
  Future<List<FileEntryData>> filesListChildren(
    String id,
    String pane,
    String path,
  ) async => engine.filesListChildrenOffload(id: id, pane: pane, path: path);
  @override
  Future<List<DirectoryPreviewData>> filesPreviewChildren(
    String id,
    String pane,
    List<String> paths, {
    int limit = 4,
  }) async => engine.filesPreviewChildrenOffload(
    id: id,
    pane: pane,
    paths: paths,
    limit: limit,
  );
  @override
  Future<List<String>> filesCheckConflicts(
    String id,
    String targetPane,
    String destDir,
    List<String> names,
  ) async => engine.filesCheckConflictsOffload(
    id: id,
    targetPane: targetPane,
    destDir: destDir,
    names: names,
  );
  @override
  Future<List<String>> filesCheckClipboardConflicts(
    String id,
    String targetPane,
    String destDir,
  ) async => engine.filesCheckClipboardConflictsOffload(
    id: id,
    targetPane: targetPane,
    destDir: destDir,
  );
  @override
  Future<FileDragData> filesPrepareDrag(
    String id,
    String pane,
    List<String> names,
  ) async => engine.filesPrepareDragOffload(id: id, pane: pane, names: names);
  @override
  @override
  Future<OpResult> filesImportExternal(
    String id,
    String pane,
    String destDir,
    List<String> paths, {
    bool cut = false,
    String conflict = 'rename',
  }) async => engine.filesImportExternal(
    id: id,
    pane: pane,
    destDir: destDir,
    paths: paths,
    cut: cut,
    conflict: conflict,
  );
  @override
  Future<OpResult> filesSetOptions(
    String id,
    String pane, {
    required String sortKey,
    required bool sortAsc,
    required bool showHidden,
    required String filter,
  }) async => engine.filesSetOptions(
    id: id,
    pane: pane,
    sortKey: sortKey,
    sortAsc: sortAsc,
    showHidden: showHidden,
    filter: filter,
  );
  @override
  Future<OpResult> filesCreateDir(String id, String pane, String name) async =>
      engine.filesCreateDirOffload(id: id, pane: pane, name: name);
  @override
  Future<OpResult> filesRename(
    String id,
    String pane,
    String oldName,
    String newName,
  ) async => engine.filesRenameOffload(
    id: id,
    pane: pane,
    oldName: oldName,
    newName: newName,
  );
  @override
  Future<OpResult> filesDelete(
    String id,
    String pane,
    List<String> names,
  ) async => engine.filesDeleteOffload(id: id, pane: pane, names: names);
  @override
  Future<OpResult> filesSetClipboard(
    String id,
    String pane,
    List<String> names,
    bool cut,
  ) async =>
      engine.filesSetClipboard(id: id, pane: pane, names: names, cut: cut);
  @override
  Future<OpResult> filesPaste(
    String id,
    String pane, {
    String conflict = 'rename',
  }) async => engine.filesPaste(id: id, pane: pane, conflict: conflict);
  @override
  Future<OpResult> filesPasteInto(
    String id,
    String sourcePane,
    List<String> names,
    String targetPane,
    String destDir,
    bool cut, {
    String conflict = 'rename',
  }) async => engine.filesPasteInto(
    id: id,
    sourcePane: sourcePane,
    names: names,
    targetPane: targetPane,
    destDir: destDir,
    cut: cut,
    conflict: conflict,
  );
  @override
  Future<EntryInfoData?> filesInfo(String id, String pane, String name) async =>
      engine.filesInfoOffload(id: id, pane: pane, name: name);
  @override
  Future<BigInt> filesDirSize(String id, String pane, String name) async =>
      engine.filesDirSizeOffload(id: id, pane: pane, name: name);
  @override
  Future<OpResult> filesSetPermissions(
    String id,
    String pane,
    String name,
    int mode,
  ) async => engine.filesSetPermissionsOffload(
    id: id,
    pane: pane,
    name: name,
    mode: mode,
  );
  @override
  Future<OpResult> filesSetOwner(
    String id,
    String pane,
    String name,
    String owner,
    String group,
  ) async => engine.filesSetOwnerOffload(
    id: id,
    pane: pane,
    name: name,
    owner: owner,
    group: group,
  );
  @override
  Future<FileOpenData> filesOpen(
    String id,
    String pane,
    String name, {
    bool withChooser = false,
  }) async => engine.filesOpenOffload(
    id: id,
    pane: pane,
    name: name,
    withChooser: withChooser,
  );
  @override
  Future<FileSaveResultData> filesSaveText(
    String id,
    String pane,
    String name, {
    required String content,
    required BigInt expectedSize,
    required String expectedModified,
    bool force = false,
  }) async => engine.filesSaveTextOffload(
    id: id,
    pane: pane,
    name: name,
    content: content,
    expectedSize: expectedSize,
    expectedModified: expectedModified,
    force: force,
  );
  @override
  Future<List<ExternalOpenData>> filesPollExternal(String id) async =>
      engine.filesPollExternalOffload(id: id);
  @override
  Future<TextPageData> filesTextPage(
    String id,
    String editId,
    int pageIndex,
  ) async {
    final remote = _remote;
    if (remote != null) return remote.page(id, editId, pageIndex);
    return engine.filesTextPage(id: id, editId: editId, pageIndex: pageIndex);
  }

  @override
  Future<TextEditApplyResultData> filesTextApplyEdit(
    String id,
    String editId,
    int pageIndex,
    int start,
    int end,
    String replacement, {
    BigInt? expectedRevision,
  }) async {
    final expected = requireExpectedRevision(expectedRevision);
    final remote = _remote;
    if (remote != null) {
      return remote.applyEdit(
        id,
        editId,
        pageIndex,
        start,
        end,
        replacement,
        expectedRevision: expected,
      );
    }
    return engine.filesTextApplyEdit(
      id: id,
      editId: editId,
      pageIndex: pageIndex,
      start: start,
      end: end,
      replacement: replacement,
      expectedRevision: expected,
    );
  }

  @override
  Future<TextEditApplyResultData> filesTextApplyEdits(
    String id,
    String editId,
    int pageIndex,
    List<TextEditOperationData> edits, {
    BigInt? expectedRevision,
  }) async {
    final expected = requireExpectedRevision(expectedRevision);
    final remote = _remote;
    if (remote != null) {
      return remote.applyEdits(
        id,
        editId,
        pageIndex,
        edits,
        expectedRevision: expected,
      );
    }
    return engine.filesTextApplyEdits(
      id: id,
      editId: editId,
      pageIndex: pageIndex,
      edits: edits,
      expectedRevision: expected,
    );
  }

  @override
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
  }) async {
    final remote = _remote;
    if (remote != null) {
      return remote.searchHighlights(
        id,
        editId,
        pageIndex,
        query,
        caseSensitive: caseSensitive,
        wholeWord: wholeWord,
        useRegex: useRegex,
        rangeStart: rangeStart,
        rangeEnd: rangeEnd,
        limit: limit,
      );
    }
    return engine.filesTextSearchHighlights(
      id: id,
      editId: editId,
      pageIndex: pageIndex,
      query: query,
      caseSensitive: caseSensitive,
      wholeWord: wholeWord,
      useRegex: useRegex,
      rangeStart: rangeStart,
      rangeEnd: rangeEnd,
      limit: limit,
    );
  }

  @override
  Future<FileOpenData> filesTextReload(String id, String editId) async {
    final remote = _remote;
    if (remote != null) return remote.reload(id, editId);
    return engine.filesTextReloadOffload(id: id, editId: editId);
  }

  @override
  Future<FileSaveResultData> filesTextSave(
    String id,
    String editId, {
    required BigInt expectedSize,
    required String expectedModified,
    bool force = false,
  }) async {
    final remote = _remote;
    if (remote != null) {
      return remote.save(
        id,
        editId,
        expectedSize: expectedSize,
        expectedModified: expectedModified,
        force: force,
      );
    }
    return engine.filesTextSaveOffload(
      id: id,
      editId: editId,
      expectedSize: expectedSize,
      expectedModified: expectedModified,
      force: force,
    );
  }

  @override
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
  }) async {
    final remote = _remote;
    if (remote != null) {
      return remote.search(
        id,
        editId,
        query: query,
        caseSensitive: caseSensitive,
        wholeWord: wholeWord,
        useRegex: useRegex,
        allPages: allPages,
        pageIndex: pageIndex,
        offset: offset,
        limit: limit,
      );
    }
    return engine.filesTextSearch(
      id: id,
      editId: editId,
      query: query,
      caseSensitive: caseSensitive,
      wholeWord: wholeWord,
      useRegex: useRegex,
      allPages: allPages,
      pageIndex: pageIndex,
      offset: offset,
      limit: limit,
    );
  }

  @override
  Future<TextHighlightData> filesTextHighlight(
    String id,
    String editId,
    int pageIndex,
    int rangeStart,
    int rangeEnd,
  ) async {
    final remote = _remote;
    if (remote != null) {
      return remote.highlight(
        id,
        editId,
        pageIndex: pageIndex,
        rangeStart: rangeStart,
        rangeEnd: rangeEnd,
      );
    }
    return engine.filesTextHighlight(
      id: id,
      editId: editId,
      pageIndex: pageIndex,
      rangeStart: rangeStart,
      rangeEnd: rangeEnd,
    );
  }

  @override
  Future<List<int>> filesTextLayout(String id, String editId) async {
    final remote = _remote;
    if (remote != null) return remote.layout(id, editId);
    return engine.filesTextLayout(id: id, editId: editId);
  }

  @override
  Future<OpResult> filesTextClose(String id, String editId) async {
    final remote = _remote;
    if (remote != null) {
      await remote.close(id, editId);
      return const OpResult(ok: true, message: null, id: null);
    }
    return engine.filesTextClose(id: id, editId: editId);
  }

  @override
  Future<FileSaveResultData> filesCommitExternal(
    String id,
    String openId, {
    bool force = false,
  }) async =>
      engine.filesCommitExternalOffload(id: id, openId: openId, force: force);
  @override
  Future<OpResult> filesTransferCancel(String id) async =>
      engine.filesTransferCancel(id: id);
  @override
  Future<OpResult> filesTransferClear(String id) async =>
      engine.filesTransferClear(id: id);
  @override
  Future<OpResult> filesTransferRetry(String id) async =>
      engine.filesTransferRetry(id: id);

  // ── monitor / devices ──
  @override
  Future<MonitorData> monitor(String id) async => engine.monitor(id: id);
  @override
  Future<int> monitorRevision(String id) async =>
      (await engine.monitorRevision(id: id)).toInt();
  @override
  Future<List<SerialPortData>> serialPorts() async =>
      engine.serialPortsOffload();
  @override
  Future<List<String>> scanBle() async => engine.scanBleOffload();

  @override
  Future<void> logMessage({
    required String level,
    required String target,
    required String message,
  }) async {
    final remote = _remote;
    if (remote != null) return;
    await engine.logMessage(level: level, target: target, message: message);
  }
}
