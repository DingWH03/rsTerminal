# Governance

RsTerminal is a small, maintainer-led open-source project. This document makes
the current decision-making, review, and release responsibilities explicit so
external contributors know how to participate.

## Maintainer

| Name | GitHub | Responsibilities |
|------|--------|------------------|
| DingVero | [@DingWH03](https://github.com/DingWH03) | Project direction, code review/merge, security response, releases, repository/CI administration |

Maintainer contact: [dingvero@outlook.com](mailto:dingvero@outlook.com) (also
used for private security reports as a fallback to GitHub Security Advisories).

`@DingWH03` is the code owner in `.github/CODEOWNERS`. The maintainer is the
final decision maker for project scope, releases, and security handling.

## Decision making

- **Consensus first**: discuss issues/PRs in public and incorporate review
  feedback. Small fixes can be merged after CI passes and maintainer review.
- **Design changes**: significant changes to architecture, persistence formats,
  network/security defaults, or UI framework conventions should be explained in
  an issue or ADR (`docs/adr/`) before or with the implementation.
- **Roadmap and priorities**: delivered capabilities are listed in
  `docs/features.md`; planned features and active fix/engineering tasks are
  tracked in `docs/roadmap.md`; user reports and maintainability/security risks
  are weighed together. Opening an issue or PR does not guarantee acceptance.
- **Security**: handled privately and with priority according to
  [SECURITY.md](SECURITY.md). The maintainer coordinates disclosure timing.
- **CI/release authority**: only maintainers can push protected branches, add
  secrets, approve releases, or publish tags/artifacts in the upstream
  repository.

## Review and merge

- Pull requests target `develop` by default. Maintainers promote
  `develop → RC → master` and tag releases.
- At least one maintainer review is expected before merge; the maintainer may
  self-merge their own changes after CI passes.
- All code contributions require DCO sign-off (`Signed-off-by`), as described in
  [CONTRIBUTING.md](CONTRIBUTING.md). There is no CLA.
- CI quality/build/security checks should be green before merge. Maintainers
  may merge with a documented exception (for example an unavailable external
  runner) only with clear notes in the PR.
- Generated files must be regenerated, not hand-edited.

## Releases

- Version source of truth: root `VERSION`, synchronized by
  `scripts/set-version.sh`; tags use `vX.Y.Z`.
- Release build/signing configuration and current trust boundaries are
  documented in [docs/release-process.md](docs/release-process.md).
- Release artifacts are produced by GitHub Actions from tagged commits; manual
  uploads from forks or unverified commits should not be treated as official
  releases.

## Becoming a maintainer

There is no fixed contributor ladder yet. Maintainer access may be offered to
contributors who consistently show good judgment, help with review/testing or
documentation, respect the Code of Conduct, and handle security/community issues
constructively. The current maintainer makes the final decision and documents
role changes in this file.

## Code of Conduct

All spaces are governed by [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md). Reports go
to the maintainer at the contact above and are handled promptly and
confidentially.
