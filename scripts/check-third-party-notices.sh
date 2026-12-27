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
same_file THIRD_PARTY_NOTICES.md flutter/assets/licenses/THIRD_PARTY_NOTICES.md
same_file third_party/licenses/DejaVu-LICENSE.txt flutter/assets/licenses/DejaVu-LICENSE.txt
same_file third_party/licenses/NotoSansCJK-OFL.txt flutter/assets/licenses/NotoSansCJK-OFL.txt
same_file third_party/licenses/LGPL-2.1-or-later.txt flutter/assets/licenses/LGPL-2.1-or-later.txt
same_file third_party/btleplug-android/LICENSE.md flutter/assets/licenses/btleplug-LICENSE.md

for needle in \
  'DejaVu-LICENSE.txt' \
  'NotoSansCJK-OFL.txt' \
  '7zS.sfx' \
  'btleplug-android'; do
  if ! grep -qF "$needle" THIRD_PARTY_NOTICES.md; then
    echo "error: THIRD_PARTY_NOTICES.md does not mention $needle" >&2
    status=1
  fi
done

if (( status != 0 )); then
  exit 1
fi
echo "third-party notices check OK"
