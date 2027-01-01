# RsTerminal User Guide

RsTerminal is a multi-protocol terminal emulator and dual-pane file manager
with a Rust core and Flutter UI. This guide covers installing, everyday use,
data/backup, permissions, shortcuts, and troubleshooting.

Other languages: [简体中文](zh-CN/README.md)

## Contents

1. [Install, upgrade and uninstall](install.md)
2. [Getting started](getting-started.md)
3. [Configuration reference](configuration.md)
4. [Data, backup, restore and reset](data-and-backup.md)
5. [Permissions and privacy](permissions.md)
6. [Keyboard shortcuts](shortcuts.md)
7. [Frequently asked questions](faq.md)
8. [Known limitations](known-limitations.md)
9. [Platform support](platform-support.md)
10. [Troubleshooting and diagnostics](troubleshooting.md)
11. [Accessibility and translations](accessibility-i18n.md)

Related documents:

- [Privacy and network access](../../PRIVACY.md)
- [Web server deployment and security](../web-deployment.md)
- [Support and platform/version policy](../../SUPPORT.md)
- [Release process and signing](../release-process.md)
- [Implemented features](../features.md) · [Roadmap](../roadmap.md)

## Platform support

| Platform | Official support | Packages / how to run |
|----------|------------------|-----------------------|
| Linux x64 | Yes | AppImage, portable `.tar.gz`, `.deb`, Arch `.pkg.tar.zst`, RPM |
| Windows x64 | Yes | Inno Setup installer, portable `.zip`, single-file portable `.exe` (currently unsigned) |
| Android | Yes | Split APKs by ABI (`arm64-v8a`, `armeabi-v7a`, `x86_64`), sideloaded |
| Web | Yes | Linux x64 `rsterm-server` bundle or AppImage serving the Flutter Web UI |
| macOS / iOS | No | Not officially built or supported; see [SUPPORT.md](../../SUPPORT.md) |
| Linux arm64 / other | No | No official packages; source builds may work |

## Support policy

- Current minor line (`1.3.x`): bug fixes and security fixes.
- Previous minor line (`1.2.x`): security fixes only for up to 6 months after
  `1.3.0`.
- Older versions: unsupported.

## Highlights

- Compact shared UI components, custom sidebar icons, top-center frosted toast.
- SSH host-key verification with fingerprint prompts and hardened
  `known_hosts` writes, ProxyJump, and `-L/-R/-D` port forwarding.
- SFTP resume/parallel transfers, dual-pane file manager, large-file virtual
  editor with background highlighting, host monitoring.
- Web server authentication/Cookie/Host/Origin protections, long-polling, and
  static asset streaming.
- **Opt-in update checks**: asked on first launch; no telemetry. See
  [PRIVACY.md](../../PRIVACY.md).
- About → Memory diagnostics opens a secondary settings page with structured memory/cache diagnostics and per-session estimates; About also provides diagnostics export, links, license viewer, and runtime info.
