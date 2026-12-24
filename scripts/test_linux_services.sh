#!/bin/sh
set -eu
out=$(cd "$1" && pwd)
export XDG_RUNTIME_DIR=$(mktemp -d)
export HOME="$XDG_RUNTIME_DIR"
trap 'rm -rf "$XDG_RUNTIME_DIR"' EXIT
client=
if pkg-config --exists dbusmenu-glib-0.4; then
  client="-DNB_DBUSMENU_CLIENT $(pkg-config --cflags --libs dbusmenu-glib-0.4)"
fi
"${CXX:-g++}" -std=c++17 -O2 -Wall -Wextra -Werror platform/linux/native/tests/services.cpp \
  "$out/host.o" $(pkg-config --cflags --libs gtk4 pangofc libsecret-1 xtst x11) -lEGL -lGLESv2 $client -o "$out/services"
mkdir -p "$HOME/bin"
cp "$out/services" "$HOME/bin/services"
printf 'Notes\0001.0\00042\000org.notes' | iconv -f UTF-8 -t UTF-16LE > "$HOME/bin/nativebit.info"
export XDG_DATA_HOME="$HOME/local" XDG_CONFIG_HOME="$HOME/config"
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
  dbus-run-session -- xvfb-run -a timeout 30 sh -ec '
    printf "ephemeral-test" | gnome-keyring-daemon --unlock --components=secrets
    gdbus wait --session --timeout 5 org.freedesktop.secrets
    /usr/bin/python3 -B platform/linux/native/tests/machine.py &
    mock=$!
    gdbus wait --session --timeout 5 org.nativebit.TestReady
    DBUS_SYSTEM_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" "$1"
    wait "$mock"
  ' sh "$HOME/bin/services"
