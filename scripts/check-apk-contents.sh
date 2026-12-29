#!/usr/bin/env bash
# Verify APK native libraries and FRB loader strings before publishing/uploading.
# Release AOT APKs must contain lib/<abi>/libapp.so; debug APKs use
# assets/flutter_assets/kernel_blob.bin instead. Set ANDROID_RELEASE=false for
# CI debug builds; default/true requires the release libapp.so layout.
# Usage: ./scripts/check-apk-contents.sh <apk>...
set -euo pipefail

if [[ $# -eq 0 ]]; then
  echo "Usage: $0 <apk>..." >&2
  exit 2
fi
android_release="${ANDROID_RELEASE:-true}"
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
  has_libapp=0
  if grep -Eq '^lib/[^/]+/libapp\.so$' "$listing"; then
    has_libapp=1
  fi
  if [[ "$android_release" == "true" ]] && (( ! has_libapp )); then
    echo "error: APK missing libapp.so: $apk" >&2
    status=1
    continue
  fi
  if (( ! has_libapp )) && ! grep -Eq '^assets/flutter_assets/kernel_blob\.bin$' "$listing"; then
    echo "error: APK missing libapp.so or debug kernel_blob.bin: $apk" >&2
    status=1
    continue
  fi
  if ! grep -Eq '^lib/[^/]+/librust_lib_rsterm\.so$' "$listing"; then
    echo "error: APK missing librust_lib_rsterm.so: $apk" >&2
    status=1
    continue
  fi
  loader="$TMP/loader-$index.bin"
  loader_kind="libapp.so"
  if (( has_libapp )); then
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
    unzip -p "$apk" "lib/$abi/libapp.so" > "$loader"
  else
    loader_kind="kernel_blob.bin"
    unzip -p "$apk" assets/flutter_assets/kernel_blob.bin > "$loader"
  fi
  if grep -aq 'libUNKNOWN.so' "$loader"; then
    echo "error: APK $loader_kind still references libUNKNOWN.so: $apk" >&2
    status=1
  fi
  if ! grep -aq 'rust_lib_rsterm' "$loader"; then
    echo "error: APK $loader_kind does not reference rust_lib_rsterm: $apk" >&2
    status=1
  fi
done
if (( status != 0 )); then
  echo "APK content check failed" >&2
  exit 1
fi
echo "APK content check OK: $# file(s)"
