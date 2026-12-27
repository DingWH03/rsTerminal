#!/usr/bin/env bash
# Copy project and third-party notices into a distribution directory while
# preserving the relative paths referenced by THIRD_PARTY_NOTICES.md.
# Usage: ./scripts/copy-notices.sh <destination-dir>
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${1:?usage: copy-notices.sh <destination-dir>}"

mkdir -p \
  "$DEST/third_party/licenses" \
  "$DEST/third_party/7zip-sfx" \
  "$DEST/third_party/btleplug-android"
install -m 0644 "$ROOT/LICENSE" "$DEST/LICENSE"
install -m 0644 "$ROOT/THIRD_PARTY_NOTICES.md" "$DEST/THIRD_PARTY_NOTICES.md"
cp -a "$ROOT/third_party/licenses/." "$DEST/third_party/licenses/"
install -m 0644 "$ROOT/third_party/7zip-sfx/License.txt" \
  "$DEST/third_party/7zip-sfx/License.txt"
install -m 0644 "$ROOT/third_party/btleplug-android/LICENSE.md" \
  "$DEST/third_party/btleplug-android/LICENSE.md"
