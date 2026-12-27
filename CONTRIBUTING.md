# Contributing to RsTerminal

Thanks for considering a contribution! RsTerminal is a Rust + Flutter terminal
emulator and file manager. Bug reports, documentation fixes, translations,
testing on real hardware, and code contributions are all welcome.

By participating, you agree to follow our [Code of Conduct](CODE_OF_CONDUCT.md).
For security vulnerabilities, **do not open a public issue** — follow
[SECURITY.md](SECURITY.md) instead.

## Ways to help

- Report reproducible bugs or request features using the issue templates.
- Improve the user guide, README, or translations (`en.yml` / `zh-CN.yml`).
- Test builds on Linux, Windows, Android, or browser/Web setups you use.
- Pick an issue labeled `good first issue` or `help wanted`.
- Review pull requests and share reproduction details.

## Development setup

### Prerequisites

- **Rust**: latest stable toolchain (rolling; no Rust version is pinned).
  Install via [rustup](https://rustup.rs/) and keep it updated:
  `rustup update stable && rustup default stable`.
- **Flutter**: Flutter `3.50.3` stable (Dart `3.14.x`), matching CI.
- **Linux desktop dependencies**: see
  [`.github/actions/install-linux-deps/action.yml`](.github/actions/install-linux-deps/action.yml)
  for the Ubuntu package list (GTK 3, ninja, clang, cmake, etc.).
- **Platform SDKs**: Android SDK/NDK for APK builds; Visual Studio C++ workload
  for Windows. Web-only changes need the Flutter web SDK.

The project can also be built inside the shared Flutter/Rust container helper:

```bash
./packaging/dev/build-flutter.sh linux debug
```

### Run checks locally

Keep these aligned with CI (`.github/workflows/reusable-quality.yml`):

```bash
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo check --workspace --all-targets
cargo test --workspace
RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps
./scripts/check-version.sh
./scripts/check-third-party-notices.sh
python3 scripts/generate_web_codec.py --check
```

Flutter (run from `flutter/`):

```bash
flutter --no-version-check pub get
flutter analyze
flutter test
```

Guidelines for tests:

- Never contact real SSH hosts or the network; never read/write the real
  `~/.ssh` or user config. Use temporary directories and injected/local fakes.
- Add regression tests for bug fixes and widget tests for user-facing UI.
- See [docs/testing.md](docs/testing.md) for integration test matrices and
  isolation rules.

## Project structure (short)

- `crates/` — Rust runtime: terminal, connections, SFTP/files, persistence,
  highlighting, server, platform integration.
- `flutter/` — Flutter UI and `flutter_rust_bridge` bindings.
- `docs/` — architecture, testing, user guide, release process, ADRs.
- `packaging/` — platform packaging scripts; `scripts/` — verification helpers.

The Rust core owns business state; Flutter only projects and interacts with it.
Do not add a second source of truth in Dart. UI changes should use the shared
components in `flutter/lib/src/shared/ui.dart`; see
[docs/ui-guidelines.md](docs/ui-guidelines.md).

### Generated files

Do **not** edit generated files by hand:

- `flutter/lib/src/rust/**`
- `flutter/rust/src/frb_generated.rs`
- `flutter/lib/src/app/web_json_codec.dart`

If you change DTOs/API in `flutter/rust/src/api/`, regenerate:

```bash
cd flutter
flutter_rust_bridge_codegen generate
cd ..
python3 scripts/generate_web_codec.py
```

`flutter_rust_bridge_codegen` may install `cargo-expand` automatically if it is
missing. Commit the generated results together with the API change.

### Localization and docs

- Update both `flutter/assets/locales/en.yml` and `zh-CN.yml` when adding UI
  text. Both files must keep identical key sets (`flutter test` checks this).
- English is the primary public documentation language; user guide Chinese
  translations live under `docs/user-guide/zh-CN/`.
- User-visible changes belong in `CHANGELOG.md` under the current `VERSION`.
- Keep file paths relative in docs; do not commit personal paths or secrets.

## Branching and pull requests

RsTerminal uses a promotion flow:

```text
feature/* or fix/*  ──PR──►  develop  ──PR──►  RC  ──PR──►  master  ──tag v*──►  Release
```

- Fork the repository and branch from `develop` (for example
  `fix/ssh-resize` or `docs/install-guide`).
- Open pull requests against **`develop`** unless a maintainer asks for a
  backport/promotion PR. Only maintainers promote `develop → RC → master`.
- Keep changes focused; split unrelated refactors into separate PRs.
- Prefer Conventional Commit subjects, e.g. `fix(ssh): handle resize`, matching
  [docs/development.md](docs/development.md).
- Fill in the pull request template: summary, testing performed, linked issue,
  and screenshots for visible UI changes.
- CI must pass (quality, builds, security checks). If a platform job cannot run
  in your environment, state what you verified and what remains unverified.

### Developer Certificate of Origin (DCO)

Contributions are accepted under the project's MIT License. We use the
[Developer Certificate of Origin 1.1](https://developercertificate.org/) instead
of a CLA. Every commit must include a `Signed-off-by` line certifying you have
the right to submit it under the project license:

```bash
git commit -s -m "fix(ui): explain update check opt-in"
```

If you forgot to sign off, amend or rebase and add sign-off to each commit
(`git commit --amend -s` or `git rebase --signoff`). By signing off you agree
you can certify the DCO terms for that contribution.

## Review and release

Maintainers review PRs for correctness, tests, security boundaries, UI
consistency, and documentation. See [GOVERNANCE.md](GOVERNANCE.md) for roles and
decision making, and [docs/release-process.md](docs/release-process.md) for how
releases are built and signed. Do not tag/publish releases from a fork.

## Questions

Use [SUPPORT.md](SUPPORT.md) for support channels. Be kind, be specific, and
include reproduction steps, expected/actual behavior, platform/version, and
redacted logs when reporting problems.
