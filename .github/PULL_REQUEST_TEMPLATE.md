## Summary

Describe the change and why it is needed. Link related issues (for example
`Closes #123`).

## Type of change

- [ ] Bug fix
- [ ] Feature / enhancement
- [ ] Refactor / performance
- [ ] Documentation / translation / packaging
- [ ] Security hardening (describe impact; do not include exploit secrets)

## Testing

List commands/tests run and platforms verified. If a platform could not be
tested locally, say so explicitly.

- [ ] Rust checks (`cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets --all-features -- -D warnings`, `cargo test --workspace`)
- [ ] Flutter checks (`flutter analyze`, `flutter test`)
- [ ] Docs/scripts checks run if relevant (`check-version.sh`, `check-third-party-notices.sh`, web codec check)
- [ ] Not applicable (explain why)

## Checklist

- [ ] I read `CONTRIBUTING.md` and signed off every commit per DCO (`git commit -s`).
- [ ] UI text changes update both `en.yml` and `zh-CN.yml`; docs/CHANGELOG updated as needed.
- [ ] I did not hand-edit generated files (`flutter/lib/src/rust/**`, `frb_generated.*`, `web_json_codec.dart`).
- [ ] Tests avoid real network/SSH hosts/`~/.ssh` and clean up temporary files.
- [ ] I included screenshots for visible UI changes (if applicable).
