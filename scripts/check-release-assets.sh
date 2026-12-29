#!/usr/bin/env bash
# Verify that a release staging directory contains only final deliverables from
# VERSION and that packaged native libraries / FRB loader references are sane.
# Usage: ./scripts/check-release-assets.sh [dist-dir]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="${1:-$ROOT/dist}"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
ALLOW_DEBUG_APK="${RSTERM_ALLOW_DEBUG_APK:-0}"
if [[ "$ALLOW_DEBUG_APK" == "1" ]]; then
  APK_SUFFIX="debug"
  APK_LABEL="debug-signed CI APK"
  ANDROID_RELEASE="false"
else
  APK_SUFFIX="release"
  APK_LABEL="signed release APK"
  ANDROID_RELEASE="true"
fi

if [[ ! -d "$DIR" ]]; then
  echo "error: release directory not found: $DIR" >&2
  exit 1
fi
shopt -s nullglob

expected=(
  "rsTerminal_${VERSION}_linux-x64.tar.gz"
  "rsTerminal_${VERSION}_linux-x86_64.AppImage"
  "rsterm-${VERSION}-1-x86_64.pkg.tar.zst"
  "rsTerminal_${VERSION}-1_amd64.deb"
  "rsterm-${VERSION}-1.x86_64.rpm"
  "rsTerminal-web_${VERSION}_linux-x64.tar.gz"
  "rsTerminal-web-server_${VERSION}_linux-x86_64.AppImage"
  "rsTerminal_${VERSION}_windows-x64-setup.exe"
  "rsTerminal_${VERSION}_windows-x64-portable.exe"
  "rsTerminal_${VERSION}_windows-x64-portable.zip"
  "app-arm64-v8a-${APK_SUFFIX}.apk"
  "app-armeabi-v7a-${APK_SUFFIX}.apk"
  "app-x86_64-${APK_SUFFIX}.apk"
)

status=0
for path in "$DIR"/*; do
  name="${path##*/}"
  if [[ ! -f "$path" ]]; then
    echo "error: unexpected non-file release asset: $name" >&2
    status=1
    continue
  fi
  case "$name" in
    SHA256SUMS|SHA256SUMS.asc) continue ;;
  esac
  matched=0
  for want in "${expected[@]}"; do
    if [[ "$name" == "$want" ]]; then
      matched=1
      break
    fi
  done
  if [[ "$matched" != "1" ]]; then
    echo "error: unexpected release asset (version $VERSION): $name" >&2
    status=1
  fi
done

for want in "${expected[@]}"; do
  if [[ ! -s "$DIR/$want" ]]; then
    echo "error: missing or empty release asset: $want" >&2
    status=1
  fi
done
if (( status != 0 )); then
  echo "release assets check failed: unexpected or missing files." >&2
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() {
  echo "error: $*" >&2
  status=1
}
check_loader_binary() {
  local so="$1" label="$2"
  [[ -s "$so" ]] || { fail "$label missing: $so"; return; }
  if grep -aq 'UNKNOWN.dll' "$so" || grep -aq 'libUNKNOWN.so' "$so"; then
    fail "$label still references UNKNOWN FRB library"
  fi
  if ! grep -aq 'rust_lib_rsterm' "$so"; then
    fail "$label does not reference rust_lib_rsterm"
  fi
}

# Linux portable tarball
linux_tar="$DIR/rsTerminal_${VERSION}_linux-x64.tar.gz"
mkdir -p "$TMP/linux"
if tar -xzf "$linux_tar" -C "$TMP/linux"; then
  [[ -x "$TMP/linux/rsTerminal/rsterm" ]] || fail "Linux tarball missing rsTerminal/rsterm"
  [[ -s "$TMP/linux/rsTerminal/lib/librust_lib_rsterm.so" ]] || fail "Linux tarball missing librust_lib_rsterm.so"
  check_loader_binary "$TMP/linux/rsTerminal/lib/libapp.so" "Linux libapp.so"
  [[ -s "$TMP/linux/rsTerminal/data/flutter_assets/AssetManifest.bin" ]] || fail "Linux tarball missing Flutter assets"
else
  fail "cannot extract Linux tarball"
fi

# Web bundle tarball
web_tar="$DIR/rsTerminal-web_${VERSION}_linux-x64.tar.gz"
web_list="$TMP/web-tarball.txt"
if tar -tzf "$web_tar" > "$web_list"; then
  grep -q '/rsterm-server$' "$web_list" || fail "Web tarball missing rsterm-server"
  grep -q '/web/index\.html$' "$web_list" || fail "Web tarball missing web/index.html"
else
  fail "cannot list Web tarball"
fi

# Debian package
deb="$DIR/rsTerminal_${VERSION}-1_amd64.deb"
deb_version="$(dpkg-deb -f "$deb" Version 2>/dev/null || true)"
[[ "$deb_version" == "$VERSION" ]] || fail "deb Version '$deb_version' != '$VERSION'"
mkdir -p "$TMP/deb"
if dpkg-deb -x "$deb" "$TMP/deb"; then
  [[ -x "$TMP/deb/usr/lib/rsTerminal/rsterm" ]] || fail "deb missing /usr/lib/rsTerminal/rsterm"
  [[ -s "$TMP/deb/usr/lib/rsTerminal/lib/librust_lib_rsterm.so" ]] || fail "deb missing librust_lib_rsterm.so"
  check_loader_binary "$TMP/deb/usr/lib/rsTerminal/lib/libapp.so" "deb libapp.so"
else
  fail "cannot extract deb"
fi

# Windows portable zip
win_zip="$DIR/rsTerminal_${VERSION}_windows-x64-portable.zip"
mkdir -p "$TMP/win"
if unzip -q "$win_zip" -d "$TMP/win"; then
  [[ -s "$TMP/win/rsterm/rsterm.exe" ]] || fail "Windows zip missing rsterm/rsterm.exe"
  [[ -s "$TMP/win/rsterm/rust_lib_rsterm.dll" ]] || fail "Windows zip missing rust_lib_rsterm.dll"
  [[ -s "$TMP/win/rsterm/data/app.so" ]] || fail "Windows zip missing data/app.so"
  check_loader_binary "$TMP/win/rsterm/data/app.so" "Windows app.so"
  [[ -s "$TMP/win/rsterm/data/flutter_assets/AssetManifest.bin" ]] || fail "Windows zip missing Flutter assets"
else
  fail "cannot extract Windows zip"
fi

# Android APKs
ANDROID_RELEASE="$ANDROID_RELEASE" "$ROOT/scripts/check-apk-contents.sh" \
  "$DIR/app-arm64-v8a-${APK_SUFFIX}.apk" \
  "$DIR/app-armeabi-v7a-${APK_SUFFIX}.apk" \
  "$DIR/app-x86_64-${APK_SUFFIX}.apk" || status=1

if (( status != 0 )); then
  echo "release assets content check failed." >&2
  exit 1
fi
echo "release assets check OK (v$VERSION, $APK_LABEL): $DIR"
