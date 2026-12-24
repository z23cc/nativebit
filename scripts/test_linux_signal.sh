#!/bin/sh
set -eu
out=$(cd "$1" && pwd)
project=$out/signal
mkdir -p "$project/app" "$project/main"
cp templates/counter/app/counter.mbt.in "$project/app/counter.mbt"
cp templates/counter/app/moon.pkg.in "$project/app/moon.pkg"
cp platform/linux/native/tests/menu.mbt "$project/main/menu.mbt"
"${CXX:-g++}" -std=c++17 -O2 -Wall -Wextra -Werror $(pkg-config --cflags gtk4 x11) \
  -c platform/linux/native/tests/menu.cpp -o "$out/menu.o"
cp platform/linux/native/tests/counter.mbt "$project/main/main.mbt"
sed 's|@@NB_MODULE@@|linux/counter|' templates/counter/moon.mod.in > "$project/moon.mod"
printf 'members = ["%s", "."]\n' "$PWD" > "$project/moon.work"
cat > "$project/main/moon.pkg" <<PKG
import {
  "moonbitlang/core/debug",
  "linux/counter/app",
  "z23cc/nativebit/platform/services" @desktop,
  "z23cc/nativebit/signal",
  "z23cc/nativebit/widgets",
  "z23cc/nativebit/engine",
  "z23cc/nativebit/platform/windows/core" @native,
  "z23cc/nativebit/platform/linux",
}
supported_targets = "-all+native"
pkgtype(kind: "executable")
options(link: {"native": {"cc-link-flags": "$out/host.o $out/menu.o -lstdc++ $(pkg-config --libs gtk4 pangofc libsecret-1 x11) -lEGL -lGLESv2"}})
PKG
cd "$project"
moon build --target native main
