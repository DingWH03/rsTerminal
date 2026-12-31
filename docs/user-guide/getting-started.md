# Getting Started

## First launch

- If an encrypted database is enabled, you may be asked for the database
  password before the app opens (automatic unlock uses `db.key` when available;
  see [data-and-backup.md](data-and-backup.md)).
- On first launch, RsTerminal asks whether to enable **startup update checks**.
  Nothing is sent until you choose **Enable update checks**; you can change it
  later in Settings → General. See [PRIVACY.md](../../PRIVACY.md).
- The Home page shows quick actions: Local Terminal, File Manager, New
  Connection, and saved connections/recent sessions.

## Main window

- **Sidebar** (left on wide windows, drawer on narrow/mobile): Home, Active
  sessions, Connections, Commands, Files, and Monitor. Custom icons indicate the
  current tab; tabs switch with a short horizontal fade/slide (reduced when the
  system asks for reduced motion).
- **Workspace**: active terminal/file manager/editor sessions. The title bar
  toggles the task switcher; `Ctrl+Shift+P` also opens it.
- **Status toasts**: brief feedback appears as a translucent top-center toast
  (copied, saved, warnings), not over the terminal input area.
- **Settings** (`Ctrl+,`): General, Appearance, Shortcuts, Terminal, Users, and
  About. The standalone editor has its own settings entry.

## Local terminal

Click **Local Terminal** or use `Ctrl+Shift+T`. It starts your default shell
(`$SHELL`, or the platform default) in your home directory. Terminal profiles
and colors are under Settings → Terminal; keyboard, IME, paste, search
(`Ctrl+Shift+F`, `F3`/`Shift+F3` to cycle matches), URL links, and mouse
reporting are supported. `Shift+PageUp`/`Shift+PageDown` scroll the scrollback
one page. Plain terminal text can be colored automatically to make command
output and logs easier to read; only new output is colored after enabling.
You can turn this off under Settings → Terminal → Terminal behavior if you
prefer plain text. The same section also has separate switches to confirm
before copying (OSC 52 clipboard requests) and before pasting multiple lines. On
touch devices the on-screen keyboard opens in the compact Function Keys
layout by default; switching to the full on-screen keyboard suppresses the
system IME, so switch back to Function Keys when you need the system IME again.
Resize the window or sidebar to reflow the terminal.

## Connections

Open **Connections** → **New** (or the Home **New Connection** action). Types:

- **Local**: custom shell/working directory and environment variables.
- **SSH**: host, port, user, auth (saved user with password/key, SSH agent,
  default `~/.ssh` keys, keyboard-interactive), optional proxy jump chain,
  environment variables, and port forwards.
- **Serial**: device path/COM port and baud rate.
- **BLE**: scan/select a BLE UART device (Android Bluetooth permissions needed;
  see [permissions.md](permissions.md)).

Advanced options (environment variables and port forwarding) are collapsed by
default in the connection editor. For SSH, you can import hosts from
`~/.ssh/config` using the import button. Saved secrets are stored in the local
database; configure Users/SSH keys in Settings → Users.

### SSH host keys and forwarding

- First connection to an unknown host shows a fingerprint dialog. Verify the
  SHA256 fingerprint out-of-band before trusting; accepting writes the key to
  `~/.ssh/known_hosts` (Android: app sandbox `.ssh/known_hosts`).
- A changed host key is rejected with a warning; investigate before editing
  `known_hosts`.
- ProxyJump accepts saved connection names or `[user@]host[:port]` chains
  (comma-separated). Port forwarding supports local (`-L`), remote (`-R`), and
  SOCKS5 dynamic (`-D`) rules.
- Command snippets can be saved under Commands and inserted/run from the
  sidebar.

## File manager and SFTP

Open **File Manager** for local dual-pane browsing, or connect via SSH and open
a session's files/SFTP side panel. Features: dual panes, list/details/grid
views, sorting/filter, recursive search, hidden files, drag and drop, system
clipboard, file properties/permissions/owner editing, and a transfer queue with
retry/resume, conflict choices (skip/rename/overwrite), and up to 4 concurrent
transfers. On Windows, dragging regular remote files to Explorer or another app
streams them directly to the target instead of materializing a full temporary
copy; other platforms and remote directories fall back to a local temporary
copy whose lifetime is bound to the source session and is cleaned up only when
that session closes (not when the drag ends or the file page is switched or
destroyed). Closing the source session while the target is still copying
(direct stream or temporary copy) interrupts the copy, so wait for it to
finish first. In pointer mode use right-click for file menus and drag rows to
drag files or folders; in touch mode swipe to scroll and long-press for the bottom action
sheet. The sidebar file panel menu supports open, rename, delete, copy path and
properties; double-click its path bar to edit the path, and use the more menu
to copy the current path or open the full file manager. Paths and names are
validated against traversal; remote file operations require an SSH/SFTP
connection.

## Built-in text editor

Open text files in the built-in editor (Settings → General chooses internal vs
external default app, remembered per session). It handles large logs/files
using 2 MiB pages and virtualized views, supports wrapping, page navigation,
search (current page/all pages), syntax highlighting, conflict prompting, and
standalone editor windows/processes. See [architecture.md](../architecture.md)
for limits (currently files up to 200 MiB).

## Monitor and host metrics

The Monitor sidebar/page and terminal status bar show CPU, memory, network
rates, uptime, and disks for local and SSH sessions. Remote metrics require the
SSH status agent; network/disk sampling is periodic (round about 1s/60s).
Serial/BLE sessions have no host metrics or filesystem.

## Settings highlights

- **General**: language, input mode (pointer/touch), update checks, remote file
  monitoring, internal/external file opening, database encryption, editor
  settings, Android Permissions.
- **Appearance**: UI theme, file manager view/layout, terminal profiles.
- **Shortcuts**: view/edit/disable/reset keyboard shortcuts.
- **Terminal**: terminal profiles (fonts, colors, cursor, scrollback, bell,
  wrapping, keyboard/mouse behavior).
- **Users**: saved SSH auth users and SSH keys.
- **About**: version/platform, update check, links, open-source licenses,
  diagnostics (copy/export), runtime paths/capabilities.

## Updates and privacy

Startup update checks are opt-in and only request public release information
from GitHub; see [PRIVACY.md](../../PRIVACY.md). Manual checks from About work
regardless of the startup setting. RsTerminal never auto-downloads or installs
updates.
