part of 'app_controller.dart';

/// Editor documents, open jobs and standalone editor window sync.
extension AppControllerEditorExtension on AppController {
  // ───────────────────────── editor window ─────────────────────────

  String _docTabKey(String editId) => 'doc:$editId';

  Future<void> _handOffToStandaloneEditor(
    String sessionId,
    String editId,
  ) async {
    final launcher = onOpenStandaloneEditor;
    if (launcher != null) {
      launcher(editId);
      return;
    }
    EditorIpcServer.instance.rememberOpenDocument(sessionId, editId);
    await EditorIpcServer.instance.ensureEditor(focusEditId: editId);
  }

  Future<void> openTerminalFile(
    String sessionId,
    String name, {
    String openMode = 'default',
  }) async {
    try {
      final res = await bridge.beginTerminalFileOpen(
        sessionId,
        name,
        openMode: openMode,
      );
      await _handleOpenStart(res);
    } catch (e) {
      _fail('$e');
    }
  }

  Future<void> openFilesEntry(
    String sessionId,
    String pane,
    String name, {
    String openMode = 'default',
  }) async {
    try {
      final res = await bridge.beginFilesOpen(
        sessionId,
        pane,
        name,
        openMode: openMode,
      );
      await _handleOpenStart(res);
    } catch (e) {
      _fail('$e');
    }
  }

  Future<void> _handleOpenStart(FileOpenStartData res) async {
    if (res.status == 'error') {
      _fail(res.message ?? l10n.t('file_open_failed'));
      return;
    }
    if (res.status == 'existing') {
      final data = res.data;
      if (data != null && data.kind == 'text') {
        if (editorUiHost) {
          _addDocument(data, activate: true);
        } else {
          await _handOffToStandaloneEditor(data.sessionId, data.editId);
        }
      }
      return;
    }
    final job = res.job;
    if (job != null && editorOpenJobs[job.jobId] != job) {
      editorOpenJobs[job.jobId] = job;
      notifyChanged();
    }
    _kickTick();
  }

  bool _applyOpenJobs(List<FileOpenJobData> jobs) {
    var changed = false;
    final byId = {for (final job in jobs) job.jobId: job};
    for (final job in jobs) {
      if (editorOpenJobs[job.jobId] != job) changed = true;
    }
    for (final id in editorOpenJobs.keys.toList()) {
      if (_finishingOpenJobs.contains(id)) continue;
      if (!byId.containsKey(id)) {
        editorOpenJobs.remove(id);
        changed = true;
      }
    }
    editorOpenJobs
      ..removeWhere((id, _) => !_finishingOpenJobs.contains(id))
      ..addAll(byId);
    for (final job in jobs) {
      if (job.done && !_finishingOpenJobs.contains(job.jobId)) {
        _finishingOpenJobs.add(job.jobId);
        unawaited(_finishOpenJob(job.jobId));
      }
    }
    return changed;
  }

  Future<void> _finishOpenJob(String jobId) async {
    try {
      final data = await bridge.takeFileOpenResult(
        jobId,
        includeContent: editorUiHost,
      );
      editorOpenJobs.remove(jobId);
      if (data.kind == 'text') {
        if (editorUiHost) {
          _addDocument(data, activate: true);
        } else {
          await _handOffToStandaloneEditor(data.sessionId, data.editId);
        }
      } else if (data.kind == 'error') {
        _fail(data.message ?? l10n.t('file_open_failed'));
      } else if (data.message != null && data.message!.isNotEmpty) {
        _fail(data.message!);
      }
    } catch (e) {
      editorOpenJobs.remove(jobId);
      _fail('$e');
    } finally {
      _finishingOpenJobs.remove(jobId);
      notifyChanged();
      _kickTick();
    }
  }

  void _addDocument(
    FileOpenData data, {
    bool activate = true,
    bool notify = true,
  }) {
    _editorMutationSeq++;
    final editId = data.editId;
    final docKey = _docTabKey(editId);
    if (!editorTabOrder.contains(docKey)) editorTabOrder.add(docKey);
    editorDocuments.putIfAbsent(editId, () => EditorDocumentHandle(data));
    if (activate || activeEditorTabKey == null) activeEditorTabKey = docKey;
    if (_pendingFocusEditId == editId) {
      activeEditorTabKey = docKey;
      _pendingFocusEditId = null;
    }
    if (notify) notifyChanged();
  }

  void focusEditorDocument(String? editId) {
    if (editId == null || editId.isEmpty) return;
    final docKey = _docTabKey(editId);
    if (editorTabOrder.contains(docKey)) {
      _pendingFocusEditId = null;
      if (activeEditorTabKey != docKey) {
        activeEditorTabKey = docKey;
        notifyChanged();
      }
    } else {
      _pendingFocusEditId = editId;
    }
  }

  void _removeTabKey(String key, {bool notify = true}) {
    final index = editorTabOrder.indexOf(key);
    if (index >= 0) editorTabOrder.removeAt(index);
    if (activeEditorTabKey == key) {
      if (editorTabOrder.isEmpty) {
        activeEditorTabKey = null;
      } else {
        final next = index.clamp(0, editorTabOrder.length - 1);
        activeEditorTabKey = editorTabOrder[next];
      }
    }
    if (notify) notifyChanged();
  }

  EditorDocumentHandle? get activeEditorDocument {
    final key = activeEditorTabKey;
    if (key == null || !key.startsWith('doc:')) return null;
    return editorDocuments[key.substring(4)];
  }

  Future<void> saveActiveEditorDocument() async {
    await activeEditorDocument?.save?.call();
  }

  Future<void> saveAllEditorDocuments() async {
    for (final handle in editorDocuments.values.toList()) {
      if (!handle.dirty.value) continue;
      final ok = await handle.save?.call() ?? false;
      if (!ok) break;
    }
  }

  void closeActiveEditorDocument() {
    final handle = activeEditorDocument;
    if (handle != null) unawaited(handle.requestClose?.call());
  }

  Future<void> focusActiveEditorSearch() async {
    if (!prefs.editorShowSearch) {
      await setEditorShowSearch(true);
    }
    activeEditorDocument?.focusSearch?.call();
  }

  void runActiveEditorEditCommand(String command) {
    final handle = activeEditorDocument;
    if (handle == null) return;
    switch (command) {
      case 'undo':
        handle.undo?.call();
      case 'redo':
        handle.redo?.call();
      case 'cut':
        handle.cut?.call();
      case 'copy':
        handle.copy?.call();
      case 'paste':
        handle.paste?.call();
      case 'selectAll':
        handle.selectAll?.call();
    }
  }

  void setActiveEditorTab(String key) {
    if (activeEditorTabKey == key || !editorTabOrder.contains(key)) return;
    activeEditorTabKey = key;
    notifyChanged();
  }

  void removeEditorDocument(String editId) {
    _editorMutationSeq++;
    final handle = editorDocuments.remove(editId);
    _removeTabKey(_docTabKey(editId));
    if (handle != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        handle.disposeNotifiers();
      });
    }
  }

  void cancelOpenJob(String jobId) {
    editorOpenJobs.remove(jobId);
    notifyChanged();
    unawaited(bridge.cancelFileOpen(jobId));
  }

  bool get hasDirtyEditorDocuments =>
      editorDocuments.values.any((handle) => handle.dirty.value);

  Future<void> closeEditorDocumentsBestEffort() async {
    for (final handle in editorDocuments.values.toList(growable: false)) {
      try {
        await handle.flushForClose?.call();
      } catch (_) {}
      try {
        await bridge.filesTextClose(handle.data.sessionId, handle.editId);
      } catch (_) {}
    }
  }

  /// Ask the editor surface to close documents for one session (or all when
  /// [sessionId] is null). Returns false when the user cancels a save/close
  /// confirmation.
  Future<bool> requestCloseDocumentsForSession(String? sessionId) async {
    if (!editorUiHost) {
      return EditorIpcServer.instance.requestCloseDocuments(
        sessionId: sessionId,
      );
    }
    final handles = editorDocuments.values
        .where(
          (handle) => sessionId == null || handle.data.sessionId == sessionId,
        )
        .toList(growable: false);
    for (final handle in handles) {
      if (_disposed) return false;
      if (!editorDocuments.containsKey(handle.editId)) continue;
      final future = handle.requestClose?.call();
      if (future != null) {
        await future;
      } else {
        await bridge.filesTextClose(handle.data.sessionId, handle.editId);
        removeEditorDocument(handle.editId);
      }
      if (editorDocuments.containsKey(handle.editId)) return false;
    }
    return true;
  }

  /// Close every open editor tab, prompting for unsaved documents. Returns
  /// true when everything was closed.
  Future<bool> closeAllEditorDocuments() async {
    for (final jobId in editorOpenJobs.keys.toList()) {
      cancelOpenJob(jobId);
    }
    for (final handle in editorDocuments.values.toList()) {
      if (_disposed) return false;
      if (!editorDocuments.containsKey(handle.editId)) continue;
      final future = handle.requestClose?.call();
      if (future != null) {
        await future;
      } else {
        await bridge.filesTextClose(handle.data.sessionId, handle.editId);
        removeEditorDocument(handle.editId);
      }
      if (editorDocuments.containsKey(handle.editId)) return false;
    }
    return editorDocuments.isEmpty && editorOpenJobs.isEmpty;
  }

  /// Poll the editor snapshot from the standalone editor process.
  void startEditorWindowSync() {
    if (!editorUiHost || _disposed) return;
    _scheduleEditorSnapshot(Duration.zero);
  }

  void _scheduleEditorSnapshot([Duration? delay]) {
    if (_disposed || shuttingDown || !editorUiHost) return;
    _editorSyncTimer?.cancel();
    // Event-driven notifications wake this loop immediately; keep only a
    // low-frequency fallback so idle editor windows do not poll the engine.
    const idleDelay = Duration(milliseconds: 1500);
    _editorSyncTimer = Timer(
      delay ??
          (editorOpenJobs.isNotEmpty
              ? const Duration(milliseconds: 80)
              : idleDelay),
      () => unawaited(refreshEditorSnapshot()),
    );
  }

  Future<void> refreshEditorSnapshot() async {
    if (_disposed || shuttingDown || !editorUiHost || _editorSyncing) return;
    _editorSyncing = true;
    try {
      final seq = _editorMutationSeq;
      final snapshot = await bridge.editorSnapshot();
      if (_disposed) return;
      var changed = managesOpenJobs ? _applyOpenJobs(snapshot.jobs) : false;
      final presentIds = <String>{};
      for (final meta in snapshot.documents) {
        presentIds.add(meta.editId);
        if (editorDocuments.containsKey(meta.editId) ||
            _loadingEditorDocs.contains(meta.editId)) {
          continue;
        }
        _loadingEditorDocs.add(meta.editId);
        try {
          final page = await bridge.filesTextPage(
            meta.sessionId,
            meta.editId,
            0,
          );
          if (_disposed) return;
          if (page.error != null || editorDocuments.containsKey(meta.editId)) {
            continue;
          }
          final data = FileOpenData(
            kind: 'text',
            sessionId: meta.sessionId,
            pane: meta.pane,
            name: meta.name,
            localPath: meta.localPath,
            content: page.content,
            size: page.size,
            modified: page.modified,
            remote: meta.remote,
            openId: '',
            editId: meta.editId,
            pageCount: page.pageCount,
            pageSize: meta.pageSize,
            pageRevision: page.revision,
            message: null,
          );
          _addDocument(
            data,
            activate: activeEditorTabKey == null,
            notify: false,
          );
          changed = true;
        } finally {
          _loadingEditorDocs.remove(meta.editId);
        }
      }
      if (seq == _editorMutationSeq) {
        for (final id in editorDocuments.keys.toList()) {
          if (presentIds.contains(id)) continue;
          final existing = editorDocuments[id];
          if (existing != null && existing.dirty.value) continue;
          _editorMutationSeq++;
          final handle = editorDocuments.remove(id);
          _removeTabKey(_docTabKey(id), notify: false);
          if (handle != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              handle.disposeNotifiers();
            });
          }
          changed = true;
        }
      }
      if (!editorInitialized) {
        editorInitialized = true;
        changed = true;
      }
      if (changed) notifyChanged();
    } catch (e) {
      _fail('$e');
    } finally {
      _editorSyncing = false;
      _scheduleEditorSnapshot();
    }
  }

  Future<void> handleTextEditEvent(TextEditEventData event) async {
    final handler = onTextEditEvent;
    if (handler == null) {
      _pendingTextEditEvents.add(event);
      return;
    }
    await handler(event);
  }

  void attachTextEditEventHandler(
    Future<void> Function(TextEditEventData event) handler,
  ) {
    onTextEditEvent = handler;
    if (_pendingTextEditEvents.isEmpty) return;
    final pending = List<TextEditEventData>.of(_pendingTextEditEvents);
    _pendingTextEditEvents.clear();
    for (final event in pending) {
      unawaited(handler(event));
    }
  }

  void detachTextEditEventHandler(
    Future<void> Function(TextEditEventData event) handler,
  ) {
    if (onTextEditEvent == handler) onTextEditEvent = null;
  }

  Future<void> _dispatchTextEditEvent(TextEditEventData event) =>
      handleTextEditEvent(event);

  // convenience CRUD
}
