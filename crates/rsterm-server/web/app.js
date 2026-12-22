(() => {
  const TOKEN = window.RSTERM_TOKEN || '';
  const $ = (id) => document.getElementById(id);
  const canvas = $('terminalCanvas');
  const wrap = $('terminalWrap');
  const ime = $('imeInput');
  const filesView = $('filesView');
  const emptyState = $('emptyState');

  let sessions = [];
  let focused = null;
  let activeId = null;
  let activeKind = 'terminal';
  let frame = null;
  let lastRevision = -1;
  let lastRows = 0;
  let lastCols = 0;
  let resizeSent = { rows: 0, cols: 0 };
  let filesPollTimer = null;
  let filesRenderedId = null;
  let composing = false;

  function headers() {
    const out = { 'Content-Type': 'application/json' };
    if (TOKEN) out['X-Rsterm-Token'] = TOKEN;
    return out;
  }

  async function rpc(method, params = {}) {
    const res = await fetch('/api/rpc', {
      method: 'POST',
      headers: headers(),
      body: JSON.stringify({ method, params }),
    });
    const data = await res.json();
    if (!data.ok) throw new Error(data.error || 'RPC failed');
    return data.result;
  }

  function setStatus(ok, text) {
    const el = $('serverStatus');
    el.className = 'server-status ' + (ok ? 'ok' : 'err');
    el.textContent = text;
  }

  function sessionStateClass(state) {
    if (state === 'connected') return '';
    if (state === 'connecting') return 'warn';
    return 'bad';
  }

  function renderSessions() {
    const list = $('sessionList');
    $('sessionCount').textContent = String(sessions.length);
    list.innerHTML = '';
    sessions.forEach((s, i) => {
      const row = document.createElement('button');
      row.className = 'session-item' + (s.id === activeId ? ' active' : '');
      row.type = 'button';
      row.onclick = () => selectSession(s.id);
      const idx = document.createElement('span');
      idx.className = 'session-index';
      idx.textContent = `${i + 1}.`;
      const dot = document.createElement('span');
      dot.className = 'session-dot ' + sessionStateClass(s.state);
      const text = document.createElement('span');
      text.className = 'session-text';
      const label = document.createElement('div');
      label.className = 'session-label';
      label.textContent = s.label || s.id;
      const kind = document.createElement('div');
      kind.className = 'session-kind';
      kind.textContent = `${s.kind} · ${s.state}${s.cwd ? ' · ' + s.cwd : ''}`;
      text.append(label, kind);
      const close = document.createElement('span');
      close.className = 'session-close';
      close.textContent = '✕';
      close.title = 'Close session';
      close.onclick = async (e) => {
        e.stopPropagation();
        try { await rpc('closeSession', { id: s.id }); await pollState(); } catch (err) { console.error(err); }
      };
      row.append(idx, dot, text, close);
      list.append(row);
    });
  }

  async function selectSession(id) {
    if (activeId === id) return;
    activeId = id;
    frame = null;
    lastRevision = -1;
    resizeSent = { rows: 0, cols: 0 };
    filesRenderedId = null;
    filesView.innerHTML = '';
    try { await rpc('focusSession', { id }); } catch (_) {}
    syncActiveView();
    renderSessions();
  }

  function syncActiveView() {
    const session = sessions.find((s) => s.id === activeId);
    if (!session) {
      activeKind = '';
      emptyState.hidden = false;
      canvas.style.display = 'none';
      filesView.hidden = true;
      $('activeLabel').textContent = 'No active session';
      $('activeMeta').textContent = '';
      $('statusLeft').textContent = 'Ready';
      $('statusRight').textContent = '';
      return;
    }
    activeKind = session.kind;
    emptyState.hidden = true;
    $('activeLabel').textContent = session.label || session.id;
    $('activeMeta').textContent = `${session.kind} · ${session.state}${session.cwd ? ' · ' + session.cwd : ''}`;
    if (session.kind === 'files') {
      canvas.style.display = 'none';
      filesView.hidden = false;
      startFilesPolling();
    } else {
      canvas.style.display = 'block';
      filesView.hidden = true;
      stopFilesPolling();
    }
  }

  async function pollState() {
    try {
      const res = await fetch('/api/state', { headers: TOKEN ? { 'X-Rsterm-Token': TOKEN } : {} });
      const data = await res.json();
      if (!data.ok) throw new Error(data.error || 'state failed');
      sessions = data.sessions || [];
      focused = data.focused || null;
      if (!activeId || !sessions.some((s) => s.id === activeId)) {
        const preferred = sessions.find((s) => s.id === focused) || sessions[0];
        activeId = preferred ? preferred.id : null;
        frame = null;
        lastRevision = -1;
      }
      renderSessions();
      syncActiveView();
      setStatus(true, 'Connected');
    } catch (e) {
      setStatus(false, 'Disconnected');
    }
  }

  function colorHex(n) {
    const v = (Number(n) >>> 0) & 0xffffff;
    return '#' + v.toString(16).padStart(6, '0');
  }

  function calcGrid() {
    const rect = wrap.getBoundingClientRect();
    const cols = Math.max(20, Math.floor((rect.width - 12) / 8.5));
    const rows = Math.max(5, Math.floor((rect.height - 12) / 17));
    return { cols, rows };
  }

  function maybeResize() {
    if (activeKind !== 'terminal' || !activeId || !frame) return;
    const { cols, rows } = calcGrid();
    if (cols === resizeSent.cols && rows === resizeSent.rows) return;
    resizeSent = { cols, rows };
    rpc('resize', { id: activeId, rows, cols }).catch(() => {});
  }

  function renderTerminal() {
    if (!frame || activeKind !== 'terminal') return;
    const rect = wrap.getBoundingClientRect();
    const dpr = window.devicePixelRatio || 1;
    const width = Math.max(1, rect.width);
    const height = Math.max(1, rect.height);
    const pw = Math.round(width * dpr);
    const ph = Math.round(height * dpr);
    if (canvas.width !== pw || canvas.height !== ph) {
      canvas.width = pw;
      canvas.height = ph;
    }
    const ctx = canvas.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.fillStyle = '#0b0e13';
    ctx.fillRect(0, 0, width, height);
    const rows = frame.rows || 0;
    const cols = frame.cols || 0;
    if (!rows || !cols) return;
    const cells = frame.cells || [];
    const cellW = width / cols;
    const cellH = height / rows;
    for (let row = 0; row < rows; row++) {
      let col = 0;
      while (col < cols) {
        const cell = cells[row * cols + col];
        const bg = cell ? (cell.bg >>> 0) : 0;
        let end = col + 1;
        while (end < cols) {
          const next = cells[row * cols + end];
          if (!next || (next.bg >>> 0) !== bg) break;
          end++;
        }
        if (bg && bg !== 0xff000000) {
          ctx.fillStyle = colorHex(bg);
          ctx.fillRect(col * cellW, row * cellH, (end - col) * cellW, cellH + 0.5);
        }
        col = end;
      }
    }
    ctx.textBaseline = 'middle';
    for (let row = 0; row < rows; row++) {
      let col = 0;
      while (col < cols) {
        const cell = cells[row * cols + col];
        if (!cell) break;
        const flags = cell.flags & 0x7f;
        const code = cell.code || 32;
        if ((flags & 0x80) || code === 32) { col++; continue; }
        if (code < 0x20 || code === 0x7f) { col++; continue; }
        let end = col + 1;
        let text = String.fromCodePoint(code);
        while (end < cols) {
          const next = cells[row * cols + end];
          if (!next) break;
          const nf = next.flags & 0x7f;
          const nc = next.code || 32;
          if (nf !== flags || (next.fg >>> 0) !== (cell.fg >>> 0)) break;
          if (nc < 0x20 || nc === 0x7f || nc === 32) break;
          text += String.fromCodePoint(nc);
          end++;
        }
        const bold = (flags & 1) !== 0;
        const italic = (flags & 2) !== 0;
        ctx.font = `${italic ? 'italic ' : ''}${bold ? '700' : '400'} ${Math.max(9, Math.floor(cellH * 0.78))}px "DejaVu Sans Mono", "Consolas", monospace`;
        ctx.fillStyle = colorHex(cell.fg);
        ctx.fillText(text, col * cellW, row * cellH + cellH * 0.52);
        if (flags & 4) {
          ctx.fillRect(col * cellW, row * cellH + cellH * 0.86, (end - col) * cellW, Math.max(1, cellH * 0.06));
        }
        if (flags & 8) {
          ctx.fillRect(col * cellW, row * cellH + cellH * 0.55, (end - col) * cellW, Math.max(1, cellH * 0.06));
        }
        col = end;
      }
    }
    if (frame.cursorVisible && frame.cursorRow >= 0 && frame.cursorCol >= 0) {
      ctx.fillStyle = 'rgba(180, 210, 255, 0.35)';
      ctx.fillRect(frame.cursorCol * cellW, frame.cursorRow * cellH, cellW, cellH + 0.5);
      ctx.strokeStyle = 'rgba(210, 228, 255, 0.9)';
      ctx.lineWidth = 1;
      ctx.strokeRect(frame.cursorCol * cellW + 0.5, frame.cursorRow * cellH + 0.5, cellW - 1, cellH - 1);
    }
    $('statusLeft').textContent = `${frame.cols}×${frame.rows} · ${frame.appCursorKeys ? 'application cursor' : 'normal cursor'}`;
    $('statusRight').textContent = `rev ${frame.revision}`;
  }

  async function pollFrame() {
    if (activeKind !== 'terminal' || !activeId) return;
    try {
      const res = await fetch(
        `/api/frame?id=${encodeURIComponent(activeId)}&rev=${lastRevision}`,
        { headers: TOKEN ? { 'X-Rsterm-Token': TOKEN } : {} },
      );
      const data = await res.json();
      if (!data.ok) return;
      if (!data.unchanged && data.frame) {
        frame = data.frame;
        lastRevision = frame.revision;
        maybeResize();
        renderTerminal();
      }
    } catch (_) {}
  }

  function startFilesPolling() {
    if (filesPollTimer) return;
    filesPollTimer = setInterval(pollFiles, 500);
    pollFiles();
  }

  function stopFilesPolling() {
    if (filesPollTimer) clearInterval(filesPollTimer);
    filesPollTimer = null;
  }

  function joinPath(base, name) {
    if (!base) return name;
    if (base === '/') return '/' + name;
    return base.replace(/[\\/]+$/, '') + '/' + name;
  }

  function parentPath(base) {
    if (!base || base === '/') return base || '/';
    const trimmed = base.replace(/[\\/]+$/, '');
    const idx = Math.max(trimmed.lastIndexOf('/'), trimmed.lastIndexOf('\\'));
    if (idx <= 0) return '/';
    return trimmed.slice(0, idx);
  }

  async function pollFiles() {
    if (activeKind !== 'files' || !activeId) return;
    try {
      const fm = await rpc('filesFrame', { id: activeId });
      if (!fm) return;
      renderFiles(fm);
    } catch (_) {}
  }

  function formatSize(n) {
    const v = Number(n || 0);
    if (v < 1024) return `${v} B`;
    if (v < 1024 * 1024) return `${(v / 1024).toFixed(1)} KB`;
    if (v < 1024 * 1024 * 1024) return `${(v / 1024 / 1024).toFixed(1)} MB`;
    return `${(v / 1024 / 1024 / 1024).toFixed(2)} GB`;
  }

  function renderFiles(fm) {
    filesView.innerHTML = '';
    for (const pane of fm.panes || []) {
      const el = document.createElement('section');
      el.className = 'file-pane';
      const head = document.createElement('div');
      head.className = 'file-pane-head';
      const up = document.createElement('button');
      up.textContent = '↑';
      up.title = 'Parent folder';
      up.onclick = async () => {
        try {
          await rpc('filesNavigate', { id: activeId, pane: pane.pane, path: parentPath(pane.cwd) });
          pollFiles();
        } catch (e) { console.error(e); }
      };
      const cwd = document.createElement('div');
      cwd.className = 'file-cwd';
      cwd.textContent = pane.cwd || '';
      cwd.title = pane.cwd || '';
      const refresh = document.createElement('button');
      refresh.textContent = '↻';
      refresh.title = 'Refresh';
      refresh.onclick = () => rpc('filesRefresh', { id: activeId }).then(pollFiles).catch(() => {});
      head.append(up, cwd, refresh);
      const list = document.createElement('div');
      list.className = 'file-list';
      if (pane.error) {
        const err = document.createElement('div');
        err.className = 'file-row';
        err.textContent = pane.error;
        list.append(err);
      }
      for (const e of pane.entries || []) {
        const row = document.createElement('button');
        row.className = 'file-row';
        row.type = 'button';
        const icon = document.createElement('span');
        icon.className = 'file-icon' + (e.isDir ? '' : ' file');
        icon.textContent = e.isDir ? '▸' : '·';
        const name = document.createElement('span');
        name.className = 'file-name';
        name.textContent = e.name;
        row.append(icon);
        if (e.isSymlink) {
          const link = document.createElement('span');
          link.className = 'file-link';
          link.textContent = '↪';
          link.title = 'Symbolic link';
          row.append(link);
        }
        row.append(name);
        const meta = document.createElement('span');
        meta.className = 'file-meta';
        meta.textContent = e.permissions ? `${e.permissions} · ${e.isDir ? 'dir' : formatSize(e.size)}` : (e.isDir ? 'dir' : formatSize(e.size));
        row.append(meta);
        row.onclick = async () => {
          if (!e.isDir) return;
          try {
            await rpc('filesNavigate', { id: activeId, pane: pane.pane, path: joinPath(pane.cwd, e.name) });
            pollFiles();
          } catch (err) { console.error(err); }
        };
        list.append(row);
      }
      el.append(head, list);
      filesView.append(el);
    }
  }

  function escapeSequences(key, e) {
    const app = frame && frame.appCursorKeys;
    const arrows = {
      ArrowUp: app ? '\x1bOA' : '\x1b[A',
      ArrowDown: app ? '\x1bOB' : '\x1b[B',
      ArrowRight: app ? '\x1bOC' : '\x1b[C',
      ArrowLeft: app ? '\x1bOD' : '\x1b[D',
    };
    if (arrows[key]) return arrows[key];
    const simple = {
      Enter: '\r', Backspace: '\x7f', Escape: '\x1b', Tab: e.shiftKey ? '\x1b[Z' : '\t',
      Delete: '\x1b[3~', Insert: '\x1b[2~', Home: '\x1b[H', End: '\x1b[F',
      PageUp: '\x1b[5~', PageDown: '\x1b[6~',
    };
    if (simple[key]) return simple[key];
    if (/^F([1-9]|1[0-2])$/.test(key)) {
      const n = Number(key.slice(1));
      if (n <= 4) return `\x1bO${String.fromCharCode(64 + n)}`;
      if (n <= 10) return `\x1b[${n + 10}~`;
      return `\x1b[${n + 12}~`;
    }
    return null;
  }

  async function sendText(text) {
    if (!activeId || activeKind !== 'terminal' || !text) return;
    try { await rpc('sendText', { id: activeId, text }); } catch (_) {}
  }

  async function sendBytes(bytes) {
    if (!activeId || activeKind !== 'terminal' || !bytes.length) return;
    try { await rpc('sendBytes', { id: activeId, bytes }); } catch (_) {}
  }

  ime.addEventListener('compositionstart', () => { composing = true; });
  ime.addEventListener('compositionend', () => {
    composing = false;
    if (ime.value) {
      sendText(ime.value);
      ime.value = '';
    }
  });
  ime.addEventListener('input', () => {
    if (composing) return;
    if (ime.value) {
      sendText(ime.value);
      ime.value = '';
    }
  });
  ime.addEventListener('keydown', (e) => {
    if (activeKind !== 'terminal' || !activeId) return;
    if (e.ctrlKey && !e.altKey && !e.metaKey) {
      if (e.key.length === 1 && /[a-zA-Z]/.test(e.key)) {
        if (e.key.toLowerCase() === 'v') return;
        const code = e.key.toUpperCase().charCodeAt(0) - 64;
        sendBytes([code]);
        e.preventDefault();
        return;
      }
    }
    const seq = escapeSequences(e.key, e);
    if (seq != null) {
      const bytes = Array.from(new TextEncoder().encode(seq));
      if (e.altKey) bytes.unshift(27);
      sendBytes(bytes);
      e.preventDefault();
    }
  });
  ime.addEventListener('paste', (e) => {
    if (!activeId || activeKind !== 'terminal') return;
    const text = e.clipboardData ? e.clipboardData.getData('text/plain') : '';
    if (text) {
      e.preventDefault();
      rpc('paste', { id: activeId, text }).catch(() => {});
    }
  });

  wrap.addEventListener('click', () => {
    if (activeKind === 'terminal' && activeId) ime.focus();
  });
  wrap.addEventListener('wheel', (e) => {
    if (activeKind !== 'terminal' || !frame || !activeId) return;
    e.preventDefault();
    const step = e.deltaY < 0 ? 3 : -3;
    const max = frame.maxScrollOffset || 0;
    const next = Math.max(0, Math.min(max, (frame.scrollOffset || 0) + step));
    rpc('scroll', { id: activeId, offset: next }).then(() => { lastRevision = -1; }).catch(() => {});
  }, { passive: false });
  window.addEventListener('resize', () => { resizeSent = { rows: 0, cols: 0 }; maybeResize(); });

  async function createLocalTerminal() {
    try {
      const res = await rpc('openLocalTerminal', {});
      if (res && res.ok && res.id) activeId = res.id;
      await pollState();
      if (activeId) selectSession(activeId);
    } catch (e) { console.error(e); }
  }

  async function createFileManager() {
    try {
      const res = await rpc('openFileManager', {});
      if (res && res.ok && res.id) activeId = res.id;
      await pollState();
      if (activeId) selectSession(activeId);
    } catch (e) { console.error(e); }
  }

  $('newTerminalBtn').onclick = createLocalTerminal;
  $('emptyNewBtn').onclick = createLocalTerminal;
  $('newFilesBtn').onclick = createFileManager;
  $('connectBtn').onclick = async () => {
    const id = $('connectionSelect').value;
    if (!id) return;
    try {
      const res = await rpc('connect', { connectionId: id });
      if (!res.ok) { setStatus(false, res.message || 'Connect failed'); return; }
      if (res.id) activeId = res.id;
      await pollState();
      if (activeId) selectSession(activeId);
    } catch (e) { setStatus(false, String(e)); }
  };

  async function loadBootstrap() {
    try {
      const data = await rpc('bootstrap', {});
      const select = $('connectionSelect');
      for (const c of data.connections || []) {
        const opt = document.createElement('option');
        opt.value = c.id;
        opt.textContent = `${c.name} (${c.connType})`;
        select.append(opt);
      }
    } catch (e) { console.error(e); }
  }

  loadBootstrap();
  pollState();
  setInterval(pollState, 400);
  setInterval(pollFrame, 45);
  setInterval(() => {
    if (!frame) return;
    const { cols, rows } = calcGrid();
    if (cols !== resizeSent.cols || rows !== resizeSent.rows) maybeResize();
  }, 500);
})();
