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
index=0
for apk in "$@"; do
  index=$((index + 1))
  if [[ ! -s "$apk" ]]; then
    echo "error: missing or empty APK: $apk" >&2
    status=1
    continue
  fi
  listing="$TMP/apk-$index.list"
  if ! unzip -Z1 "$apk" > "$listing"; then
    echo "error: cannot list APK: $apk" >&2
    status=1
    continue
  fi
  if ! grep -Eq '^lib/[^/]+/libapp\.so$' "$listing"; then
    echo "error: APK missing libapp.so: $apk" >&2
    status=1
    continue
  fi
  if ! grep -Eq '^lib/[^/]+/librust_lib_rsterm\.so$' "$listing"; then
    echo "error: APK missing librust_lib_rsterm.so: $apk" >&2
    status=1
    continue
  fi
  abi=""
  while IFS= read -r entry; do
    if [[ "$entry" =~ ^lib/([^/]+)/libapp\.so$ ]]; then
      abi="${BASH_REMATCH[1]}"
      break
    fi
  done < "$listing"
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
