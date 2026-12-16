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
./packaging/build-flutter.sh run
```

Build and launch manually:

```bash
./packaging/build-flutter.sh linux debug
./flutter/build/linux/x64/debug/bundle/rsterm
```

Release:

```bash
./packaging/build-flutter.sh linux release
```

## Android

```bash
./packaging/build-flutter.sh apk release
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
pwsh ./packaging/build-windows.ps1
```

Outputs under `dist/`:

- `rsTerminal_<version>_windows-x64_setup.exe` — Inno Setup installer
- `rsTerminal_<version>_windows-x64-portable.exe` — single-file portable launcher
- `rsTerminal_<version>_windows-x64-portable.zip` — portable folder archive with `data/` preserved

## AppImage and Arch Linux package

Build the Flutter Linux release bundle first, then package it:

```bash
./packaging/build-flutter.sh linux release
./packaging/build-flutter-linux-tarball.sh x64
./packaging/build-flutter-appimage.sh x64
./packaging/build-flutter-arch.sh x64 x86_64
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
./packaging/build-flutter.sh linux release
./packaging/build-flutter-deb.sh amd64 x64
```

Output: `dist/rsTerminal_<version>-1_<arch>.deb`

## Rust core checks

```bash
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo test --workspace
```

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
