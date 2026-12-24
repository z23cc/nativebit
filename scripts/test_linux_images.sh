#!/bin/sh
set -eu
out=$1
"${CXX:-g++}" -std=c++17 -Wall -Wextra -Werror -O2 platform/linux/native/tests/images.cpp \
  "$out/host.o" "$out/libnb_http.a" $(pkg-config --cflags --libs gtk4 pangofc libsecret-1 libsoup-3.0) \
  -lEGL -lGLESv2 -o "$out/images"
LIBGL_ALWAYS_SOFTWARE=1 timeout 15 "$out/images"
