#!/usr/bin/env bash
# Build the Flutter shell inside the shared flutter-rust-env container image.
#
#   ./packaging/dev/build-flutter.sh linux [debug|release]
#   ./packaging/dev/build-flutter.sh apk   [debug|release]
#
# The repository is bind-mounted at /work; Cargo/pub caches are reused from the
# environment checkout so rebuilds stay fast.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ENV_ROOT="${FLUTTER_RUST_ENV:-/home/dwh/docker/flutter-rust-env}"
IMAGE="${FLUTTER_RUST_IMAGE:-flutter-rust-env:ubuntu24.04}"
TARGET="${1:-linux}"
MODE="${2:-debug}"

# Reuse the environment's proxy settings for pub/Maven/Gradle when present.
if [[ -f "$ENV_ROOT/.env" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$ENV_ROOT/.env"
  set +a
fi

PROXY_ENV=()
PROXY_JVM=()
if [[ -n "${HTTP_PROXY:-}" || -n "${HTTPS_PROXY:-}" ]]; then
  PROXY_ENV=(
    -e "HTTP_PROXY=${HTTP_PROXY:-}"
    -e "HTTPS_PROXY=${HTTPS_PROXY:-}"
    -e "NO_PROXY=${NO_PROXY:-localhost,127.0.0.1}"
  )
  PROXY_URL="${HTTPS_PROXY:-$HTTP_PROXY}"
  if [[ "$PROXY_URL" =~ ^http://([^:/]+):([0-9]+) ]]; then
    PHOST="${BASH_REMATCH[1]}"
    PPORT="${BASH_REMATCH[2]}"
    PROXY_JVM=(
      -e "GRADLE_OPTS=-Dhttp.proxyHost=$PHOST -Dhttp.proxyPort=$PPORT -Dhttps.proxyHost=$PHOST -Dhttps.proxyPort=$PPORT"
      -e "JAVA_TOOL_OPTIONS=-Dhttp.proxyHost=$PHOST -Dhttp.proxyPort=$PPORT -Dhttps.proxyHost=$PHOST -Dhttps.proxyPort=$PPORT"
    )
  fi
fi

if [[ ! -d "$ENV_ROOT/caches" ]]; then
  echo "error: Flutter/Rust env not found at $ENV_ROOT (set FLUTTER_RUST_ENV)" >&2
  exit 1
fi

# `--no-version-check` is important: without it every fresh container runs
# `git fetch --tags` against the Flutter SDK and can block for minutes with no
# output before the actual command starts.
FLUTTER="flutter --no-version-check"

case "$TARGET" in
  linux) BUILD_CMD="$FLUTTER build linux --$MODE" ;;
  apk)   BUILD_CMD="$FLUTTER build apk --$MODE --split-per-abi" ;;
  run)   BUILD_CMD="$FLUTTER run -d linux" ;;
  *) echo "unknown target: $TARGET" >&2; exit 1 ;;
esac

# Bindings are committed. Regeneration needs cargo-expand and is opt-in.
if [[ "${FRB_CODEGEN:-0}" == "1" ]]; then
  BUILD_CMD="flutter_rust_bridge_codegen generate && $BUILD_CMD"
fi

TTY_ARGS=()
if [[ "$TARGET" == "run" && -t 0 ]]; then
  TTY_ARGS=(-it)
fi

# Make Android Gradle builds use the Maven Central mirror even with a fresh
# Gradle cache (the Flutter SDK included build only has the plugin portal).
if [[ "$TARGET" == "apk" ]]; then
  mkdir -p "$ENV_ROOT/caches/gradle/init.d"
  cp "$ROOT/packaging/android/gradle-init.gradle" \
    "$ENV_ROOT/caches/gradle/init.d/rsTerminal-repositories.gradle"
fi

# Recover from a previous interrupted run (Ctrl+C can leave the named container).
docker rm -f rsterm-flutter-build >/dev/null 2>&1 || true

docker run --rm --name rsterm-flutter-build \
  "${TTY_ARGS[@]}" \
  --add-host=host.docker.internal:host-gateway \
  -v "$ROOT:/work" \
  -v "$ENV_ROOT/caches/cargo/registry:/home/dev/.cargo/registry" \
  -v "$ENV_ROOT/caches/cargo/git:/home/dev/.cargo/git" \
  -v "$ENV_ROOT/caches/pub:/home/dev/.pub-cache" \
  -v "$ENV_ROOT/caches/gradle:/home/dev/.gradle" \
  -e PUB_CACHE=/home/dev/.pub-cache \
  "${PROXY_ENV[@]}" \
  "${PROXY_JVM[@]}" \
  -e DISPLAY="${DISPLAY:-:0}" \
  -e LIBGL_ALWAYS_SOFTWARE="${LIBGL_ALWAYS_SOFTWARE:-1}" \
  -v /tmp/.X11-unix:/tmp/.X11-unix:rw \
  -w /work/flutter \
  "$IMAGE" bash -lc "flutter --no-version-check pub get && $BUILD_CMD"
