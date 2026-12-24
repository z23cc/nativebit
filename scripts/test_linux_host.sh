#!/bin/sh
set -eu
out=${1:-_build/linux}
mkdir -p "$out"
src=platform/linux/native
cxx=${CXX:-g++}
flags="-std=c++17 -O2 -Wall -Wextra -Werror -DNB_LINUX_TEST"
"$cxx" $flags $(pkg-config --cflags gtk4 pangofc libsecret-1) -c "$src/nb_linux.cpp" -o "$out/host.o"
"$cxx" $flags "$src/tests/render.cpp" "$out/host.o" $(pkg-config --libs gtk4 pangofc libsecret-1) -lEGL -lGLESv2 -o "$out/render"
ffmpeg -loglevel error -ss 1 -i apps/catalog/sunrise.mp4 -frames:v 1 -pix_fmt bgra -f rawvideo -y "$out/frame.bgra"
LIBGL_ALWAYS_SOFTWARE=1 "$out/render" < "$out/frame.bgra"
sh scripts/test_linux_window.sh "$out"
