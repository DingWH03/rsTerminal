# Data, Backup, Restore and Reset

RsTerminal stores everything locally; there is no cloud sync. The exact config
directory is shown in **Settings → About → Runtime**.

## Where data lives

| Platform | Config directory | Notes |
|----------|------------------|-------|
| Linux desktop | `$XDG_CONFIG_HOME/rsterminal` or `~/.config/rsterminal` | XDG path; used by local app and Rust core |
| Windows desktop | `%APPDATA%\rsTerminal\rsTerminal\config` | Roaming AppData |
| Android | App-private support directory + `/config` | Managed by Android app sandbox; shown in About |
| Web server | `$XDG_CONFIG_HOME/rsterminal-server` or `~/.config/rsterminal-server` | Independent from the desktop directory, so both can run; override with `XDG_CONFIG_HOME` in systemd/container |

Inside the config directory:

| Path | Contents |
|------|----------|
| `prefs.json` | UI/behavior preferences (language, theme, layout, update-check choice, shortcuts) |
| `app.db` | SQLite database: connections, terminal profiles, users, commands, SSH keys, saved credentials (plain or encrypted) |
| `app.db.lock` | Cross-process single-writer lock (empty file; do not copy while locked) |
| `app.instance.lock` | Main application single-instance lock (empty file; prevents a second main window) |
| `db.meta.json` | Present when database encryption is enabled: Argon2id salt + wrapped data key metadata (no plaintext key) |
| `db.key` | Optional auto-unlock key for encrypted database (permission-restricted local file) |
| `logs/rsterm.log` + rotated logs | Diagnostic logs (size/count/age rotated; no passwords/tokens intentionally logged) |
| `editor-ipc.json` | Local IPC endpoint for the standalone editor (transient/security token; local desktop only) |
| `diagnostics/` | Files you explicitly export from Settings → About |
| `prefs.json.corrupt-*`, `app.db.bak-*` | Automatic quarantine/backup files if corruption/migration occurs |

SSH-related files outside the config directory:

- `~/.ssh/known_hosts` (Windows: `%USERPROFILE%\.ssh\known_hosts`; Android: app
  sandbox `.ssh/known_hosts`) — trusted host keys; override with
  `RSTERM_KNOWN_HOSTS`.
- `~/.ssh/config` — read when importing hosts.
- `~/.ssh/` keys — used for discovery/auth; exported keys are written there
  only when you request it. Imported/generated keys stored in RsTerminal live
  in `app.db` (encrypted if database encryption is on).

## Backup

1. Close RsTerminal (and any standalone editor window) so the database is
   flushed and the process lock is released. For `rsterm-server`, stop the
   service.
2. Copy the entire config directory to a safe location. At minimum copy
   `prefs.json` and `app.db`; if database encryption is enabled also copy
   `db.meta.json` and `db.key` (or keep the password and skip `db.key`).
3. Back up `~/.ssh/known_hosts` and any external key files separately if you
   want to keep trust/auth state.
4. Treat backups as sensitive: `app.db` may contain saved passwords/private
   keys, and `db.key` allows automatic unlock of an encrypted database.

## Restore

1. Close RsTerminal / stop the server.
2. Move the existing config directory aside (do not overwrite blindly).
3. Copy the backed-up files into the config directory with the same filenames.
   On Unix, keep private permissions (`chmod 600` for database/key files is a
   good practice; app creates them with restricted permissions).
4. Start the app. If the backup was encrypted without `db.key`, have the
   database password ready to unlock it.

## Reset

Close the app first. You can reset selectively:

- **Preferences only**: delete `prefs.json` (and corrupt quarantine copies) to
  return to defaults. Connections/users/keys remain.
- **Everything including connections/users/keys**: delete the whole config
  directory (or on Android use system Settings → Apps → RsTerminal → Storage →
  Clear storage). This does not remove files you created elsewhere or
  `~/.ssh` entries.
- **Database only**: delete `app.db`, `app.db.lock`, `db.meta.json`, and
  `db.key`; keep `prefs.json` if you want to retain UI settings.
- **Web server**: remove the config directory configured for the service
  (`XDG_CONFIG_HOME`), not the system user's unrelated files.

## Database encryption and forgotten password

Settings → General → Database encryption lets you set/change/disable a password.
When enabled, `app.db` is stored as an AES-256-GCM encrypted blob; the data key
is wrapped with a key derived from your password via Argon2id. The local
`db.key` file allows automatic unlock on this device as a convenience; if the
key file is unavailable, you must enter the password.

- The password is **not** recoverable from the project or GitHub.
- If the app still auto-unlocks with `db.key` but you forgot the password, you
  can keep using the data, but changing/disabling encryption requires the
  current password. If you cannot provide it, restore a backup or reset the
  database files (saved connections/users/keys are lost).
- If the encrypted database cannot be unlocked, the app fails closed rather than
  overwriting it; back up the config directory before attempting repairs.

## Logs and diagnostics

- Logs live in `<config>/logs/rsterm.log` (or `$RSTERM_LOG_DIR/rsterm.log`
  when `RSTERM_LOG_DIR` is set); configure via `RSTERM_LOG_DIR`,
  `RSTERM_LOG_LEVEL`, `RSTERM_LOG_CONSOLE`, `RSTERM_LOG_MAX_BYTES`,
  `RSTERM_LOG_MAX_FILES`, `RSTERM_LOG_MAX_AGE_DAYS`. About → Runtime and
  diagnostics show the resolved path.
- **Settings → About → Diagnostics** can copy a report or export a `.txt` file
  under `<config>/diagnostics/` (on Unix the directory is 0700 and the file
  0600; repeated exports get unique names). It includes version/platform/paths/
  preference flags and a recent log excerpt with prefixed env secrets, quoted/
  multi-word values, PEM private keys and CLI token flags redacted; review
  before posting publicly (hostnames/usernames/paths may remain).
- On Android, exporting opens the system share sheet so the file can be sent to
  an app you choose instead of being left in inaccessible app-private storage.
- In the Web UI, diagnostics request a redacted, bounded excerpt from the
  server log over the authenticated RPC; it follows the server's
  `RSTERM_LOG_DIR` or `<config>/logs/rsterm.log`. If the file is missing,
  empty, or unreadable the report notes that no excerpt is available; check
  the server log directory and permissions on the server host. Review the
  excerpt before sharing because paths, usernames, or hostnames may remain.
