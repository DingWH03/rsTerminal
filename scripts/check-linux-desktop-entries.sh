#!/usr/bin/env bash
# Ensure the main terminal and standalone editor expose distinct desktop/window
# identities so docks (e.g. COSMIC) do not map the main window to the editor.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

main_file="$ROOT/packaging/common/rsTerminal.desktop"
editor_file="$ROOT/packaging/common/rsTerminal-editor.desktop"
main_wmclass="$(sed -n 's/^StartupWMClass=//p' "$main_file")"
editor_wmclass="$(sed -n 's/^StartupWMClass=//p' "$editor_file")"
if [[ -z "$main_wmclass" || -z "$editor_wmclass" ]]; then
  echo "error: desktop entries must define StartupWMClass" >&2
  exit 1
fi
if [[ "$main_wmclass" == "$editor_wmclass" ]]; then
  echo "error: main and editor desktop entries share StartupWMClass '$main_wmclass'" >&2
  exit 1
fi
if [[ "$editor_wmclass" != "${main_wmclass}.editor" ]]; then
  echo "error: editor StartupWMClass '$editor_wmclass' must be '${main_wmclass}.editor'" >&2
  exit 1
fi
if ! grep -q 'APPLICATION_ID "\.editor"' "$ROOT/flutter/linux/runner/my_application.cc"; then
  echo "error: Linux runner must select a distinct application id for editor mode" >&2
  exit 1
fi
grep -q '^Exec=rsTerminal$' "$main_file"
grep -q '^Exec=rsTerminal-editor$' "$editor_file"
echo "Linux desktop entries check OK: $main_wmclass / $editor_wmclass"
