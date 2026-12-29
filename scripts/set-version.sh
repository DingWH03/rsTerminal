#!/usr/bin/env bash
# Update all synchronized version files from a single version value.
#
#   ./scripts/set-version.sh 1.2.3 [flutter_build_number]
#
# Sources of truth: VERSION (kept in sync with Cargo workspace version,
# Flutter pubspec versions).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-}"
if [[ -z "$VERSION" ]]; then
  echo "Usage: $0 <version> [flutter_build_number]" >&2
  exit 2
fi
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
  echo "error: version must look like 1.2.3 (got: $VERSION)" >&2
  exit 2
fi

PUBSPEC="$ROOT/flutter/pubspec.yaml"
BUILDER_PUBSPEC="$ROOT/flutter/rust_builder/pubspec.yaml"
BUILD_NUMBER="${2:-}"
if [[ -z "$BUILD_NUMBER" ]]; then
  CURRENT_PUBSPEC_VERSION="$(sed -n 's/^version:[[:space:]]*//p' "$PUBSPEC" | head -1)"
  if [[ "$CURRENT_PUBSPEC_VERSION" == *+* ]]; then
    BUILD_NUMBER="${CURRENT_PUBSPEC_VERSION#*+}"
  else
    BUILD_NUMBER="1"
  fi
fi
if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
  echo "error: Flutter build number must be numeric (got: $BUILD_NUMBER)" >&2
  exit 2
fi

printf '%s\n' "$VERSION" > "$ROOT/VERSION"

TMP="$(mktemp)"
awk -v ver="$VERSION" '
  /^\[workspace\.package\]/ { in_section = 1 }
  /^\[/ && !/^\[workspace\.package\]/ { in_section = 0 }
  in_section && /^version[[:space:]]*=/ { print "version = \"" ver "\""; next }
  { print }
' "$ROOT/Cargo.toml" > "$TMP"
mv "$TMP" "$ROOT/Cargo.toml"

TMP="$(mktemp)"
awk -v ver="${VERSION}+${BUILD_NUMBER}" '
  /^version[[:space:]]*[:=]/ { print "version: " ver; next }
  { print }
' "$PUBSPEC" > "$TMP"
mv "$TMP" "$PUBSPEC"

TMP="$(mktemp)"
awk -v ver="$VERSION" '
  /^version[[:space:]]*[:=]/ { print "version: " ver; next }
  { print }
' "$BUILDER_PUBSPEC" > "$TMP"
mv "$TMP" "$BUILDER_PUBSPEC"

python3 "$ROOT/scripts/update-version-locks.py" "$VERSION"

echo "version set to $VERSION (Flutter build: $BUILD_NUMBER)"
