import 'dart:typed_data';

import '../rust/api/engine.dart';
import '../rust/api/types.dart';
import 'editor_ipc.dart';

/// Thin Dart facade over the generated flutter_rust_bridge API.
///
/// Keeping every generated name in one file makes it cheap to regenerate
/// bindings without touching the UI layer.
class Bridge {
  Bridge([Engine? this.engine]) : _remote = null;

  Bridge.remote(RemoteEditorClient remote) : engine = null, _remote = remote;

  /// Native engine for the main app/mobile; null for the remote editor client.
  final dynamic engine;
  final RemoteEditorClient? _remote;

  bool get isRemote => _remote != null;
  RemoteEditorClient? get remoteClient => _remote;

  /// Invoked after user input is forwarded so the runtime can poll promptly
  /// instead of waiting for the idle backoff interval.
  void Function()? onUserInput;

  /// Web-only cookie exchange hook; native bridges need no authentication step.
  Future<void> authenticate() async {}

  Future<BootstrapData> bootstrap() async => engine.bootstrap();

  // ── preferences / catalogue ──
  Future<OpResult> savePrefs(PrefsData prefs) async {
    final remote = _remote;
    if (remote != null) return remote.savePrefs(prefs);
    return engine.savePrefs(prefs: prefs);
  }

  Future<OpResult> saveConnection(ConnectionData data) async =>
      engine.saveConnection(data: data);
  Future<OpResult> setConnectionPassword(String id, String password) async =>
      engine.setConnectionPassword(id: id, password: password);
  Future<OpResult> deleteConnection(String id) async =>
      engine.deleteConnection(id: id);
  Future<OpResult> toggleConnectionFavorite(String id) async =>
      engine.toggleConnectionFavorite(id: id);
  Future<OpResult> saveProfile(ProfileData data) async =>
      engine.saveProfile(data: data);
  Future<OpResult> deleteProfile(String id) async =>
      engine.deleteProfile(id: id);
  Future<OpResult> setDefaultProfile(String id) async =>
      engine.setDefaultProfile(id: id);
  Future<OpResult> saveUser(UserData data) async => engine.saveUser(data: data);
  Future<OpResult> setUserPassword(String id, String password) async =>
      engine.setUserPassword(id: id, password: password);
  Future<OpResult> deleteUser(String id) async => engine.deleteUser(id: id);

  // ── database encryption ──
  Future<OpResult> enableDatabaseEncryption(String password) async =>
      engine.enableDatabaseEncryption(password: password);
  Future<OpResult> changeDatabasePassword({
    required String currentPassword,
    required String newPassword,
  }) async => engine.changeDatabasePassword(
    currentPassword: currentPassword,
    newPassword: newPassword,
  );
  Future<OpResult> disableDatabaseEncryption(String password) async =>
      engine.disableDatabaseEncryption(password: password);

  // ── SSH keys ──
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
  Future<OpResult> unlockSshKey(
    String id,
    String passphrase, {
    required bool save,
  }) async => engine.unlockSshKey(id: id, passphrase: passphrase, save: save);
  Future<OpResult> clearSshKeyPassphrase(String id) async =>
      engine.clearSshKeyPassphrase(id: id);
  Future<List<SystemSshKeyData>> listSystemSshKeys() async =>
      engine.listSystemSshKeys();
  Future<OpResult> renameSshKey(String id, String name) async =>
      engine.renameSshKey(id: id, name: name);
  Future<OpResult> deleteSshKey(String id) async => engine.deleteSshKey(id: id);
  Future<OpResult> exportSshKey({
    required String id,
    required String path,
    bool overwrite = false,
  }) async => engine.exportSshKey(id: id, path: path, overwrite: overwrite);
  Future<OpResult> exportSshKeyToSystem({
    required String id,
    required String filename,
    bool overwrite = false,
  }) async => engine.exportSshKeyToSystem(
    id: id,
    filename: filename,
    overwrite: overwrite,
  );

  Future<OpResult> saveCommand(CommandData data) async =>
      engine.saveCommand(data: data);
  Future<OpResult> deleteCommand(String id) async =>
      engine.deleteCommand(id: id);

  // ── sessions ──
  Future<OpResult> connect(String connectionId) async =>
      engine.connect(connectionId: connectionId);
  Future<OpResult> connectTemporary(ConnectionData data) async =>
      engine.connectTemporary(data: data);
  Future<OpResult> resolveHostKeyPrompt(String id, bool accept) async =>
      engine.resolveHostKeyPrompt(id: id, accept: accept);
  Future<OpResult> openLocalTerminal({
    String? shell,
    String? workingDir,
  }) async => engine.openLocalTerminal(shell: shell, workingDir: workingDir);
  Future<List<SessionInfo>> sessions() async => engine.sessions();
  Future<void> focusSession(String id) async => engine.focusSession(id: id);
  Future<OpResult> closeSession(String id) async => engine.closeSession(id: id);
  Future<OpResult> duplicateSession(String id) async =>
      engine.duplicateSession(id: id);
  Future<RuntimeDelta> tick({bool editorOnly = false}) async => engine.tick();

  // ── terminal ──
  TerminalFrame? terminalFrame(String id) => engine.terminalFrame(id: id);
  int terminalFilesRevision(String id) =>
      engine.terminalFilesRevision(id: id).toInt();
  void sendBytes(String id, Uint8List bytes) {
    engine.sendBytes(id: id, bytes: bytes);
    onUserInput?.call();
  }

  void sendText(String id, String text) {
    engine.sendText(id: id, text: text);
    onUserInput?.call();
  }

  void paste(String id, String text) {
    engine.paste(id: id, text: text);
    onUserInput?.call();
  }

  void resize(String id, int rows, int cols) {
    engine.resize(id: id, rows: rows, cols: cols);
    onUserInput?.call();
  }

  int scroll(String id, int offset) => engine.scroll(id: id, offset: offset);
  void switchPort(String id, int port) => engine.switchPort(id: id, port: port);
  String selectionText(
    String id,
    int startLine,
    int startCol,
    int endLine,
    int endCol,
  ) => engine.selectionText(
    id: id,
    startLine: startLine,
    startCol: startCol,
    endLine: endLine,
    endCol: endCol,
  );
  void sendMouse(
    String id,
    int button,
    int col,
    int row,
    bool release,
    bool motion,
  ) {
    engine.sendMouse(
      id: id,
      button: button,
      col: col,
      row: row,
      release: release,
      motion: motion,
    );
    onUserInput?.call();
  }

  void sendWheel(String id, int delta) {
    engine.sendWheel(id: id, delta: delta);
    onUserInput?.call();
  }

  // ── sidebar files ──
  SessionFilesData? terminalFiles(String id) => engine.terminalFiles(id: id);
  Future<OpResult> terminalFilesEnter(String id, String name) async =>
      engine.terminalFilesEnter(id: id, name: name);
  Future<OpResult> terminalFilesUp(String id) async =>
      engine.terminalFilesUp(id: id);
  Future<EntryInfoData?> terminalFilesInfo(String id, String name) async =>
      engine.terminalFilesInfo(id: id, name: name);
  Future<BigInt> terminalFilesDirSize(String id, String name) async =>
      engine.terminalFilesDirSize(id: id, name: name);
  Future<FileDragData> terminalFilesPrepareDrag(
    String id,
    List<String> names,
  ) async => engine.terminalFilesPrepareDrag(id: id, names: names);
  Future<OpResult> terminalFilesImportExternal(
    String id,
    String destDir,
    List<String> paths, {
    bool cut = false,
    String conflict = 'rename',
  }) async => engine.terminalFilesImportExternal(
    id: id,
    destDir: destDir,
    paths: paths,
    cut: cut,
    conflict: conflict,
  );
  Future<OpResult> terminalFilesMoveCopy(
    String id,
    List<String> names,
    String destDir, {
    bool cut = false,
    String conflict = 'rename',
  }) async => engine.terminalFilesMoveCopy(
    id: id,
    names: names,
    destDir: destDir,
    cut: cut,
    conflict: conflict,
  );
  Future<OpResult> terminalFilesSetPermissions(
    String id,
    String name,
    int mode,
  ) async => engine.terminalFilesSetPermissions(id: id, name: name, mode: mode);
  Future<OpResult> terminalFilesSetOwner(
    String id,
    String name,
    String owner,
    String group,
  ) async => engine.terminalFilesSetOwner(
    id: id,
    name: name,
    owner: owner,
    group: group,
  );

  // ── file manager ──
  Future<OpResult> openFileManager({
    String? connectionId,
    String? initialPath,
  }) async => engine.openFileManager(
    connectionId: connectionId,
    initialPath: initialPath,
  );
  FileManagerFrame? filesFrame(String id) => engine.filesFrame(id: id);
  int filesRevision(String id) => engine.filesRevision(id: id).toInt();
  Future<OpResult> filesNavigate(String id, String pane, String path) async =>
      engine.filesNavigate(id: id, pane: pane, path: path);
  Future<OpResult> filesRefresh(String id) async => engine.filesRefresh(id: id);
  Future<FileOpenData> terminalFilesOpen(
    String id,
    String name, {
    bool withChooser = false,
  }) async =>
      engine.terminalFilesOpen(id: id, name: name, withChooser: withChooser);
  Future<FileOpenStartData> beginTerminalFileOpen(
    String id,
    String name, {
    String openMode = 'default',
  }) async =>
      engine.beginTerminalFileOpen(id: id, name: name, openMode: openMode);
  Future<FileOpenStartData> beginFilesOpen(
    String id,
    String pane,
    String name, {
    String openMode = 'default',
  }) async =>
      engine.beginFilesOpen(id: id, pane: pane, name: name, openMode: openMode);
  Future<FileOpenData> takeFileOpenResult(
    String jobId, {
    bool includeContent = true,
  }) async =>
      engine.takeFileOpenResult(jobId: jobId, includeContent: includeContent);
  Future<OpResult> cancelFileOpen(String jobId) async =>
      engine.cancelFileOpen(jobId: jobId);
  Future<EditorSnapshotData> editorSnapshot() async {
    final remote = _remote;
    return remote != null ? remote.snapshot() : engine.editorSnapshot();
  }

  Future<OpResult> muteTextEditMonitor(String sessionId, String editId) async {
    final remote = _remote;
    if (remote != null) return remote.muteMonitor(sessionId, editId);
    return engine.muteTextEditMonitor(sessionId: sessionId, editId: editId);
  }

  Future<List<String>> filesAutocomplete(
    String id,
    String pane,
    String input,
  ) async => engine.filesAutocomplete(id: id, pane: pane, input: input);
  Future<List<FileSearchResultData>> filesSearch(
    String id,
    String pane, {
    required String query,
    required bool regex,
    required bool caseSensitive,
    required bool showHidden,
    bool recursive = true,
  }) async => engine.filesSearch(
    id: id,
    pane: pane,
    query: query,
    regex: regex,
    caseSensitive: caseSensitive,
    showHidden: showHidden,
    recursive: recursive,
  );
  void filesSearchCancel(String id) => engine.filesSearchCancel(id: id);
  Future<List<FileEntryData>> filesListChildren(
    String id,
    String pane,
    String path,
  ) async => engine.filesListChildren(id: id, pane: pane, path: path);
  Future<List<String>> filesCheckConflicts(
    String id,
    String targetPane,
    String destDir,
    List<String> names,
  ) async => engine.filesCheckConflicts(
    id: id,
    targetPane: targetPane,
    destDir: destDir,
    names: names,
  );
  Future<List<String>> filesCheckClipboardConflicts(
    String id,
    String targetPane,
    String destDir,
  ) async => engine.filesCheckClipboardConflicts(
    id: id,
    targetPane: targetPane,
    destDir: destDir,
  );
  Future<FileDragData> filesPrepareDrag(
    String id,
    String pane,
    List<String> names,
  ) async => engine.filesPrepareDrag(id: id, pane: pane, names: names);
  void filesCleanupTempDir(String dir) => engine.filesCleanupTempDir(dir: dir);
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
  Future<OpResult> filesCreateDir(String id, String pane, String name) async =>
      engine.filesCreateDir(id: id, pane: pane, name: name);
  Future<OpResult> filesRename(
    String id,
    String pane,
    String oldName,
    String newName,
  ) async => engine.filesRename(
    id: id,
    pane: pane,
    oldName: oldName,
    newName: newName,
  );
  Future<OpResult> filesDelete(
    String id,
    String pane,
    List<String> names,
  ) async => engine.filesDelete(id: id, pane: pane, names: names);
  Future<OpResult> filesSetClipboard(
    String id,
    String pane,
    List<String> names,
    bool cut,
  ) async =>
      engine.filesSetClipboard(id: id, pane: pane, names: names, cut: cut);
  Future<OpResult> filesPaste(
    String id,
    String pane, {
    String conflict = 'rename',
  }) async => engine.filesPaste(id: id, pane: pane, conflict: conflict);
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
  Future<EntryInfoData?> filesInfo(String id, String pane, String name) async =>
      engine.filesInfo(id: id, pane: pane, name: name);
  Future<BigInt> filesDirSize(String id, String pane, String name) async =>
      engine.filesDirSize(id: id, pane: pane, name: name);
  Future<OpResult> filesSetPermissions(
    String id,
    String pane,
    String name,
    int mode,
  ) async =>
      engine.filesSetPermissions(id: id, pane: pane, name: name, mode: mode);
  Future<OpResult> filesSetOwner(
    String id,
    String pane,
    String name,
    String owner,
    String group,
  ) async => engine.filesSetOwner(
    id: id,
    pane: pane,
    name: name,
    owner: owner,
    group: group,
  );
  Future<FileOpenData> filesOpen(
    String id,
    String pane,
    String name, {
    bool withChooser = false,
  }) async => engine.filesOpen(
    id: id,
    pane: pane,
    name: name,
    withChooser: withChooser,
  );
  Future<FileSaveResultData> filesSaveText(
    String id,
    String pane,
    String name, {
    required String content,
    required BigInt expectedSize,
    required String expectedModified,
    bool force = false,
  }) async => engine.filesSaveText(
    id: id,
    pane: pane,
    name: name,
    content: content,
    expectedSize: expectedSize,
    expectedModified: expectedModified,
    force: force,
  );
  Future<List<ExternalOpenData>> filesPollExternal(String id) async =>
      engine.filesPollExternal(id: id);
  Future<TextPageData> filesTextPage(
    String id,
    String editId,
    int pageIndex,
  ) async {
    final remote = _remote;
    if (remote != null) return remote.page(id, editId, pageIndex);
    return engine.filesTextPage(id: id, editId: editId, pageIndex: pageIndex);
  }

  Future<OpResult> filesTextUpdatePage(
    String id,
    String editId,
    int pageIndex,
    String content,
  ) async {
    final remote = _remote;
    if (remote != null) {
      return remote.updatePage(id, editId, pageIndex, content);
    }
    return engine.filesTextUpdatePage(
      id: id,
      editId: editId,
      pageIndex: pageIndex,
      content: content,
    );
  }

  Future<FileOpenData> filesTextReload(String id, String editId) async {
    final remote = _remote;
    if (remote != null) return remote.reload(id, editId);
    return engine.filesTextReload(id: id, editId: editId);
  }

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
    return engine.filesTextSave(
      id: id,
      editId: editId,
      expectedSize: expectedSize,
      expectedModified: expectedModified,
      force: force,
    );
  }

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

  Future<OpResult> filesTextClose(String id, String editId) async {
    final remote = _remote;
    if (remote != null) {
      await remote.close(id, editId);
      return const OpResult(ok: true, message: null, id: null);
    }
    return engine.filesTextClose(id: id, editId: editId);
  }

  Future<FileSaveResultData> filesCommitExternal(
    String id,
    String openId, {
    bool force = false,
  }) async => engine.filesCommitExternal(id: id, openId: openId, force: force);
  Future<OpResult> filesTransferCancel(String id) async =>
      engine.filesTransferCancel(id: id);
  Future<OpResult> filesTransferClear(String id) async =>
      engine.filesTransferClear(id: id);
  Future<OpResult> filesTransferRetry(String id) async =>
      engine.filesTransferRetry(id: id);

  // ── monitor / devices ──
  MonitorData monitor(String id) => engine.monitor(id: id);
  int monitorRevision(String id) => engine.monitorRevision(id: id).toInt();
  Future<List<SerialPortData>> serialPorts() async => engine.serialPorts();
  Future<List<String>> scanBle() async => engine.scanBle();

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
