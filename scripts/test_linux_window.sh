#!/bin/sh
set -eu
out=$1
"${CXX:-g++}" -std=c++17 -O2 -Wall -Wextra -Werror -DNB_LINUX_TEST platform/linux/native/tests/window.cpp \
  "$out/host.o" $(pkg-config --cflags --libs gtk4 pangofc libsecret-1 xtst x11) -lEGL -lGLESv2 -o "$out/window"
sh scripts/test_linux_signal.sh "$out"
export LC_ALL=C.UTF-8 LIBGL_ALWAYS_SOFTWARE=1 GTK_A11Y=none
export XDG_RUNTIME_DIR=$(mktemp -d)
weston -B headless-backend.so --socket=wayland-nb --idle-time=0 > "$out/weston.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || :; wait "$pid" || :; rm -rf "$XDG_RUNTIME_DIR"' EXIT
for app in "$out/window" "$out/signal/_build/native/debug/build/linux/counter/main/main.exe"; do
  NB_CLIP_OWNER="$out/window" GDK_BACKEND=x11 GDK_SCALE=2 dbus-run-session -- xvfb-run -a timeout 30 "$app"
  GDK_BACKEND=wayland WAYLAND_DISPLAY=wayland-nb dbus-run-session -- timeout 30 "$app"
done
WAYLAND_DISPLAY=wayland-nb python3 -B scripts/test_linux_examples.py "$out/host.o"
sh scripts/test_linux_access.sh "$out"
sh scripts/test_linux_services.sh "$out"
