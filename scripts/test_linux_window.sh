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
GDK_BACKEND=x11 GDK_SCALE=2 dbus-run-session -- xvfb-run -a timeout 15 "$out/window" --views
GDK_BACKEND=wayland WAYLAND_DISPLAY=wayland-nb dbus-run-session -- timeout 15 "$out/window" --views
GDK_BACKEND=x11 GDK_SCALE=2 dbus-run-session -- xvfb-run -a timeout 20 sh -ec '
  openbox &
  wm=$!
  trap "kill $wm || :" EXIT
  until xdotool get_desktop >/dev/null 2>&1; do kill -0 "$wm"; sleep .05; done
  "$1" --caption
' sh "$out/window"
for app in "$out/window" "$out/signal/_build/native/debug/build/linux/counter/main/main.exe"; do
  NB_CLIP_OWNER="$out/window" GDK_BACKEND=x11 GDK_SCALE=2 dbus-run-session -- xvfb-run -a timeout 30 "$app"
  GDK_BACKEND=wayland WAYLAND_DISPLAY=wayland-nb dbus-run-session -- timeout 30 "$app"
done
sh scripts/test_linux_promises.sh "$out" x11
# A nested Weston seat receives the lock-approval click from XTest.
dbus-run-session -- xvfb-run -a timeout 30 sh -ec '
  weston -B x11-backend.so --socket=nested --idle-time=0 --width=800 --height=600 > "$1/nested.log" 2>&1 &
  nested=$!
  trap "kill $nested 2>/dev/null || :" EXIT
  while [ ! -S "$XDG_RUNTIME_DIR/nested" ]; do kill -0 "$nested"; sleep .1; done
  GDK_BACKEND=wayland WAYLAND_DISPLAY=nested NB_WAYLAND_CAPTURE=1 "$1/window"
' sh "$out"
WAYLAND_DISPLAY=wayland-nb python3 -B scripts/test_linux_examples.py "$out/host.o"
WAYLAND_DISPLAY=wayland-nb python3 -B scripts/test_linux_update_app.py "$out/host.o" x11 wayland
sh scripts/test_linux_access.sh "$out"
sh scripts/test_linux_services.sh "$out"
