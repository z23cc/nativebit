#!/bin/sh
set -eu
out=${1:-_build/linux}
mkdir -p "$out"
dbus-run-session -- python3 -B scripts/test_linux_install.py
python3 -B scripts/test_updates.py
src=platform/linux/native
cxx=${CXX:-g++}
flags="-Wall -Wextra -Werror -DNB_LINUX_TEST -std=c++17 -O2"
if pkg-config --exists poppler-glib; then
  "$cxx" $flags "$src/nb_linux_pdf.cpp" platform/common/tests/test_pdf.cpp $(pkg-config --cflags --libs poppler-glib) -o "$out/pdf"
  "$out/pdf"
else
  "$cxx" $flags -c "$src/nb_linux_pdf.cpp" -o "$out/pdf.o"
fi
"$cxx" $flags $(pkg-config --cflags "gtk4 >= 4.14" pangofc libsecret-1 egl glesv2) -c "$PWD/$src/nb_linux.cpp" -o "$out/host.o"
python3 -B scripts/test_linux_symbols.py > "$out/required"
"$cxx" $flags "@$out/required" $(pkg-config --cflags gdk-pixbuf-2.0) "$src/tests/render.cpp" "$out/host.o" $(pkg-config --libs gtk4 pangofc libsecret-1) -lEGL -lGLESv2 -o "$out/render"
"$cxx" $flags "$src/tests/media.cpp" "$out/host.o" $(pkg-config --libs --cflags gtk4 pangofc libsecret-1) -lEGL -lGLESv2 -o "$out/media"
sh scripts/test_linux_media.sh "$out"
ffmpeg -loglevel error -ss 1 -i apps/catalog/sunrise.mp4 -frames:v 1 -pix_fmt bgra -f rawvideo -y "$out/frame.bgra"
env -u DISPLAY -u WAYLAND_DISPLAY LIBGL_ALWAYS_SOFTWARE=1 "$out/render" < "$out/frame.bgra"
sh scripts/test_linux_window.sh "$out"
sh scripts/test_linux_web.sh "$out"
