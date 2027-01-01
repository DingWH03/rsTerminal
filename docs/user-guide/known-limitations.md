# Known Limitations

This page lists current product and platform limitations that users may hit.
Planned improvements are tracked in the project roadmap; nothing here is a
promise of a specific release date.

## Platform and distribution

- **Official platforms**: Linux x64, Windows x64, Android and Web (Linux x64
  server). macOS, iOS, Linux arm64 and other architectures are not officially
  built or supported.
- **Windows artifacts are unsigned** (no Authenticode certificate); Windows
  SmartScreen may warn. Verify release checksums before running.
- **GPG signatures**: `SHA256SUMS.asc` is absent when signing secrets are not
  configured; the release workflow records this warning.
- **Android**: published as sideload APKs on GitHub Releases (no Play Store
  distribution). Release signing keys are separate from pre-1.3.0 keys; moving
  from older releases may require uninstalling/reinstalling and losing app data
  unless backed up.
- **iOS / mobile browsers**: the Web UI is designed for desktop browsers; mobile
  browser layout/input is not a supported primary target.

## Web and sync

- `rsterm-server` is a **single-user** local server; there is no multi-user
  permission model, account system or per-user session isolation. Deploy one
  instance per user/config directory.
- Web access requires network reachability to your server; there is no cloud
  sync, relay or remote access service.
- Web deployment must use HTTPS reverse proxy for untrusted networks; binding
  non-loopback addresses requires a token, but token alone does not encrypt
  traffic. See [Web deployment & security](../web-deployment.md).
- No built-in logout/token hot-rotation API; rotate by restarting the server.
- Multi-tab preference synchronization and long-polling per-connection threads
  have known improvement items in the roadmap.

## Data and persistence

- **No cloud sync or account backup**; data lives in the local config directory.
  Back up manually (see [Data, backup & reset](data-and-backup.md)).
- **Database password is unrecoverable**. Local auto-unlock relies on `db.key`
  in the same config directory; system keyring integration is not complete.
- **Session persistence/restore** (tmux-like recovery of open sessions after
  restart) is not implemented.
- Logs and diagnostics may contain local paths, usernames or hostnames even
  after secret redaction; review before sharing.

## Terminal, editor and transfer

- **Terminal image protocols** (Sixel / Kitty graphics / iTerm2 inline images)
  are not supported.
- **Shell integration** currently targets POSIX bash/zsh; fish and PowerShell
  OSC 133/7 integration is planned.
- **Editor**: very large files are paged/virtualized, but extreme file sizes and
  some format/encoding edge cases may still hit memory or performance limits;
  formal 200 MiB cross-platform benchmarks are not yet in the fixed CI
  pipeline.
- **File manager**: archive browsing/extraction, image/PDF previews and batch
  rename are not yet available; SFTP resume/overwrite edge cases and
  cross-platform path rules are still being hardened in the roadmap. On
  Windows, dragging regular remote files out streams them directly when
  possible; unsupported cases and non-Windows platforms materialize a local
  temporary copy. The temporary copy's lifetime is bound to the source session:
  switching or destroying the file page does not delete it. Closing the source
  session before the target finishes copying interrupts either the direct
  stream or the temporary-copy transfer, so wait for the target copy to finish
  before closing the source session.
- **BLE / serial**: hardware-specific behavior depends on OS drivers,
  permissions and device support; some BLE scanners/adapters may not be
  available in every environment.
- **SSH**: some ProxyJump/port-forwarding runtime failures may only surface in
  logs/session warnings; full UI warning surfacing is in progress.
- **Terminal graphics and BiDi text**: Sixel, Kitty PNG inline graphics and
  iTerm2 inline images are supported with bounded size/count. Images are
  deduplicated by content, preserved with scrollback, follow reflow and are
  released when history/limits evict them; image bytes are fetched on demand
  by content id rather than embedded in every frame. Per-engine image byte and
  client decoded-pixel budgets are enforced, and scrollback materializes
  visual rows on demand while retaining the full user-configured
  `scrollback_lines` history (no scrollback byte cap); image data and history
  are still kept in memory only (no compressed/disk cache yet), images are not
  restored after closing the session, and the text editor intentionally keeps
  its performance-first higher memory limits rather than a tight memory cap.
  Settings → About → Memory diagnostics reports estimated retained buffers and per-session totals;
  process RSS is only available on Linux/Android, and cold history compression
  or disk spill caches remain future work. BiDi/RTL display, cursor positioning, mouse
  selection/highlights and non-ASCII shaping are supported; copied text keeps
  terminal logical order, so visual highlight on mixed RTL lines may be
  discontiguous, and complex shaping still depends on the platform font
  engine.
- **Shell integration**: bash/zsh/fish/POSIX sh-dash-ksh, tcsh/csh, xonsh and
  nushell (best-effort) are supported locally or over SSH; older fish falls
  back to a plain login shell. tmux pane injection covers bash/zsh/fish/POSIX
  sh/xonsh and uses versioned private runtime helpers so new panes keep
  integration after the app/session closes while the tmux server survives;
  helper files stay under the user's runtime directory until logout/version
  cleanup. Remote Windows OpenSSH uses PowerShell/pwsh or cmd best-effort.
  Nushell, remote Windows OpenSSH and remote tmux helper behavior still need
  real-host verification.

## Updates and diagnostics

- Update checks only open a release link; there is **no automatic download or
  silent update**. Startup checks are opt-in.
- Diagnostic export is a text report (paths, runtime info and redacted log
  excerpt); compressed bundles/SBOM attestation are not yet available.
