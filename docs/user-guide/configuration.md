# Configuration Reference

RsTerminal keeps its settings and data in local files. Most options are edited
inside the app; this page lists where they live and which environment variables
are supported for diagnostics, automation, and `rsterm-server` deployments.

## 1. Configuration directory

The exact path is shown in **Settings → About → Runtime**.

| Platform | Default config directory |
|----------|--------------------------|
| Linux desktop | `$XDG_CONFIG_HOME/rsterminal` or `~/.config/rsterminal` |
| Linux Web server (`rsterm-server`) | `$XDG_CONFIG_HOME/rsterminal-server` or `~/.config/rsterminal-server` |
| Windows desktop | `%APPDATA%\rsTerminal\rsTerminal\config` |
| Android | App-private support directory `/config` (shown in About) |

Key files inside the config directory:

| File | Purpose |
|------|---------|
| `prefs.json` | Language, theme, layout, update-check choice, shortcuts, terminal/file/editor preferences |
| `app.db` | SQLite database: connections, terminal profiles, auth users, commands, SSH keys and credentials |
| `db.meta.json` | Present when database encryption is enabled: password-salt/key metadata |
| `db.key` | Optional local auto-unlock key for the encrypted database |
| `app.db.lock` | Cross-process single-writer lock; do not copy while the app is running |
| `app.instance.lock` | Main application single-instance lock; held while a desktop/mobile app window is running |
| `logs/rsterm.log` | Diagnostic log (rotated by size/count/age) |
| `editor-ipc.json` | Local endpoint/token for the standalone desktop editor |
| `diagnostics/` | Diagnostic exports created from Settings → About |

SSH files outside the config directory:

- `~/.ssh/known_hosts` — trusted host keys (override with `RSTERM_KNOWN_HOSTS`).
- `~/.ssh/config` — read when importing SSH hosts.
- `~/.ssh/` key files — read/exported only when you import, discover, or export keys.

Backup, restore and reset steps are in [Data, backup & reset](data-and-backup.md).

## 2. In-app settings

Open **Settings** to change preferences; changes are saved to `prefs.json` and
`app.db` immediately. Common sections include:

- **General**: language, theme, update-check choice, database encryption, text
  open mode.
- **Terminal / Profiles**: default profile, fonts, font size, line spacing,
  scrollback, cursor, palette, auto-highlight and shortcuts.
- **Connections**: saved SSH/local/serial/BLE connections, auth users, SSH keys.
- **Files**: pane layout, view mode, hidden files, drag mode, remote-file
  monitor toggles.
- **Memory**: open **About → Memory diagnostics** (a secondary settings page)
  for live estimates of process RSS, terminal history/images/frame caches, file
  and editor caches, connection queues, Web server caches and client UI caches,
  including per-session usage.
- **About / Permissions**: version, runtime paths, diagnostic export, update
  check and Android permission status.

## 3. Environment variables

### Application and storage

| Variable | Effect |
|----------|--------|
| `XDG_CONFIG_HOME` | Changes the config root on Linux and `rsterm-server` (desktop: `$XDG_CONFIG_HOME/rsterminal`, server: `$XDG_CONFIG_HOME/rsterminal-server`) |
| `RSTERM_KNOWN_HOSTS` | Override path of the SSH `known_hosts` file |
| `RSTERM_DB_PASSWORD` | Unlock password for an encrypted database when starting `rsterm-server` (pass through a secret/restricted environment, not the shell history) |
| `SSH_AUTH_SOCK` | SSH agent socket used for SSH agent authentication on Unix-like systems |
| `SSH_PASSWORD` | Legacy fallback password only when enabled for legacy SSH auth; prefer saving credentials in a protected connection/user profile |

### Logging and diagnostics

| Variable | Effect |
|----------|--------|
| `RSTERM_LOG_LEVEL` | Log verbosity (for example `error`, `warn`, `info`, `debug`) |
| `RSTERM_LOG_DIR` | Directory for `rsterm.log`; the resolved path appears in About/Diagnostics |
| `RSTERM_LOG_CONSOLE` | Enable/disable console log output (`1`/`0`) |
| `RSTERM_LOG_MAX_BYTES` | Rotate when the log reaches this size |
| `RSTERM_LOG_MAX_FILES` | Maximum number of rotated log files kept |
| `RSTERM_LOG_MAX_AGE_DAYS` | Maximum age of rotated log files |

Logs avoid writing passwords/tokens/private keys intentionally, but may still
contain paths, usernames or hostnames; review diagnostics before sharing.

### `rsterm-server` options

CLI flags and their environment equivalents (run `rsterm-server --help` for the
authoritative list):

| CLI flag | Environment variable | Default / notes |
|----------|----------------------|-----------------|
| `--bind` / `-b` | `RSTERM_WEB_BIND` | `127.0.0.1:7337`; non-loopback binds require a token |
| `--token` / `-t` | `RSTERM_WEB_TOKEN` | Required for non-loopback binds; use a high-entropy secret |
| `--web-dir` | `RSTERM_WEB_DIR` | Directory containing the built Web UI assets |
| `--allow-host HOST` | `RSTERM_WEB_ALLOWED_HOSTS` | Extra allowed hostnames (comma-separated in env); may be repeated as flags |
| `--max-connections N` | `RSTERM_WEB_MAX_CONNECTIONS` | Default `128` |
| `--max-long-polls N` | `RSTERM_WEB_MAX_LONG_POLLS` | Default `32`; excess returns HTTP 503 |
| `--max-poll-wait-ms MS` | `RSTERM_WEB_MAX_POLL_WAIT_MS` | Default `30000`, maximum `300000` |
| `--secure-cookie` | `RSTERM_WEB_SECURE_COOKIE` | Set `1`/flag behind HTTPS reverse proxy so the login Cookie has `Secure` |

Deployment examples (reverse proxy, systemd, containers) and security
requirements are in [Web deployment & security](../web-deployment.md).

## 4. Notes

- Invalid/missing preference values fall back to defaults; corrupted preference
  files are quarantined with `.corrupt-*` when detected.
- Do not edit `app.db` while RsTerminal is running; use the app or stop the
  process first.
- Backup/restore details: [Data, backup & reset](data-and-backup.md).
- Diagnostic report contents and privacy: [PRIVACY.md](../../PRIVACY.md).
