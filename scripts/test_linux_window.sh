#!/bin/sh
set -eu
out=$1
"${CXX:-g++}" -std=c++17 -O2 -Wall -Wextra -Werror -DNB_LINUX_TEST platform/linux/native/tests/window.cpp \
  "$out/host.o" $(pkg-config --cflags --libs gtk4 pangofc) -lEGL -lGLESv2 -o "$out/window"
export LIBGL_ALWAYS_SOFTWARE=1 GTK_A11Y=none
export XDG_RUNTIME_DIR=$(mktemp -d)
weston -B headless-backend.so --socket=wayland-nb --idle-time=0 > "$out/weston.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || :; wait "$pid" || :; rm -rf "$XDG_RUNTIME_DIR"' EXIT
GDK_BACKEND=x11 GDK_SCALE=2 dbus-run-session -- xvfb-run -a "$out/window"
GDK_BACKEND=wayland WAYLAND_DISPLAY=wayland-nb dbus-run-session -- "$out/window"
