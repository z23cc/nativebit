#!/bin/sh
set -eu
out=$1
if [ "$out" = --weston ]; then
  out=$2
  export XDG_RUNTIME_DIR=$(mktemp -d)
  weston -B x11-backend.so --socket=web --idle-time=0 >"$out/web-weston.log" 2>&1 &
  pid=$!
  trap 'kill "$pid" 2>/dev/null || :; wait "$pid" || :; rm -rf "$XDG_RUNTIME_DIR"' EXIT
  until test -S "$XDG_RUNTIME_DIR/web"; do kill -0 "$pid" || { cat "$out/web-weston.log"; exit 1; }; sleep .1; done
  GDK_BACKEND=wayland WAYLAND_DISPLAY=web SCALE=1 python3 -B scripts/test_linux_web.py "$out/web"
  exit
fi
"${CXX:-g++}" -std=c++17 -O2 -Wall -Wextra -Werror -DNB_LINUX_TEST platform/linux/native/tests/web.cpp \
  "$out/host.o" $(pkg-config --cflags --libs gtk4 pangofc libsecret-1 atspi-2 x11 xtst) -lEGL -lGLESv2 -o "$out/web"
# Containers refuse the namespaces that WebKit's sandbox needs: mounting must decline there, not end the app.
if ! bwrap --ro-bind / / --unshare-all /usr/bin/true 2>/dev/null; then
  env -u WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS GDK_BACKEND=x11 dbus-run-session -- xvfb-run -a "$out/web" --sandbox-denied
fi
GDK_BACKEND=x11 GDK_SCALE=2 SCALE=2 dbus-run-session -- xvfb-run -a python3 -B scripts/test_linux_web.py "$out/web"
dbus-run-session -- xvfb-run -a timeout 60 sh "$0" --weston "$out"
