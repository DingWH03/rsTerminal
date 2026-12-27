# Accessibility and Translations

## Accessibility

RsTerminal aims to be usable with keyboard, touch, and assistive settings, but
it has not undergone a formal WCAG audit. Current affordances:

- Keyboard shortcuts cover settings, sessions, terminal, editor, and file
  manager, and can be customized or disabled in Settings → Shortcuts.
- Dialogs use focusable controls and standard Material semantics; compact
  settings rows and navigation use semantic labels/selected state.
- UI text scaling is clamped to a practical 0.8–2.0 range so layouts remain
  usable; terminal font size/cell width are adjustable per terminal profile.
- Custom sidebar/task-switcher motion respects the platform reduced-motion
  setting (`MediaQuery.disableAnimations`); system light/dark themes are
  supported.
- Top-center toast messages replace SnackBars so feedback does not cover the
  terminal input/status area.

Known gaps: no dedicated high-contrast palette beyond light/dark themes, no
complete screen-reader audit across every panel, and terminal canvas rendering
is not exposed as an accessible text tree. If you hit an accessibility barrier,
please file an issue with platform, assistive technology, and steps.

## Languages

The UI ships with English and Simplified Chinese. The language selector
(Settings → General) supports following the system locale, English, or
Simplified Chinese. The Rust core and Flutter UI share locale concepts; the
catalogs live in:

- `flutter/assets/locales/en.yml`
- `flutter/assets/locales/zh-CN.yml`

Both files must contain the same keys; `flutter test` enforces parity.

## Contributing translations

1. Open an issue or PR describing the language/strings you want to add.
2. Copy keys from `en.yml`, keep placeholders (`%{name}`) intact, and avoid
   hard-coded UI text in Dart.
3. Update both `en.yml` and `zh-CN.yml` when adding new keys (until additional
   locales are wired in, new keys must exist in both existing catalogs).
4. Run `flutter analyze` and `flutter test` (locale parity test) and include a
   screenshot if layout length changes significantly.
5. Documentation translations follow the same spirit: English primary public
   docs, Simplified Chinese user guide under `docs/user-guide/zh-CN/`. See
   [CONTRIBUTING.md](../../CONTRIBUTING.md) for PR/DCO rules.
