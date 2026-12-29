#!/usr/bin/env bash
# Verify APK native libraries and FRB loader strings before publishing/uploading.
# Usage: ./scripts/check-apk-contents.sh <apk>...
set -euo pipefail

if [[ $# -eq 0 ]]; then
  echo "Usage: $0 <apk>..." >&2
  exit 2
fi
status=0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
for apk in "$@"; do
  if [[ ! -s "$apk" ]]; then
    echo "error: missing or empty APK: $apk" >&2
    status=1
    continue
  fi
  if ! unzip -l "$apk" | grep -Eq 'lib/[^/]+/libapp\.so'; then
    echo "error: APK missing libapp.so: $apk" >&2
    status=1
    continue
  fi
  if ! unzip -l "$apk" | grep -Eq 'lib/[^/]+/librust_lib_rsterm\.so'; then
    echo "error: APK missing librust_lib_rsterm.so: $apk" >&2
    status=1
    continue
  fi
  abi="$(unzip -Z1 "$apk" | sed -n 's#^lib/\([^/]*\)/libapp\.so$#\1#p' | head -1)"
  if [[ -z "$abi" ]]; then
    echo "error: cannot determine APK ABI: $apk" >&2
    status=1
    continue
  fi
  app_so="$TMP/${abi}.so"
  unzip -p "$apk" "lib/$abi/libapp.so" > "$app_so"
  if grep -aq 'libUNKNOWN.so' "$app_so"; then
    echo "error: APK libapp.so still references libUNKNOWN.so: $apk" >&2
    status=1
  fi
  if ! grep -aq 'rust_lib_rsterm' "$app_so"; then
    echo "error: APK libapp.so does not reference rust_lib_rsterm: $apk" >&2
    status=1
  fi
done
if (( status != 0 )); then
  echo "APK content check failed" >&2
  exit 1
fi
echo "APK content check OK: $# file(s)"
