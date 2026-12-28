# Privacy and Network Access

RsTerminal is a local-first application. There are **no accounts, no
telemetry, no analytics, no crash reporting, and no advertising SDKs**.

This document describes every network access and local data store we are aware
of in the current release line (`1.3.x`). For step-by-step data locations and
backup instructions, see [docs/user-guide/data-and-backup.md](docs/user-guide/data-and-backup.md).

## Where data is stored

All settings, saved connections, users, SSH keys, command snippets, logs, and
optional database encryption metadata stay on your machine (or on the server
you deploy `rsterm-server` on):

- `prefs.json` — UI/behavior preferences.
- `app.db` — SQLite database containing connections, profiles, users, commands,
  and SSH key material (passwords/private keys are stored in this local
  database; use database encryption if you need at-rest protection).
- `db.meta.json`, `db.key` — optional database-encryption metadata and the
  local auto-unlock key when encryption is enabled.
- `logs/rsterm.log` (plus rotated logs) — local diagnostic logs with size/count
  and age cleanup.
- `diagnostics/` — files you explicitly export from Settings → About.
- `~/.ssh/known_hosts` (or `%USERPROFILE%\.ssh\known_hosts` on Windows, or the
  app sandbox `.ssh/known_hosts` on Android) — trusted SSH host keys; override
  with `RSTERM_KNOWN_HOSTS`.
- Imported/exported SSH key files under `~/.ssh/` when you explicitly import or
  export them.

Exact paths per platform are listed in the user guide and shown in Settings →
About → Runtime. The Web server stores data in the config directory of its
running user (configure `XDG_CONFIG_HOME` to isolate it).

## Update checks (opt-in)

On first launch RsTerminal asks whether update checks are allowed. Startup
update checks are **off unless you enable them** (or had already enabled them
in an older version). The setting is under **Settings → General → Check for
updates on startup**; the About page can always perform a manual check.

When enabled (or when you press **Check for updates**):

- RsTerminal sends an HTTPS request to GitHub's public Releases API:
  `https://api.github.com/repos/DingWH03/rsTerminal/releases/latest`.
- GitHub receives standard request metadata such as your IP address and HTTP
  headers, including `User-Agent: RsTerminal` and `Accept: application/vnd.github+json`.
- The response is used only to compare version numbers and show a link to the
  release page; RsTerminal does not download or execute updates automatically
  and does not send usage data.
- No identifier is generated or stored for update checks.

Disable startup checks at any time in Settings → General; no update request is
made at startup when disabled.

## Connections and file transfer

- **SSH/SFTP/ProxyJump/port forwarding**: connects directly from your device to
  the hosts you configure, authenticates with credentials/keys you provide, and
  transfers files only when you ask. Credentials are not sent anywhere else.
- **Serial/BLE**: talks to local devices you select. Bluetooth scanning requires
  Android Bluetooth permissions; on Android 11 and lower it also requires
  location permission for BLE scan results.
- **Local terminal/editor/file manager**: accesses files on the local machine
  with your user permissions. Opening a terminal link or external URL launches
  the system handler only after user action (OSC links show a warning first).
  In the Web UI, links open a new browser tab/window instead of running a
  handler on the server; on Android they use the system browser Intent and
  only allow `http`, `https` and `mailto` schemes.
- **Web server (`rsterm-server`)**: serves the Flutter UI and JSON-RPC API over
  your configured bind address. Authentication tokens/Cookies are described in
  [docs/web-deployment.md](docs/web-deployment.md). Connections to the server
  carry your terminal/file data between your browser and the server; deploy it
  behind HTTPS and do not expose it publicly without a token and access
  controls. Server logs may record basic lifecycle/error events but not
  passwords or tokens.

## Logs and diagnostics

- Local logs help troubleshoot failures and are stored in the config directory
  with rotation and age-based cleanup. RsTerminal avoids logging passwords,
  tokens, and private key material.
- **Diagnostics** (copy/export from Settings → About) include app version,
  platform, resolved log path, capability flags, preference flags, and a
  bounded recent log excerpt redacted by Rust before reaching the UI, covering
  prefixed environment variables, quoted/multi-word values, authorization
  headers, PEM private key blocks and CLI token flags. Logs may still contain
  hostnames, usernames, or local paths; review diagnostics before sharing them
  publicly.
- Exported diagnostics files are restricted to the current user on Unix
  (directory 0700, file 0600) and never overwrite an existing export; Android
  exports open the system share sheet so you choose where to send the file.
- In the **Web UI**, diagnostics request the same redacted, bounded log excerpt
  from `rsterm-server` over the authenticated RPC, and display the log path
  resolved on the server host (including `RSTERM_LOG_DIR` when set). If the
  server log is missing, empty, or unreadable, the report states that no
  excerpt is available. Review the excerpt before sharing because paths,
  usernames, or hostnames may remain.
- Set `RSTERM_LOG_LEVEL` / `RSTERM_LOG_DIR` to control logging if needed. On Web
  deployments these variables configure the server process.

## Children's privacy

RsTerminal does not knowingly collect personal information from anyone,
including children.

## Changes

If network behavior or data handling changes, we will update this document and
the release notes. Questions about privacy can be raised in the issue tracker
(without posting secrets or personal data).
