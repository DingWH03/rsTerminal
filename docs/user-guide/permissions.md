# Permissions and Privacy

RsTerminal only asks for permissions needed by the features you use. There is
no telemetry, analytics, advertising, or account system. See
[PRIVACY.md](../../PRIVACY.md) for network behavior and data handling.

## Android permissions

Open **Settings → Permissions** (Android only) to see grant status, read the
reason and impact for each item, and tap a row to request access or open the
relevant system screen. You can also manage permissions in Android system
Settings → Apps → RsTerminal.

| Permission item | Used for | If denied / not allowed |
|-----------------|----------|-------------------------|
| **Notifications** (`POST_NOTIFICATIONS` on Android 13+) | Command-completion alerts and the persistent background-session status notification | Notifications are not shown; terminal sessions still run |
| **Background running** (Ignore battery optimizations) | Keep terminal sessions and network connections alive after switching to background | Android may pause or kill network sessions in background |
| **Full storage access** (`MANAGE_EXTERNAL_STORAGE` on Android 11+, legacy read/write on older versions) | File manager browsing/managing shared storage | File manager is limited to app-private storage; shared storage not browsable |
| **Bluetooth** (`BLUETOOTH_SCAN`/`BLUETOOTH_CONNECT` on Android 12+; legacy Bluetooth + location on Android 11 and below) | Scan and connect BLE UART devices | BLE scanning/connections unavailable; other connection types unaffected |

Additional manifest permissions are not user-facing runtime prompts:

- `INTERNET` — required for SSH/SFTP/Web/update checks and normal networking.
- `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_SPECIAL_USE`, `WAKE_LOCK` — keep
  active terminal sessions/background notification running.
- `ACCESS_FINE_LOCATION` (max SDK 30) — required by Android for BLE scanning on
  Android 11 and below; Bluetooth scanning on Android 12+ requests
  `neverForLocation`.
- Storage read/write legacy permissions (bounded by Android version) support
  older Android releases.

RsTerminal does **not** request contacts, camera, microphone, SMS, call logs,
or analytics permissions. For BLE, only select the device you connect to; no
scan results are uploaded.

## Desktop permissions

Desktop builds run with your normal user account:

- **Files**: file manager/editor access files as your user (subject to OS file
  permissions). No elevation/root helper is installed.
- **Terminal**: local terminal starts your shell with your environment and user
  permissions.
- **Network**: SSH/SFTP/port forwarding connect to hosts you configure; update
  checks (if enabled) contact GitHub only.
- **Serial**: on Linux your user usually needs membership in `dialout`/`uucp`
  (or a udev rule) to open serial devices; on Windows use the COM port path.
- **BLE**: relies on OS Bluetooth stack (BlueZ/DBus on Linux, Windows Bluetooth,
  Android permissions above). Some Linux setups require Bluetooth/DBus
  permissions for your user.
- **External links/opening files**: only triggered by explicit user action;
  terminal OSC links show a warning before opening. Android opens allowed
  `http`/`https`/`mailto` links with the system browser Intent; the Web UI opens
  a new browser tab/window instead of launching anything on the server.

## macOS / iOS

Not officially supported; no permissions/policy is documented for these
platforms. See [SUPPORT.md](../../SUPPORT.md).

## Web server (`rsterm-server`)

The server itself runs with the permissions of the user/container you deploy;
anyone with access to its HTTP endpoint can control sessions. Protect it with
`--token`/`RSTERM_WEB_TOKEN` and HTTPS reverse proxy, restrict network access,
and never expose unauthenticated non-loopback binds. See
[web-deployment.md](../web-deployment.md).
