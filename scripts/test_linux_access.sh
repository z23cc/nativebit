#!/bin/sh
set -eu
out=$1
unset GTK_A11Y GDK_SCALE
"${CXX:-g++}" -std=c++17 -O2 -Wall -Wextra -Werror platform/linux/native/tests/access.cpp \
  "$out/host.o" $(pkg-config --cflags --libs gtk4 pangofc libsecret-1 atspi-2 x11) -lEGL -lGLESv2 -o "$out/access"
if command -v orca >/dev/null; then
  export NB_ORCA_PROBE=platform/linux/native/tests/orca_check.py
fi
LC_ALL=C.UTF-8 LIBGL_ALWAYS_SOFTWARE=1 GSETTINGS_BACKEND=memory GDK_BACKEND=x11 dbus-run-session -- xvfb-run -a timeout 20 "$out/access"
