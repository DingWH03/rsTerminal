# RsTerminal

[![Master CI](https://github.com/DingWH03/rsterm/actions/workflows/master-ci.yml/badge.svg?branch=master)](https://github.com/DingWH03/rsterm/actions/workflows/master-ci.yml)
[![Release](https://img.shields.io/github/v/release/DingWH03/rsterm)](https://github.com/DingWH03/rsterm/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Platforms](https://img.shields.io/badge/platforms-Linux%20x64%20%7C%20Windows%20x64%20%7C%20Android%20%7C%20Web-lightgrey)](#platform-support)

**English** · [简体中文](README.zh-CN.md)

RsTerminal is a fast, local-first multi-protocol terminal emulator and dual-pane
file manager. It combines a Rust runtime (PTY, SSH/SFTP, serial, BLE, SQLite
persistence) with a compact Material 3 Flutter UI across desktop, Android, and
the browser.

![RsTerminal home](docs/images/home.png)

## Features

- **Terminal**: local PTY, SSH, serial, BLE UART; tabs/sessions with a task
  switcher; IME and keyboard support; scrollback search; 256-color/true-color
  themes; configurable terminal profiles.
- **SSH & networking**: host-key verification against `known_hosts` with SHA256
  fingerprint prompts, SSH agent/keys, `~/.ssh/config` import, multi-hop
  ProxyJump, and local/remote/SOCKS5 port forwarding (`-L/-R/-D`).
- **Files & transfers**: dual-pane local/SFTP file manager, drag and drop,
  permissions/owner editing, conflict strategies, background queue with resume
  (`.rsterm-part`) and up to 4 parallel transfers.
- **Built-in editor**: 200 MiB paged editor with virtualized views, wrapping,
  multi-page search, syntax highlighting, external-change prompts, and a
  standalone editor window/process on desktop.
- **Monitoring**: CPU, memory, network rate, uptime, and disks for local and SSH
  sessions in the sidebar/terminal status bar, with rolling history charts.
- **Web server**: headless `rsterm-server` serves the same Flutter UI with token/
  cookie auth, Host/Origin checks, long polling, ETag/Range static assets, and
  deployment docs.
- **Privacy by default**: no accounts, telemetry, analytics, or ads. Startup
  update checks are **opt-in and asked on first launch**; tests do not contact
  external hosts. Initial dependency downloads and optional AppImage packaging
  fetch dependencies/pinned tools, which are cached for offline reuse.

| Terminal | File manager |
|----------|--------------|
| ![Terminal](docs/images/terminal.png) | ![File manager](docs/images/file-manager.png) |

![Settings → About](docs/images/settings-about.png)

## Platform support

| Platform | Official support | Downloads / notes |
|----------|------------------|-------------------|
| **Linux x64** | Yes | AppImage, portable `.tar.gz`, `.deb`, Arch `.pkg.tar.zst`, RPM |
| **Windows x64** | Yes | Inno Setup installer, portable `.zip`, single-file portable `.exe` (currently unsigned) |
| **Android** | Yes | Split APKs by ABI (`arm64-v8a`, `armeabi-v7a`, `x86_64`); GitHub Releases sideload only |
| **Web** | Yes | Linux x64 `rsterm-server` bundle/AppImage serving the Flutter Web UI |
| **macOS / iOS** | No | Not officially built or supported; community experiments welcome but untested |
| **Linux arm64 / other** | No | No official packages; source builds may work |

- **Current support policy**: `1.3.x` receives bug and security fixes; `1.2.x`
  receives security fixes only for up to 6 months after `1.3.0`; older versions
  are unsupported. See [SUPPORT.md](SUPPORT.md).
- **Signing status**: Android release APKs are signed in CI from private
  secrets; debug CI APKs are named `*-debug.apk`. GPG-signed `SHA256SUMS.asc`
  and Windows Authenticode are not configured yet and will be absent; see
  [docs/release-process.md](docs/release-process.md) and
  [SECURITY.md](SECURITY.md).

## Download & install

> **Warning:** **v1.3.2 and v1.3.3 are affected by a critical startup
> regression (the app stays running with no window/UI on desktop and Android).
> Do not download or use those releases.** Use **v1.3.4 or newer** (or a
> verified build from an earlier working release). The v1.3.2/v1.3.3 GitHub
> Release notes also carry this warning while the old assets remain visible
> for history.

Go to [GitHub Releases](https://github.com/DingWH03/rsterm/releases), download
the asset for your platform, and verify `SHA256SUMS` when available. Quick
instructions:

- **Linux x64**: `chmod +x rsTerminal_<version>_linux-x86_64.AppImage && ./rsTerminal_<version>_linux-x86_64.AppImage`
  (or install the `.deb`/Arch/RPM package).
- **Windows x64**: run `rsTerminal_<version>_windows-x64-setup.exe` or extract
  the portable zip.
- **Android**: install the APK matching your device ABI.
- **Web**: unpack `rsTerminal-web_<version>_linux-x64.tar.gz` and run
  `./rsterm-server --bind 127.0.0.1:7337` (use `--token` for non-loopback binds;
  see [Web deployment](docs/web-deployment.md)).

Full steps, prerequisites, upgrades, and uninstall notes:
[Install, upgrade and uninstall](docs/user-guide/install.md) ·
[简体中文安装说明](docs/user-guide/zh-CN/install.md).

## Documentation

**For users**

- [User Guide (English)](docs/user-guide/README.md) · [简体中文用户手册](docs/user-guide/zh-CN/README.md)
- [Getting started](docs/user-guide/getting-started.md) · [Configuration](docs/user-guide/configuration.md) · [Data, backup & reset](docs/user-guide/data-and-backup.md)
- [Permissions](docs/user-guide/permissions.md) · [Shortcuts](docs/user-guide/shortcuts.md) · [FAQ](docs/user-guide/faq.md)
- [Known limitations](docs/user-guide/known-limitations.md) · [Platform support](docs/user-guide/platform-support.md) · [Troubleshooting](docs/user-guide/troubleshooting.md)
- [Privacy and network access](PRIVACY.md) · [Web deployment & security](docs/web-deployment.md) · [Support](SUPPORT.md)

**For contributors**

- [Contributing guide](CONTRIBUTING.md) · [Code of Conduct](CODE_OF_CONDUCT.md) · [Governance](GOVERNANCE.md)
- [Security policy](SECURITY.md) · [Release process & signing](docs/release-process.md)
- [Development guide](docs/development.md) · [Testing guide](docs/testing.md) · [UI guidelines](docs/ui-guidelines.md)
- [Documentation index](docs/README.md)

**Architecture & planning**

- [Architecture](docs/architecture.md) · [Use cases](docs/use-cases.md) · [Security model](docs/security-model.md) · [ADRs](docs/adr/README.md)
- [Implemented features](docs/features.md) · [Roadmap & fix plan](docs/roadmap.md) · [Archive](docs/archive/README.md)
- [Protocols](docs/protocols.md) · [Performance](docs/performance.md) · [Glossary](docs/glossary.md) · [Iteration workflow](docs/iteration-workflow.md)

## Development quick start

RsTerminal uses Rust (rolling latest **stable** toolchain, not version-pinned)
and Flutter **3.50.3** stable. See [CONTRIBUTING.md](CONTRIBUTING.md) for
platform prerequisites, DCO sign-off, and PR workflow.

```bash
# Rust workspace
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo test --workspace

# Flutter UI (from flutter/)
flutter --no-version-check pub get
flutter --no-version-check analyze
flutter --no-version-check test
```

Container helper (shared Flutter/Rust environment):

```bash
./packaging/dev/build-flutter.sh linux release
```

Project layout:

```text
crates/       Rust runtime crates (terminal, connection, fs, data, server, …)
flutter/      Flutter UI + flutter_rust_bridge bindings
packaging/    Platform packaging scripts
docs/         User, contributor, architecture, testing and release docs
scripts/      Version, codec, notices and asset verification helpers
```

Generated bindings (`flutter/lib/src/rust/**`, `frb_generated.*`,
`web_json_codec.dart`) are regenerated from Rust DTOs; do not edit them by hand.

## License

RsTerminal is released under the [MIT License](LICENSE). Bundled fonts,
packaging modules, and third-party Android sources are listed with their
licenses in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
