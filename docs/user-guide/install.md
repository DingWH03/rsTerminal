# Install, Upgrade and Uninstall

> **Do not download v1.3.2 or v1.3.3:** they contain a critical startup
> regression (no window/UI on desktop and Android). Use **v1.3.4 or newer**.
> The old releases are kept for history only.

Official downloads are published on the
[GitHub Releases page](https://github.com/DingWH03/rsterm/releases). Release
assets include `SHA256SUMS`; verify checksums whenever possible.
`SHA256SUMS.asc` (GPG) and Windows Authenticode signatures may be absent when
signing keys are not configured — see [release-process.md](../release-process.md)
for the current signing status.

## Linux x64

### AppImage (portable, recommended)

```bash
chmod +x rsTerminal_<version>_linux-x86_64.AppImage
./rsTerminal_<version>_linux-x86_64.AppImage
```

If FUSE is unavailable, extract and run:

```bash
./rsTerminal_<version>_linux-x86_64.AppImage --appimage-extract-and-run
```

Optional desktop integration: install `librsvg2-common`/`fuse2` if your
distribution needs them for AppImage integration. The AppImage contains the
Flutter bundle; no installation into system directories is required.

### Portable tarball

```bash
tar -xzf rsTerminal_<version>_linux-x64.tar.gz
cd rsTerminal
./rsterm
```

The folder also includes `rsTerminal-editor` and desktop files; `LICENSE` and
`THIRD_PARTY_NOTICES.md` ship alongside.

### Debian/Ubuntu (`.deb`)

```bash
sudo apt install ./rsTerminal_<version>-1_amd64.deb
# or: sudo dpkg -i rsTerminal_<version>-1_amd64.deb && sudo apt -f install
```

The package installs `/usr/bin/rsTerminal`, `/usr/bin/rsTerminal-editor`,
`/usr/lib/rsTerminal/`, desktop entries, and notices under
`/usr/share/doc/rsterm/`. Dependencies include GTK 3, GL/EGL, ALSA, udev, and
xkbcommon (declared in the package metadata).

### Arch Linux

```bash
sudo pacman -U rsterm-<version>-1-x86_64.pkg.tar.zst
```

Installs under `/usr/lib/rsTerminal/` with launchers in `/usr/bin/` and
licenses/notices under `/usr/share/licenses/rsterm/`.

### Fedora/openSUSE/RHEL (RPM)

```bash
sudo dnf install ./rsterm-<version>-1.x86_64.rpm
# openSUSE: sudo zypper install ./rsterm-<version>-1.x86_64.rpm
```

### Linux runtime requirements

- x86_64 Linux with a desktop environment supporting GTK 3/Flutter (X11 or
  XWayland; Wayland runs through the Flutter GTK backend).
- System libraries: GTK 3, GLib, EGL/GLES, ALSA, udev, xkbcommon (and Wayland
  libraries where applicable). Exact package names vary by distribution.
- Serial devices: your user normally needs membership in `dialout`/`uucp` (or a
  udev rule) to open `/dev/ttyUSB*`/`/dev/ttyACM*` without root.
- BLE on Linux requires BlueZ/DBus and appropriate user permissions; desktop
  Bluetooth support depends on the distribution.
- Local shell: `$SHELL` or `/bin/sh`/`bash`/`zsh` etc.

### Uninstall

- AppImage/tarball: delete the file/folder (and optionally remove config data,
  see [data-and-backup.md](data-and-backup.md)).
- `.deb`: `sudo apt remove rsterm` (add `--purge` if applicable; config in your
  home directory is not removed automatically).
- Arch: `sudo pacman -R rsterm`.
- RPM: `sudo dnf remove rsterm` or `sudo zypper remove rsterm`.

## Windows x64

Assets:

- `rsTerminal_<version>_windows-x64-setup.exe` — Inno Setup installer
  (installs to `Program Files\RsTerminal` by default, optional desktop shortcut
  and Start Menu entry for RsTerminal).
- `rsTerminal_<version>_windows-x64-portable.zip` — extract anywhere and run
  `rsterm.exe`.
- `rsTerminal_<version>_windows-x64-portable.exe` — single-file self-extracting
  portable launcher (7-Zip SFX).

Requirements: 64-bit Windows 10/11 with WebView/Flutter desktop prerequisites
(MSVC runtime DLLs are bundled in release packages). Windows artifacts are
currently **unsigned**, so SmartScreen may warn; verify `SHA256SUMS`.

- The standalone editor on Windows is opened from the main application (it is
  launched with an inherited stdio pipe); there is no separate Start Menu
  editor shortcut in current builds.
- Upgrade: run the newer installer or replace the portable files; your data in
  `%APPDATA%\rsTerminal\rsTerminal\config` is kept.
- Uninstall: use Windows Settings → Apps → RsTerminal, or delete the portable
  folder. Config data is separate; remove it manually if desired.

## Android

Release APKs are split per ABI:

- `app-arm64-v8a-release.apk` — most modern phones/tablets.
- `app-armeabi-v7a-release.apk` — older 32-bit ARM devices.
- `app-x86_64-release.apk` — x86_64 emulators/devices.

Install by enabling installation from the file manager/browser (or
`adb install -r app-arm64-v8a-release.apk`). The app is distributed via GitHub
Releases/sideloading, not through Google Play. Android release APKs are signed
with a release key from CI secrets; debug-signed APKs from pull-request CI are
for testing only.

- Requirements: Android with Bluetooth/storage APIs used by the app; exact
  minimum SDK follows the Flutter project configuration (Android 6+ / API 23+
  is a practical baseline; newer Android versions are recommended for scoped
  storage and Bluetooth permission behavior).
- Upgrade: install the newer APK over the existing app. Starting with `v1.3.0`
  Android releases use a new release signing key, so old `1.2.x` installations
  have no in-place upgrade path: back up what you need, uninstall the old app,
  and install the new APK (uninstalling removes app-private data). Future
  `1.3.x` updates signed with the same key can be installed over the existing
  app. (Test builds are separate from release builds.)
- Uninstall: long-press app icon → App info → Uninstall, or system Settings.
  Uninstalling removes app-private data including saved connections and keys.
- Permissions: see [permissions.md](permissions.md). The app manages notification,
  battery optimization, all-files storage, and Bluetooth permissions from
  Settings → Permissions.

## Web (`rsterm-server`)

Web builds run a headless Rust server (`rsterm-server`) and serve the Flutter
Web UI from a browser. Provided Linux x64 assets:

- `rsTerminal-web_<version>_linux-x64.tar.gz` — unpack, then run
  `./rsterm-server --bind 127.0.0.1:7337`, open `http://127.0.0.1:7337/`.
- `rsTerminal-web-server_<version>_linux-x86_64.AppImage` — run the AppImage with
  the same flags.

Non-loopback binds require an access token:

```bash
./rsterm-server --bind 0.0.0.0:7337 --token "$(openssl rand -hex 24)"
# Open http://host:7337/?token=<token> once; it converts to an HttpOnly cookie.
```

For HTTPS reverse proxy, `--secure-cookie`/`RSTERM_WEB_SECURE_COOKIE=1`,
systemd, containers, and host allowlists, read
[web-deployment.md](../web-deployment.md). The server stores data in the
running user's `rsterminal-server` config directory (separate from the desktop
`rsterminal` directory; set `XDG_CONFIG_HOME` for service isolation).

Upgrade: stop the server, replace the binary/web bundle (keep the config
directory), start again. Uninstall: stop service and delete the bundle;
optionally delete its config directory.

## Build from source (optional)

Developers can build locally or via the container helper; see
[CONTRIBUTING.md](../../CONTRIBUTING.md) and [development.md](../development.md).
The Rust toolchain is rolling latest stable (not pinned); Flutter 3.50.3 is used
by CI. Release Android APKs require signing secrets; see
[release-process.md](../release-process.md).
