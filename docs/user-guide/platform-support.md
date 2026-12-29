# Platform Support

This page summarizes officially built platforms, packages and verification
notes. Version support policy and help channels are in [SUPPORT.md](../../SUPPORT.md).

| Platform | Official support | Packages / how to run | Notes |
|----------|------------------|-----------------------|-------|
| Linux x64 desktop | Yes | AppImage, portable `.tar.gz`, `.deb`, Arch `.pkg.tar.zst`, RPM | Primary Linux x64 target |
| Windows x64 desktop | Yes | Inno Setup installer, portable `.zip`, single-file portable `.exe` | Currently unsigned; Windows runner runtime smoke tested in Release CI |
| Android | Yes | Split APKs: `arm64-v8a`, `armeabi-v7a`, `x86_64` | Sideload via GitHub Releases; release APK signed in CI; app-private storage |
| Web (Linux x64 server) | Yes | `rsterm-server` bundle (`.tar.gz`) and server AppImage | Serves Flutter Web UI; reverse proxy HTTPS recommended |
| macOS / iOS | No | None official | Community experiments welcome but untested/unsupported |
| Linux arm64 / other architectures | No | None official | Packaging scripts target x64; source builds may work but are unsupported |

## Verification status

- **Automated CI**: Rust workspace tests/clippy/doc, Flutter analyze/tests, Web
  build, Linux/Windows/Android build jobs, Android debug APK content checks and
  package/asset validation run in Develop/RC/Master CI.
- **Release workflow**: builds signed Android release APKs and release assets,
  runs runtime smoke tests for Linux bundle/tarball/AppImage/deb, Windows
  bundle/portable zip/installer and Web server tarball/AppImage, then validates
  release assets and `SHA256SUMS`.
- **Manual/device verification**: real Windows desktop/IME, physical Android
  device, BLE/serial hardware and real remote SSH/SFTP/ProxyJump hosts are not
  fully covered by local automated tests; report platform-specific issues with
  diagnostics and reproduction steps.

## Requirements

- **Rust**: rolling latest stable toolchain for building from source.
- **Flutter**: 3.50.3 stable (Dart 3.14.x) for building the UI.
- **Linux desktop runtime**: system libraries required by Flutter GTK runner;
  `.deb`/RPM packages declare runtime dependencies.
- **Web server**: Linux x64 server binary/runtime; static Web UI assets are
  included in the release bundle/AppImage (or pass `--web-dir`).
- **Android**: Android device matching the APK ABI; Bluetooth/permission prompts
  are requested as needed; app data is sandboxed per install.
- **Windows**: x64 Windows with bundled VC runtime requirements handled by the
  installer/package checks; no Authenticode signing at present.

## Downloads and security

- Download from [GitHub Releases](https://github.com/DingWH03/rsterm/releases).
  **Do not use v1.3.2 or v1.3.3** (startup regression); use v1.3.4 or newer.
- Verify `SHA256SUMS` when present. GPG `.asc` and Windows Authenticode
  signatures are configured only when maintainer secrets/certificates exist; see
  [Release process & signing](../release-process.md).
- Android release builds use a dedicated signing key separate from pre-1.3.0;
  back up app data before moving from older releases.
