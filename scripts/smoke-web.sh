#!/usr/bin/env bash
# Start a packaged rsTerminal web server on an ephemeral loopback port and
# exercise health, authentication, static UI and one RPC request.
# Usage: ./scripts/smoke-web.sh {tarball|appimage|binary} <path> [web-dir]
set -euo pipefail

if [[ $# -lt 2 || $# -gt 3 ]]; then
  echo "Usage: $0 {tarball|appimage|binary} <path> [web-dir]" >&2
  exit 2
fi
kind="$1"
artifact="$2"
web_dir="${3:-}"
if [[ ! -e "$artifact" ]]; then
  echo "error: web smoke artifact not found: $artifact" >&2
  exit 1
fi
artifact="$(cd "$(dirname "$artifact")" && pwd)/$(basename "$artifact")"

TMP="$(mktemp -d)"
SERVER_PID=""
cleanup() {
  if [[ -n "$SERVER_PID" ]]; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT
export HOME="$TMP/home"
export XDG_CONFIG_HOME="$TMP/config"
export XDG_CACHE_HOME="$TMP/cache"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"

cmd=()
web_args=()
case "$kind" in
  tarball)
    mkdir -p "$TMP/tarball"
    tar -xzf "$artifact" -C "$TMP/tarball"
    shopt -s nullglob
    roots=("$TMP/tarball"/rsTerminal-web-*)
    shopt -u nullglob
    [[ ${#roots[@]} -eq 1 && -d "${roots[0]}" ]] || {
      echo "error: Web tarball must contain one rsTerminal-web-* directory" >&2
      exit 1
    }
    root="${roots[0]}"
    [[ -x "$root/rsterm-server" && -f "$root/web/index.html" ]] || {
      echo "error: Web tarball missing rsterm-server or web/index.html" >&2
      exit 1
    }
    cmd=("$root/rsterm-server")
    ;;
  appimage)
    chmod +x "$artifact"
    export APPIMAGE_EXTRACT_AND_RUN=1
    cmd=("$artifact")
    ;;
  binary)
    [[ -x "$artifact" ]] || {
      echo "error: server binary is not executable: $artifact" >&2
      exit 1
    }
    cmd=("$artifact")
    if [[ -n "$web_dir" ]]; then
      web_args=(--web-dir "$web_dir")
    fi
    ;;
  *)
    echo "error: unknown smoke kind: $kind" >&2
    exit 2
    ;;
esac

token="rsterm-smoke-token"
log="$TMP/server.log"
("${cmd[@]}" --bind 127.0.0.1:0 --token "$token" "${web_args[@]}") >"$log" 2>&1 &
SERVER_PID=$!

base_url=""
for _ in $(seq 1 300); do
  while IFS= read -r line; do
    if [[ "$line" =~ listening\ on\ (http://127\.0\.0\.1:[0-9]+) ]]; then
      base_url="${BASH_REMATCH[1]}"
      break
    fi
  done <"$log"
  [[ -n "$base_url" ]] && break
  if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    cat "$log" >&2
    echo "error: web server exited before listening" >&2
    exit 1
  fi
  sleep 0.1
done
if [[ -z "$base_url" ]]; then
  cat "$log" >&2
  echo "error: web server did not print a listening URL" >&2
  exit 1
fi

fail() {
  echo "error: $*" >&2
  cat "$log" >&2
  exit 1
}

health="$(curl -fsS --max-time 15 "$base_url/healthz")" || fail "healthz request failed"
[[ "$health" == '{"ok":true}' ]] || fail "unexpected healthz body: $health"

unauth_status="$(curl -sS --max-time 15 -o /dev/null -w '%{http_code}' "$base_url/api/state")" ||
  fail "unauthenticated state request failed"
[[ "$unauth_status" == "403" ]] || fail "unauthenticated state returned HTTP $unauth_status"

cookie_jar="$TMP/cookies.txt"
login="$(curl -fsS --max-time 15 -c "$cookie_jar" \
  -H 'Content-Type: application/json' \
  -d "{\"token\":\"$token\"}" "$base_url/api/login")" ||
  fail "login request failed"
[[ "$login" == '{"ok":true}' ]] || fail "unexpected login body: $login"
grep -q 'rsterm_token' "$cookie_jar" || fail "login did not set rsterm_token cookie"

state="$(curl -fsS --max-time 15 -b "$cookie_jar" "$base_url/api/state")" ||
  fail "authenticated state request failed"
[[ "$state" == *'"ok":true'* ]] || fail "unexpected state body: $state"

index_file="$TMP/index.html"
curl -fsS --max-time 15 "$base_url/" -o "$index_file" || fail "index page request failed"
grep -qi '<html' "$index_file" || fail "index page is not HTML"
bootstrap_status="$(curl -sS --max-time 15 -o /dev/null -w '%{http_code}' "$base_url/flutter_bootstrap.js")" ||
  fail "flutter_bootstrap.js request failed"
[[ "$bootstrap_status" == "200" ]] || fail "flutter_bootstrap.js returned HTTP $bootstrap_status"

rpc="$(curl -fsS --max-time 15 -b "$cookie_jar" \
  -H 'Content-Type: application/json' \
  -d '{"method":"webPoll","params":{"waitMs":0}}' "$base_url/api/rpc")" ||
  fail "RPC webPoll request failed"
[[ "$rpc" == *'"ok":true'* ]] || fail "unexpected webPoll response: $rpc"

echo "Web smoke OK ($kind): $artifact"
