#!/usr/bin/env bash
# Print the CHANGELOG section for one version (used for release notes).
# Usage: ./scripts/extract-changelog.sh <version>
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-}"
VERSION="${VERSION#v}"
if [[ -z "$VERSION" ]]; then
  echo "Usage: $0 <version>" >&2
  exit 2
fi

body="$(awk -v ver="$VERSION" '
  $0 ~ "^## (\\[)?" ver "(\\])?([[:space:]]|$)" { in_section = 1; next }
  in_section && /^## / { exit }
  in_section { print }
' "$ROOT/CHANGELOG.md")"
if ! printf '%s\n' "$body" | grep -q '[^[:space:]]'; then
  echo "error: CHANGELOG.md has no non-empty section for $VERSION" >&2
  exit 1
fi
printf '## RsTerminal %s\n\n%s\n' "$VERSION" "$body"
