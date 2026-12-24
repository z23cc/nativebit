#!/bin/sh
set -eu
out=$1
"${CXX:-g++}" -std=c++17 -O2 -Wall -Wextra -Werror platform/linux/native/tests/services.cpp \
  "$out/host.o" $(pkg-config --cflags --libs gtk4 pangofc) -lEGL -lGLESv2 -o "$out/services"
export XDG_DATA_HOME="$out/local" XDG_CONFIG_HOME="$out/config"
mkdir -p "$XDG_DATA_HOME/applications" "$XDG_CONFIG_HOME"
cat >"$XDG_DATA_HOME/applications/nbtest.desktop" <<'ENTRY'
[Desktop Entry]
Type=Application
Name=NativeBit Test
Exec=/usr/bin/true %u
MimeType=x-scheme-handler/nbtest;
ENTRY
printf '[Default Applications]\nx-scheme-handler/nbtest=nbtest.desktop;\n' > "$XDG_CONFIG_HOME/mimeapps.list"
GTK_A11Y=none LIBGL_ALWAYS_SOFTWARE=1 GSETTINGS_BACKEND=memory GDK_BACKEND=x11 \
  dbus-run-session -- xvfb-run -a timeout 20 "$out/services"
