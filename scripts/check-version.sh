#!/usr/bin/env bash
# Verify that VERSION, Cargo.toml and Flutter pubspec versions agree.
# Usage: ./scripts/check-version.sh [tag-name]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
  echo "error: invalid VERSION: $VERSION" >&2
  exit 1
fi

if [[ $# -ge 1 && -n "${1:-}" ]]; then
  TAG_VERSION="${1#v}"
  if [[ "$TAG_VERSION" != "$VERSION" ]]; then
    echo "error: tag '$1' does not match VERSION '$VERSION'" >&2
    exit 1
  fi
fi

CARGO_VERSION="$(awk '
  /^\[workspace\.package\]/ { in_section = 1; next }
  /^\[/ { in_section = 0 }
  in_section && /^version[[:space:]]*=/ {
    gsub(/"/, "", $3); print $3; exit
  }
' "$ROOT/Cargo.toml")"
if [[ "$CARGO_VERSION" != "$VERSION" ]]; then
  echo "error: Cargo.toml workspace version '$CARGO_VERSION' != VERSION '$VERSION'" >&2
  exit 1
fi

RUST_BRIDGE_CARGO="$ROOT/flutter/rust/Cargo.toml"
if ! grep -Eq '^version\.workspace[[:space:]]*=[[:space:]]*true' "$RUST_BRIDGE_CARGO"; then
  echo "error: flutter/rust/Cargo.toml must inherit version.workspace = true" >&2
  exit 1
fi

PUBSPEC_VERSION="$(sed -n 's/^version:[[:space:]]*//p' "$ROOT/flutter/pubspec.yaml" | head -1)"
if [[ "$PUBSPEC_VERSION" != "$VERSION"+* ]]; then
  echo "error: flutter/pubspec.yaml version '$PUBSPEC_VERSION' does not match '$VERSION+<build>'" >&2
  exit 1
fi

BUILDER_VERSION="$(sed -n 's/^version:[[:space:]]*//p' "$ROOT/flutter/rust_builder/pubspec.yaml" | head -1)"
if [[ "$BUILDER_VERSION" != "$VERSION" ]]; then
  echo "error: flutter/rust_builder/pubspec.yaml version '$BUILDER_VERSION' != VERSION '$VERSION'" >&2
  exit 1
fi

VERSION_RE="${VERSION//./\\.}"
if ! grep -Eq "^## (\[)?${VERSION_RE}(\])?([[:space:]]|$)" "$ROOT/CHANGELOG.md"; then
  echo "error: CHANGELOG.md is missing a section for $VERSION" >&2
  exit 1
fi
if ! "$ROOT/scripts/extract-changelog.sh" "$VERSION" >/dev/null; then
  echo "error: CHANGELOG.md section for $VERSION is empty" >&2
  exit 1
fi
python3 "$ROOT/scripts/update-version-locks.py" "$VERSION" --check
bash "$ROOT/scripts/check-frb-generated.sh" >/dev/null

echo "version check OK: $VERSION (Flutter: $PUBSPEC_VERSION)"
