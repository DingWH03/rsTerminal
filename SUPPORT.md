# Support

RsTerminal is a volunteer-maintained open-source project. This page explains
where to get help and what information to include.

## Where to ask

- **Bugs and feature requests**: open an issue with the appropriate template on
  [GitHub Issues](https://github.com/DingWH03/rsterm/issues).
- **Usage questions and troubleshooting**: check the [User Guide](docs/user-guide/README.md)
  first, then open a support question issue if the guide does not answer it.
- **Security vulnerabilities**: follow [SECURITY.md](SECURITY.md) and report
  privately; never post exploit details publicly.
- **Contributing**: see [CONTRIBUTING.md](CONTRIBUTING.md) and
  [GOVERNANCE.md](GOVERNANCE.md).

## Supported platforms and versions

| Platform | Status | Notes |
|----------|--------|-------|
| Linux x64 desktop | Supported | AppImage, portable tarball, `.deb`, Arch package, RPM |
| Windows x64 desktop | Supported | Installer, portable zip, single-file portable launcher; currently unsigned |
| Android | Supported | Split release APKs (arm64-v8a, armeabi-v7a, x86_64); sideload/GitHub Releases only |
| Web (Linux x64 server) | Supported | `rsterm-server` serves the Flutter Web UI; see [Web deployment](docs/web-deployment.md) |
| macOS / iOS | Not officially supported | No release runners/builds; community experiments are welcome but untested |
| Linux arm64, other architectures | Not officially supported | Packaging scripts currently target x64; source builds may work |

Version support:

- Current minor (`1.3.x`): bug fixes and security fixes.
- Previous minor (`1.2.x`): security fixes only for up to 6 months after the
  `1.3.0` release.
- Older versions: unsupported.

## Before opening an issue

1. Check the [User Guide](docs/user-guide/README.md) and
   [Troubleshooting](docs/user-guide/troubleshooting.md).
2. Search existing issues to avoid duplicates.
3. Update to the latest supported release for your platform (`v1.3.4` or newer); do **not** use `v1.3.2`/`v1.3.3`, which have a startup regression on desktop/Android.
4. Collect diagnostics from **Settings → About → Diagnostics** (copy or export)
   and review it before sharing. It contains app/runtime info, paths, and a
   recent log excerpt with common secrets redacted, but may still include local
   paths, usernames, or hostnames.
5. For connection/terminal issues, note the connection type (local/SSH/serial/
   BLE), platform, shell, and steps to reproduce. Do not paste passwords, private
   keys, tokens, or full private configuration files.

## Response expectations

This is a best-effort community project; response times vary. Security reports
follow the targets in [SECURITY.md](SECURITY.md). Feature requests are not
promises of implementation; see [GOVERNANCE.md](GOVERNANCE.md) for how priorities
are decided.
