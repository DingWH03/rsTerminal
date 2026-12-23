# rsTerminal

Multi-protocol terminal emulator with **local PTY, SSH, serial, BLE**, and an
integrated dual-pane file manager.

The application is now a **Rust core + Flutter front-end**:

- `crates/` — UI-independent runtime: terminal emulation, connections, SFTP,
  SQLite persistence, remote metrics.
- `flutter/` — Material 3 Flutter app using `flutter_rust_bridge` 2.x.
- `docs/architecture-flutter-migration.md` — architecture and long-term goals.
- `docs/parity-plan.md` — feature matrix, acceptance criteria and release gates.

The legacy egui front-end has been removed.

## Run (Linux desktop)

Using the shared Flutter/Rust container environment:

```bash
cd /home/dwh/code/rust/rsterm
./packaging/dev/build-flutter.sh run
```

Build and launch manually:

```bash
./packaging/dev/build-flutter.sh linux debug
./flutter/build/linux/x64/debug/bundle/rsterm
```

Release:

```bash
./packaging/dev/build-flutter.sh linux release
```

## Android

```bash
./packaging/dev/build-flutter.sh apk release
```

APKs are written under `flutter/build/app/outputs/flutter-apk/`.

```bash
adb install -r flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

## Windows

Build the Flutter Windows bundle and package it as an installer and portable
builds:

```powershell
cd flutter
flutter --no-version-check pub get
flutter --no-version-check build windows --release
cd ..
pwsh ./packaging/windows/build-windows.ps1
```

Outputs under `dist/`:

- `rsTerminal_<version>_windows-x64-setup.exe` — Inno Setup installer
- `rsTerminal_<version>_windows-x64-portable.exe` — single-file portable launcher
- `rsTerminal_<version>_windows-x64-portable.zip` — portable folder archive with `data/` preserved

## Web UI (Linux server)

The browser client is the same Flutter application compiled to web and served
by a headless Rust server. Multiple browser tabs share all terminal, file
manager and editor sessions.

```bash
./packaging/web/build-linux-server.sh
./packaging/web/build-linux-server-appimage.sh

# Run from dist/rsTerminal-web-<version>-linux-x86_64/
./rsterm-server --bind 127.0.0.1:7337
# Open http://127.0.0.1:7337/ in a browser
```

Outputs under `dist/`:

- `rsTerminal-web-<version>-linux-x86_64/` — unpacked server bundle
- `rsTerminal-web_<version>_linux-x64.tar.gz` — portable server archive
- `rsTerminal-web-server_<version>_linux-x86_64.AppImage` — server AppImage

For a local development web build:

```bash
cd flutter
flutter --no-version-check build web -t lib/main_web.dart --release --no-wasm-dry-run --no-web-resources-cdn
../target/release/rsterm-server --web-dir build/web
```

## Logging

Logs are persisted with size/count rotation and age-based cleanup under the
platform config directory (`logs/rsterm.log`). Debug builds default to `debug`
level and console output; release builds default to `info` level. Environment
overrides: `RSTERM_LOG_LEVEL` (`error|warn|info|debug|trace`), `RSTERM_LOG_DIR`,
`RSTERM_LOG_CONSOLE`, `RSTERM_LOG_MAX_BYTES`, `RSTERM_LOG_MAX_FILES`,
`RSTERM_LOG_MAX_AGE_DAYS`. Flutter UI, the standalone editor IPC and the web
server all forward into the same Rust logger.

## AppImage and Arch Linux package

Build the Flutter Linux release bundle first, then package it:

```bash
./packaging/dev/build-flutter.sh linux release
./packaging/linux/build-tarball.sh x64
./packaging/linux/build-appimage.sh x64
./packaging/linux/build-arch.sh x64 x86_64
```

Outputs under `dist/`:

- `rsTerminal_<version>_linux-x64.tar.gz` — portable folder archive
- `rsTerminal_<version>_linux-x86_64.AppImage` — AppImage
- `rsterm-<version>-1-x86_64.pkg.tar.zst` — Arch Linux package

Arch package install:

```bash
sudo pacman -U dist/rsterm-<version>-1-x86_64.pkg.tar.zst
```

## Debian package

Build the Flutter Linux bundle first, then package it:

```bash
./packaging/dev/build-flutter.sh linux release
./packaging/linux/build-deb.sh amd64 x64
```

Output: `dist/rsTerminal_<version>-1_<arch>.deb`

## Version management

The single version source is the root `VERSION` file:

```bash
./scripts/set-version.sh 1.1.0     # sync Cargo.toml and Flutter pubspecs
./scripts/check-version.sh         # verify all version files agree
./scripts/check-version.sh v1.1.0  # also verify a release tag
```

`flutter/rust/Cargo.toml` inherits `version.workspace = true`; packaging scripts
read `VERSION` directly.

## Rust core checks

```bash
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo test --workspace
RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps
```

Rust documentation lives alongside the code: crate/module docs use `//!`,
public APIs and DTOs use `///`, and `rsterm-logging` enables
`#![warn(missing_docs)]` to keep its public surface documented.

## Flutter checks

```bash
cd flutter
flutter --no-version-check pub get
flutter analyze
flutter test
```

Regenerate FRB bindings only after changing `flutter/rust/src/api/*.rs`
(requires `cargo install cargo-expand`):

```bash
cd flutter
flutter_rust_bridge_codegen generate
```
