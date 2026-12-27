#!/usr/bin/env bash
# Verify that a release staging directory contains only final deliverables.
# Usage: ./scripts/check-release-assets.sh [dist-dir]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="${1:-$ROOT/dist}"
ALLOW_DEBUG_APK="${RSTERM_ALLOW_DEBUG_APK:-0}"
if [[ "$ALLOW_DEBUG_APK" == "1" ]]; then
  APK_SUFFIX="debug"
  APK_LABEL="debug-signed CI APK"
else
  APK_SUFFIX="release"
  APK_LABEL="signed release APK"
fi

if [[ ! -d "$DIR" ]]; then
  echo "error: release directory not found: $DIR" >&2
  exit 1
fi
shopt -s nullglob

status=0
for path in "$DIR"/*; do
  name="${path##*/}"
  if [[ ! -f "$path" ]]; then
    echo "error: unexpected non-file release asset: $name" >&2
    status=1
    continue
  fi
  case "$name" in
    rsTerminal_*_linux-x64.tar.gz) ;;
    rsTerminal_*_linux-x86_64.AppImage) ;;
    rsterm-*-1-x86_64.pkg.tar.zst) ;;
    rsTerminal_*-1_*.deb) ;;
    rsterm-*-1.*.rpm) ;;
    rsTerminal-web_*_linux-x64.tar.gz) ;;
    rsTerminal-web-server_*_linux-x86_64.AppImage) ;;
    rsTerminal_*_windows-x64-setup.exe) ;;
    rsTerminal_*_windows-x64-portable.exe) ;;
    rsTerminal_*_windows-x64-portable.zip) ;;
    app-*-release.apk) ;;
    app-*-debug.apk)
      if [[ "$ALLOW_DEBUG_APK" != "1" ]]; then
        echo "error: debug APK is not allowed in release assets: $name" >&2
        status=1
      fi
      ;;
    SHA256SUMS|SHA256SUMS.asc) ;;
    *)
      echo "error: unexpected release asset: $name" >&2
      status=1
      ;;
  esac
done

require() {
  local pattern="$1"
  if ! compgen -G "$DIR/$pattern" >/dev/null; then
    echo "error: missing release asset: $pattern" >&2
    status=1
  fi
}

for pattern in \
  'rsTerminal_*_linux-x64.tar.gz' \
  'rsTerminal_*_linux-x86_64.AppImage' \
  'rsterm-*-1-x86_64.pkg.tar.zst' \
  'rsTerminal_*-1_*.deb' \
  'rsterm-*-1.*.rpm' \
  'rsTerminal-web_*_linux-x64.tar.gz' \
  'rsTerminal-web-server_*_linux-x86_64.AppImage' \
  'rsTerminal_*_windows-x64-setup.exe' \
  'rsTerminal_*_windows-x64-portable.exe' \
  'rsTerminal_*_windows-x64-portable.zip' \
  "app-arm64-v8a-${APK_SUFFIX}.apk" \
  "app-armeabi-v7a-${APK_SUFFIX}.apk" \
  "app-x86_64-${APK_SUFFIX}.apk"; do
  require "$pattern"
done

if (( status != 0 )); then
  echo "release assets check failed: remove build intermediates before publishing." >&2
  exit 1
fi

echo "release assets check OK ($APK_LABEL): $DIR"
