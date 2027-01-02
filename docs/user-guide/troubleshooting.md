# Troubleshooting and Diagnostics

## First steps

1. Update to the latest supported release (`1.3.4` or newer; do **not** use `v1.3.2`/`v1.3.3`, which cannot open on desktop/Android).
2. Check [SUPPORT.md](../../SUPPORT.md) for platform/version policy.
3. Collect diagnostics from **Settings → About → Diagnostics → Copy diagnostics**
   or **Export diagnostic file**, then review/remove sensitive paths or
   hostnames before sharing. On Android export opens the system share sheet. In
   the Web UI, diagnostics request a redacted, bounded excerpt from the server
   log via the authenticated RPC (`RSTERM_LOG_DIR` or `<config>/logs` on the
   server); if no readable log exists the report says so.
4. Check logs at `<config>/logs/rsterm.log` (or `$RSTERM_LOG_DIR/rsterm.log`
   when `RSTERM_LOG_DIR` is set; see
   [data-and-backup.md](data-and-backup.md) for paths).
5. For bugs, open an issue with the bug template and include steps, expected vs
   actual, version/platform, and redacted diagnostics. Never include passwords,
   private keys, tokens, or full private config.

## Startup / database

- **"Database is already in use by another process"**: another RsTerminal
  instance (main window/editor/server) holds `app.db.lock`. Close the other process (for example another server using the same
  `rsterminal-server` directory, or an editor sharing the desktop directory),
  then restart. A default desktop and server installation use separate config
  directories and can run together.
- **Encrypted database asks for password / cannot unlock**: enter the database
  password. If `db.key` was removed, auto-unlock is unavailable. A wrong
  password or corrupted `app.db` fails closed; restore a backup. See
  [data-and-backup.md](data-and-backup.md) — the password cannot be recovered.
- **"RsTerminal is already running" on launch**: only one primary app window
  may run for a config directory. Switch to the existing window or close it
  before starting again. Detached editor windows and `rsterm-server` are not
  blocked by this main-window lock.
- **App fails after upgrade with corrupt database**: check for `app.db.bak-*`
  or `prefs.json.corrupt-*` in the config directory and logs. Keep a copy of
  the config directory before retrying.
- **Settings not saving / app writes to wrong place**: verify
  `XDG_CONFIG_HOME` (Linux/Web server) and permissions on the config directory;
  About → Runtime shows the active path.

## Terminal / UI

- **Terminal input or IME candidate window misplaced**: check Settings →
  Terminal profile/input behavior; try switching input mode (pointer/touch) in
  Settings → General. Linux/Wayland vs X11 and desktop input method framework
  matter; include your desktop/IME when reporting.
- **Text looks clipped or UI too large/small**: adjust system text scale or
  window size; the app clamps text scaling to 0.8–2.0 and scales down below its
  minimum desktop window size. For terminal font size use Terminal zoom
  (`Ctrl+=`/`Ctrl+-`) or profile settings.
- **Native title bar/controls appear**: custom desktop window setup fell back
  to the system title bar; this can happen if the window manager disallows the
  customization. The app remains usable.
- **Copy/paste issues**: terminal uses `Ctrl+Shift+C/V` by default; file manager
  uses `Ctrl+C/X/V` within its scope. Check shortcut overrides in Settings →
  Shortcuts. Multi-line paste may ask for confirmation.

## Memory usage

- **High memory usage / checking caches**: open **Settings → About → Memory diagnostics** and press
  refresh to inspect terminal history/images, frame caches, file/editor caches,
  connection queues, Web server projections and client UI caches. Per-session
  rows are sorted by estimated retained bytes. Values are estimates; process
  RSS includes runtime/font/graphics overhead and is only shown on Linux/Android.
  Large scrollback is retained in full by design; reduce the profile scrollback
  line count if you need a smaller history. The text editor intentionally keeps
  performance-first caches and does not have a tight memory cap.

## Connections

- **SSH host key prompt**: verify the SHA256 fingerprint out-of-band before
  accepting. A changed key is rejected by design; if the server legitimately
  changed keys, update/remove the old entry in `~/.ssh/known_hosts` after
  verification.
- **SSH authentication fails**: verify user/key/password selection, agent
  (`SSH_AUTH_SOCK`), key passphrase, and `~/.ssh/config`; try importing the host
  from `~/.ssh/config`. For ProxyJump, ensure jump hosts are reachable and
  trusted too.
- **Port forwarding not working**: check the forward rule bind address/port and
  target, server `AllowTcpForwarding`/gateway settings, and local firewall.
  Dynamic forwarding is SOCKS5; non-loopback binds are risky—use only on trusted
  networks.
- **Serial port open fails on Linux**: ensure the device exists and your user is
  in `dialout`/`uucp` or has a udev rule; log out/in after changing groups.
  Verify baud rate and device path (`/dev/ttyUSB0`, `/dev/ttyACM0`, etc.).
- **BLE scan/connect fails**: enable Bluetooth, grant Bluetooth permission (and
  location on Android 11 and below) in Settings → Permissions; on Linux check
  BlueZ/DBus and adapter state. Some BLE devices require pairing or specific
  UART service profiles.

## Files, SFTP and editor

- **SFTP unavailable**: the SSH session may be connected via a server without
  SFTP or the saved connection/profile mapping; reconnect with a saved SSH
  profile. Check logs.
- **Transfer interrupted / retry**: failed uploads/downloads use `.rsterm-part`
  files and can be retried/resumed; ensure enough disk space and permissions at
  the destination. Conflicts can be resolved via skip/rename/overwrite.
- **Editor save conflict / external change**: the built-in editor checks
  size+mtime and prompts when a file changes; external file watchers notify on
  changes. Reload or save deliberately; currently saves are not fully atomic on
  all platforms, so keep backups for critical files.
- **Very large files**: editor supports up to 200 MiB and uses virtual pages;
  highlighting may be truncated for very long lines/pages (status bar shows
  truncation). For larger files use a dedicated external tool.

## Web server

- **Server refuses non-loopback bind without token**: required. Set `--token` or
  `RSTERM_WEB_TOKEN` and use HTTPS via a reverse proxy; `--secure-cookie` for
  HTTPS.
- **403/401 after reverse proxy**: check Host/Origin allowlist (`--allow-host` /
  `RSTERM_WEB_ALLOWED_HOSTS`), token/Cookie exchange (`/?token=...`), and whether
  the proxy strips headers. See [web-deployment.md](../web-deployment.md).
- **Long polls time out / 503**: tune `--max-long-polls`,
  `--max-poll-wait-ms`, reverse proxy read timeouts, and `--max-connections`.
- **Web page connects but static assets stale**: ensure `--web-dir` points to
  the matching Flutter web build; ETag/304 caching is supported.

## Updates and build/CI

- **"Could not check for updates"**: offline/blocked GitHub, rate limit, or an
  invalid/oversized release response. Such failures are reported explicitly
  instead of claiming the app is up to date. Update checks are optional and
  never required for normal use; manual retry works in About. Startup checks
  are off unless you enabled them.
- **Android release build fails: signing not configured**: expected fail-closed
  behavior. Configure `flutter/android/signing.properties` (ignored by git) or
  the four `RSTERM_ANDROID_*` environment variables / CI Secrets; see
  [release-process.md](../release-process.md). Debug/PR CI APKs are debug-signed
  and named `*-debug.apk`.
- **Package verification**: verify `SHA256SUMS`. GPG/Windows signatures may be
  absent while signing infrastructure is being set up; see
  [release-process.md](../release-process.md) and [SECURITY.md](../../SECURITY.md).

## Diagnostics privacy

Exported diagnostics automatically redact common secret patterns (prefixed
env vars such as `SSH_PASSWORD`, quoted/multi-word assignment values, PEM
private key blocks, authorization headers and CLI `--token`/`--api-key` flags),
but logs can contain local paths, usernames, hostnames, or terminal titles.
Always review before sharing. Web browser diagnostics include a redacted
server log excerpt fetched over the authenticated RPC when the server log is
readable; verify the server's `RSTERM_LOG_DIR` / log permissions if the report
shows no excerpt.
