# Security Policy

## Supported versions

| Version line | Status | Support |
|--------------|--------|---------|
| `1.3.x` (current minor) | Supported | Bug fixes and security fixes |
| `1.2.x` (previous minor) | Security-only | Security fixes for up to 6 months after the `1.3.0` release |
| Older versions | Unsupported | No guaranteed fixes |

Supported platforms are Linux x64, Windows x64, Android (APK sideload), and the
Linux Web server (`rsterm-server`). macOS and iOS are not officially supported
builds; reports for them are welcome but fixes are best-effort. See
[SUPPORT.md](SUPPORT.md).

## Reporting a vulnerability

**Do not open a public issue, discussion, or pull request for a vulnerability.**

Preferred channel: **GitHub Private Vulnerability Reporting** on this
repository (Security → Report a vulnerability). If that is unavailable, email
**dingvero@outlook.com** with a subject starting with `[RsTerminal Security]`.

Please include:

- Affected version/commit and platform (Linux/Windows/Android/Web/editor).
- Attack preconditions and security impact.
- Step-by-step reproduction or a minimal proof of concept.
- Logs/configuration with passwords, private keys, tokens, hostnames, and
  personal paths removed.
- Whether the issue is already public or known upstream.

Do not include real credentials, private keys, or third-party data. Do not test
against hosts you do not own or have permission to test.

## What to expect

- We aim to acknowledge reports within **3 business days** and give an initial
  assessment within **7 business days**. This is a best-effort target for a
  volunteer-maintained project.
- We will investigate, agree on a remediation plan with you where feasible, and
  coordinate disclosure. Our default disclosure target is within **90 days** of
  the report; critical issues may be disclosed sooner once a fix is available.
- We may ask you to keep the report confidential until a fix or mitigation is
  released. Reporters are credited in release notes if they wish.
- Please report third-party dependency vulnerabilities upstream as well. Rust
  dependency advisories are checked in CI (`cargo audit`/`cargo-deny`); Dart and
  Flutter package updates are tracked through Dependabot (no automated
  Dart/Flutter vulnerability scanner is configured in CI yet). We will update
  affected dependencies when reported.

## Scope

In scope includes vulnerabilities in RsTerminal code, release/packaging
scripts, and bundled assets, for example:

- SSH host-key verification bypass, ProxyJump/port-forwarding isolation issues.
- Credential or private-key disclosure through API/DTOs, logs, backups,
  diagnostics, or UI.
- Web server authentication/Cookie/Host/Origin bypass, path traversal, static
  asset escape, or unsafe Web defaults.
- Local privilege/file write issues in packaging, IPC, temp-file handling, or
  update/URL handling.
- Release integrity issues (unsigned/incorrectly signed artifacts, checksum
  gaps, leaked signing material, CI supply-chain weaknesses).

Out of scope for this policy: missing security features already documented as
known limitations, social engineering, denial of service requiring local
control or unrealistic resources, vulnerabilities in unsupported versions, and
vulnerabilities in third-party OS/runtime components that are not introduced or
misconfigured by RsTerminal.

## Release integrity and signing

- Android release APKs are built from protected signing secrets in CI; debug
  builds are clearly named `*-debug.apk` and are not release artifacts.
- Release checksums are published as `SHA256SUMS`; GPG signing is enabled when
  repository secrets are configured and otherwise explicitly reported as
  unsigned. Windows Authenticode signing is not yet configured; artifacts are
  currently unsigned. See [docs/release-process.md](docs/release-process.md).
- Sometimes releases may be unsigned while signing infrastructure is being set
  up; verify the source tag and checksums before running binaries.
