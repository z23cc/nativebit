#!/usr/bin/env bash
# Single source of truth for building the NativeBit macOS host (`docs/phase4-spec.md` §3.2).
#
# Outputs (all under <build-root>/_build/macos/):
#   libnb_apple_shared_macos.a  Apple-shared core (platform/apple/native/*.m, zero AppKit)
#   libnb_host_macos.a          shared core + macOS shell (platform/macos/native/*.m); linked by moon.pkg
#   test_apple_shared_smoke     (--tests) shared core + test stubs only
#   test_f3_key_norm            (--tests) macOS shell regression suite
#   test_views                  (--tests) host views, focus, AX and Metal holes
#   test_video                  (--tests) offscreen AVPlayer and Metal publication
#   test_ax_bridge              (--tests) macOS AX bridge regression suite
#
# Sources are compiled from <root> with relative paths in a fixed order and archived with
# `libtool -D`, so builds in different absolute directories stay byte-identical.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_ROOT=""
MIN_MACOS=""
BUILD_TESTS=0
RUN_TESTS=0

usage() {
  cat <<EOF
Usage: $0 [--root <dir>] [--build-root <dir>] [--min-macos <ver>] [--tests] [--run-tests]
  --root <dir>        Repository root to build in (default: this checkout)
  --build-root <dir>  Existing directory for _build/macos (default: repository root)
  --min-macos <ver>   Pass -mmacosx-version-min=<ver>
  --tests             Also build the ObjC test binaries
  --run-tests         Build and run the ObjC test binaries (implies --tests)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="$(cd "$2" && pwd)"; shift 2 ;;
    --build-root) BUILD_ROOT="$(cd "$2" && pwd)"; shift 2 ;;
    --min-macos) MIN_MACOS="$2"; shift 2 ;;
    --tests) BUILD_TESTS=1; shift ;;
    --run-tests) BUILD_TESTS=1; RUN_TESTS=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

cd "${ROOT}"

SHARED_SRCS=(
  platform/apple/native/nb_apple_context.m
  platform/apple/native/nb_apple_text_atlas.m
  platform/apple/native/nb_apple_metal.m
  platform/apple/native/nb_apple_image.m
  platform/apple/native/nb_apple_outline.m
  platform/apple/native/nb_apple_effect.m
)
MACOS_SRCS=(
  platform/macos/native/nb_sf_symbol_macos.m
  platform/macos/native/nb_window_macos.m
  platform/macos/native/nb_video_macos.m
  platform/macos/native/nb_stills.m
  platform/macos/native/nb_camera.m
  platform/macos/native/nb_capture.m
  platform/macos/native/nb_screen.m
  platform/macos/native/nb_sound.m
  platform/macos/native/nb_playing.m
  platform/macos/native/nb_speech.m
  platform/macos/native/nb_families.m
  platform/macos/native/nb_hardware.m
  platform/macos/native/nb_spell.m
  platform/macos/native/nb_pdf.m
  platform/macos/native/nb_files.m
  platform/macos/native/nb_process.m
  platform/macos/native/nb_services.m
  platform/macos/native/nb_gamepad.m
  platform/macos/native/nb_http.m
  platform/macos/native/nb_socket.m
  platform/macos/native/nb_tcp.m
  platform/macos/native/nb_links.m
  platform/macos/native/nb_launch.m
  platform/macos/native/nb_search.m
  platform/macos/native/nb_indicators.m
  platform/macos/native/nb_notify.m
  platform/macos/native/nb_settings.m
  platform/macos/native/nb_secrets.m
  platform/macos/native/nb_machine.m
  platform/macos/native/nb_tray.m
  platform/macos/native/nb_recents.m
  platform/macos/native/nb_{sample,preview,share,alert}.m
  platform/macos/native/nb_views_macos.m
  platform/macos/native/nb_web_page.m
  platform/macos/native/nb_web_file.m
)
FRAMEWORKS=(
  -framework Foundation -framework AppKit -framework Metal -framework QuartzCore
  -framework CoreText -framework CoreGraphics -framework ImageIO -framework UniformTypeIdentifiers
)
SHARED_FRAMEWORKS=(
  -framework Foundation -framework Metal -framework QuartzCore
  -framework CoreText -framework CoreGraphics -framework ImageIO
)

FLAGS=(-fobjc-arc -Wall -Wextra -Werror -O2)
if [[ -n "${MIN_MACOS}" ]]; then
  FLAGS+=("-mmacosx-version-min=${MIN_MACOS}")
fi

OUT="${BUILD_ROOT:-$ROOT}/_build/macos"
mkdir -p "${OUT}"

objs_for() {
  local src
  for src in "$@"; do
    printf '%s/%s.o\n' "${OUT}" "$(basename "${src}" .m)"
  done
}

for src in "${SHARED_SRCS[@]}" "${MACOS_SRCS[@]}"; do
  flags=("${FLAGS[@]}")
  [[ "$src" = platform/macos/* ]] && flags+=(-fmodules "-fmodules-cache-path=$OUT/modules")
  case "$src" in
    */nb_families.m|*/nb_pdf.m|*/nb_hardware.m|*/nb_files.m|*/nb_process.m) flags+=(-x objective-c++ -std=c++17 -fcxx-modules) ;;
  esac
  /usr/bin/clang "${flags[@]}" -c "${src}" -o "${OUT}/$(basename "${src}" .m).o"
done

SHARED_OBJS=()
while IFS= read -r o; do SHARED_OBJS+=("$o"); done < <(objs_for "${SHARED_SRCS[@]}")
MACOS_OBJS=()
while IFS= read -r o; do MACOS_OBJS+=("$o"); done < <(objs_for "${MACOS_SRCS[@]}")

rm -f "${OUT}/libnb_apple_shared_macos.a" "${OUT}/libnb_host_macos.a"
/usr/bin/libtool -static -D -o "${OUT}/libnb_apple_shared_macos.a" "${SHARED_OBJS[@]}"
/usr/bin/libtool -static -D -o "${OUT}/libnb_host_macos.a" "${SHARED_OBJS[@]}" "${MACOS_OBJS[@]}"

if [[ "${BUILD_TESTS}" -eq 1 ]]; then
  /usr/bin/clang++ -std=c++17 -Wall -Wextra -Werror platform/common/tests/test_pdf.cpp "$OUT/nb_pdf.o" -framework Quartz -framework AppKit -framework CoreFoundation -framework CoreGraphics -o "$OUT/test_pdf"
  /usr/bin/clang "${FLAGS[@]}" -fmodules "-fmodules-cache-path=$OUT/modules" platform/macos/native/tests/test_sound.m "${FRAMEWORKS[@]}" -o "${OUT}/test_sound"
  /usr/bin/clang "${FLAGS[@]}" -fmodules "-fmodules-cache-path=$OUT/modules" platform/macos/native/tests/test_screen.m "$OUT/nb_capture.o" "${FRAMEWORKS[@]}" -o "$OUT/test_screen"
  /usr/bin/clang++ "${FLAGS[@]}" -std=c++17 -fmodules -fcxx-modules "-fmodules-cache-path=$OUT/modules" platform/macos/native/tests/test_hardware.mm -o "${OUT}/test_hardware"
  /usr/bin/clang -Wall -Wextra -Werror platform/common/tests/test_text_ranges.c -o "${OUT}/test_text_ranges"
  /usr/bin/clang++ -std=c++17 -Wall -Wextra -Werror platform/windows/native/tests/test_win_web_state.cpp -o "${OUT}/test_win_web_state"
  /usr/bin/clang "${FLAGS[@]}" -I. \
    platform/apple/native/tests/test_apple_shared_smoke.m \
    platform/apple/native/tests/nb_apple_test_stubs.m \
    "${OUT}/libnb_apple_shared_macos.a" \
    "${SHARED_FRAMEWORKS[@]}" \
    -o "${OUT}/test_apple_shared_smoke"
  /usr/bin/clang "${FLAGS[@]}" -fmodules "-fmodules-cache-path=$OUT/modules" -I. platform/macos/native/tests/test_video.m \
    "${OUT}/libnb_host_macos.a" "${FRAMEWORKS[@]}" -framework CoreVideo -o "${OUT}/test_video"
  FLAGS+=(-fmodules "-fmodules-cache-path=$OUT/modules")
  /usr/bin/clang "${FLAGS[@]}" -I. platform/macos/native/tests/test_views.m \
    "${OUT}/libnb_host_macos.a" "${FRAMEWORKS[@]}" -o "${OUT}/test_views"
  /usr/bin/clang "${FLAGS[@]}" -I. platform/macos/native/tests/test_search.m \
    "${OUT}/libnb_host_macos.a" "${FRAMEWORKS[@]}" -o "${OUT}/test_search"
  /usr/bin/clang "${FLAGS[@]}" -I. platform/macos/native/tests/test_web_file.m "${FRAMEWORKS[@]}" -o "$OUT/test_web_file"
  /usr/bin/clang "${FLAGS[@]}" platform/macos/native/tests/test_notify.m "${FRAMEWORKS[@]}" -o "$OUT/test_notify"
  # The macOS shell suites #include nb_window_macos.m directly, so link every other object.
  for t in test_f3_key_norm test_ax_bridge test_quit test_popups; do
    test_frameworks=("${FRAMEWORKS[@]}")
    if [[ "$t" == test_popups ]]; then test_frameworks+=(-weak_framework ScreenCaptureKit); fi
    /usr/bin/clang "${FLAGS[@]}" -I. \
      "platform/macos/native/tests/${t}.m" \
      "${SHARED_OBJS[@]}" "${OUT}/nb_sf_symbol_macos.o" \
      "${test_frameworks[@]}" \
      -o "${OUT}/${t}"
  done
fi

if [[ "${RUN_TESTS}" -eq 1 ]]; then
  if [[ "${GITHUB_ACTIONS:-}" = true && "${RUNNER_ENVIRONMENT:-}" = github-hosted ]]; then
    fixture="$OUT/SearchFixture.app/Contents"
    mkdir -p "$fixture/MacOS"
    cp "$OUT/test_search" "$fixture/MacOS/search"
    echo '{ CFBundleIdentifier = "dev.nativebit.searchfixture"; CFBundleExecutable = search; CFBundlePackageType = APPL; }' > "$fixture/Info.plist"
    plutil -convert xml1 "$fixture/Info.plist"
    codesign -fs - "$OUT/SearchFixture.app"
    "$fixture/MacOS/search"
  fi
  "$OUT/test_pdf"
  "${OUT}/test_sound"
  "$OUT/test_screen"
  "$OUT/test_notify"
  "$OUT/test_web_file"
  "${OUT}/test_hardware"
  "${OUT}/test_text_ranges"
  "${OUT}/test_win_web_state"
  "${OUT}/test_apple_shared_smoke"
  "${OUT}/test_f3_key_norm"
  "${OUT}/test_quit"
  "${OUT}/test_ax_bridge"
  "${OUT}/test_popups"
  "${OUT}/test_video" || {
    # Without an answer from the system's video service, not with a wrong one: see test_video.m.
    [[ $? -eq 75 ]]
    echo "AVPLAYER_RETRY" >&2
    "${OUT}/test_video"
  }
  "${OUT}/test_views"
fi
