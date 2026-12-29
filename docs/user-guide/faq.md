# Frequently Asked Questions

## General

**Where does RsTerminal store my data?**  
In the config directory shown under **Settings → About → Runtime**. See
[Data, backup & reset](data-and-backup.md) and
[Configuration reference](configuration.md) for the file list and paths.

**Does RsTerminal send telemetry or require an account?**  
No. There are no accounts, telemetry, analytics, crash reporting or ads. Startup
update checks are opt-in and asked on first launch; see
[PRIVACY.md](../../PRIVACY.md).

**Which platforms are supported?**  
Linux x64, Windows x64, Android and Web (served from Linux x64). macOS, iOS and
other architectures are not officially built or supported. See
[Platform support](platform-support.md).

**Why are v1.3.2 / v1.3.3 not recommended?**  
Those releases have a startup regression on desktop and Android (the process can
stay running without showing a window). Use **v1.3.4 or newer**; the old release
notes keep the warning for historical assets.

## Connections and terminal

**Which protocol should I choose?**  
Local terminals use a local PTY; SSH connects to remote hosts with host-key
verification; Serial/BLE connect to local devices. Saved connection names are
optional.

**What is shown in the session list/title?**  
The first line is the stable identity: `Name(IP)` for named SSH connections or
`username@host` for unnamed SSH connections. The host comes from the saved
connection configuration, not the local operating system hostname or remote
shell title. The second line shows status, or the working directory when idle,
or the active command/title when busy.

**SSH asks me to confirm a host fingerprint — what should I do?**  
Compare the SHA256 fingerprint with the server's known fingerprint before
accepting. Unknown hosts require confirmation; changed known-host keys are
rejected. See [Troubleshooting](troubleshooting.md) if you changed a server key
intentionally.

**Can I import `~/.ssh/config`?**  
Yes. Host aliases, hostnames, users, ports, identity files and ProxyJump are
imported into saved connections (unencrypted local keys may be imported into
the app database). See [Getting started](getting-started.md).

**Why is the browser/Web connection failing?**  
Check the bind address, token (`--token` or `RSTERM_WEB_TOKEN`), cookie settings
(`--secure-cookie` behind HTTPS) and allowed hosts. See
[Web deployment & security](../web-deployment.md).

## Files, editor and data

**Can I edit large files?**  
Yes. The built-in editor uses paged loading and virtualized views, supports
multi-page search/highlighting and protects unsaved documents on close/exit. See
[Getting started](getting-started.md) for editor usage.

**How do I back up or move to another computer?**  
Stop RsTerminal (and any standalone editor/server), then copy the config
directory. Include `db.meta.json`/`db.key` if database encryption is enabled, or
keep the database password. See [Data, backup & reset](data-and-backup.md).

**I forgot the database password.**  
The project cannot recover it. If local auto-unlock still works you can use the
data, but changing/disabling encryption requires the current password; otherwise
restore a backup or reset the database. See
[Data, backup & reset](data-and-backup.md).

**Are Android release APKs signed?**  
Yes, official release APKs are signed in CI and uploaded to GitHub Releases;
debug CI builds are named `*-debug.apk` and are not release artifacts. Windows
artifacts and GPG signatures are not currently signed — see
[Release process & signing](../release-process.md).

## Troubleshooting

For startup issues, logs, diagnostics, SSH/serial/BLE notes and Web errors, see
[Troubleshooting](troubleshooting.md). When opening an issue, never paste
passwords, private keys, tokens or full private config files.
