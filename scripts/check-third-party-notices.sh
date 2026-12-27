#!/usr/bin/env bash
# Verify bundled third-party notices and Flutter license assets stay in sync.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
status=0

check_file() {
  local path="$1"
  if [[ ! -s "$path" ]]; then
    echo "error: missing or empty file: $path" >&2
    status=1
  fi
}

same_file() {
  local src="$1"
  local dst="$2"
  if ! cmp -s "$src" "$dst"; then
    echo "error: $dst is out of sync with $src (copy the file again)" >&2
    status=1
  fi
}

for path in \
  LICENSE \
  THIRD_PARTY_NOTICES.md \
  third_party/licenses/DejaVu-LICENSE.txt \
  third_party/licenses/NotoSansCJK-OFL.txt \
  third_party/licenses/LGPL-2.1-or-later.txt \
  third_party/7zip-sfx/License.txt \
  third_party/btleplug-android/LICENSE.md \
  flutter/assets/fonts/DejaVuSansMono.ttf \
  flutter/web/fonts/RsCjkFallback.ttf; do
  check_file "$path"
done

same_file LICENSE flutter/assets/licenses/LICENSE
same_file third_party/licenses/DejaVu-LICENSE.txt flutter/assets/licenses/DejaVu-LICENSE.txt
same_file third_party/licenses/NotoSansCJK-OFL.txt flutter/assets/licenses/NotoSansCJK-OFL.txt
same_file third_party/licenses/LGPL-2.1-or-later.txt flutter/assets/licenses/LGPL-2.1-or-later.txt
same_file third_party/7zip-sfx/License.txt flutter/assets/licenses/7zip-LICENSE.txt
same_file third_party/btleplug-android/LICENSE.md flutter/assets/licenses/btleplug-LICENSE.md

for asset in \
  7zip-LICENSE.txt \
  LGPL-2.1-or-later.txt \
  DejaVu-LICENSE.txt \
  NotoSansCJK-OFL.txt \
  btleplug-LICENSE.md; do
  if ! grep -qF "assets/licenses/$asset" flutter/pubspec.yaml; then
    echo "error: flutter/pubspec.yaml does not declare assets/licenses/$asset" >&2
    status=1
  fi
  if ! grep -qF "assets/licenses/$asset" flutter/lib/src/app/licenses.dart; then
    echo "error: flutter/lib/src/app/licenses.dart does not register assets/licenses/$asset" >&2
    status=1
  fi
done

check_markdown_links() {
  local file="$1"
  local base="$2"
  local target
  while IFS= read -r target; do
    case "$target" in
      http://*|https://*|mailto:*|'#'*) continue ;;
    esac
    if [[ ! -s "$base/$target" ]]; then
      echo "error: $file links to missing file: $target" >&2
      status=1
    fi
  done < <(
    grep -oE '\]\([^)]+\)' "$file" |
      sed -E 's/^\]\((.*)\)$/\1/'
  )
}

check_markdown_links THIRD_PARTY_NOTICES.md "$ROOT"
check_markdown_links flutter/assets/licenses/THIRD_PARTY_NOTICES.md \
  "$ROOT/flutter/assets/licenses"

for needle in \
  'DejaVu-LICENSE.txt' \
  'NotoSansCJK-OFL.txt' \
  '7zS.sfx' \
  'third_party/7zip-sfx/License.txt' \
  'btleplug-android'; do
  if ! grep -qF "$needle" THIRD_PARTY_NOTICES.md; then
    echo "error: THIRD_PARTY_NOTICES.md does not mention $needle" >&2
    status=1
  fi
done
for needle in \
  'DejaVu-LICENSE.txt' \
  'NotoSansCJK-OFL.txt' \
  '7zS.sfx' \
  '7zip-LICENSE.txt' \
  'btleplug-android'; do
  if ! grep -qF "$needle" flutter/assets/licenses/THIRD_PARTY_NOTICES.md; then
    echo "error: flutter/assets/licenses/THIRD_PARTY_NOTICES.md does not mention $needle" >&2
    status=1
  fi
done

if (( status != 0 )); then
  exit 1
fi
echo "third-party notices check OK"
