#!/bin/sh
set -eu
out=$(cd "$1" && pwd)
project=$out/signal
mkdir -p "$project/app" "$project/main"
cp templates/counter/app/counter.mbt.in "$project/app/counter.mbt"
cp templates/counter/app/moon.pkg.in "$project/app/moon.pkg"
cp platform/linux/native/tests/counter.mbt "$project/main/main.mbt"
sed 's|@@NB_MODULE@@|linux/counter|' templates/counter/moon.mod.in > "$project/moon.mod"
printf 'members = ["%s", "."]\n' "$PWD" > "$project/moon.work"
cat > "$project/main/moon.pkg" <<PKG
import {
  "moonbitlang/core/debug",
  "linux/counter/app",
  "z23cc/nativebit/platform/linux",
}
supported_targets = "-all+native"
pkgtype(kind: "executable")
options(link: {"native": {"cc-link-flags": "$out/host.o -lstdc++ $(pkg-config --libs gtk4 pangofc) -lEGL -lGLESv2"}})
PKG
cd "$project"
moon build --target native main
