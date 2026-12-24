#!/bin/sh
# Run under an unprivileged uid. Sway receives real seat events via its X11 backend.
set -eu
if [ "$1" != --seat ]; then
  out=$(cd "$1" && pwd)
  "${CXX:-g++}" -std=c++17 -O2 -Wall -Wextra -Werror -DNB_LINUX_TEST platform/linux/native/tests/wayland.cpp \
    "$out/host.o" $(pkg-config --cflags --libs gtk4 pangofc libsecret-1) -lEGL -lGLESv2 -o "$out/wayland"
  exec dbus-run-session -- xvfb-run -a -s '-screen 0 1400x900x24' timeout 20 sh "$0" --seat "$out/wayland"
fi
check=$2
export XDG_RUNTIME_DIR=$(mktemp -d) GDK_BACKEND=wayland LIBGL_ALWAYS_SOFTWARE=1 GTK_A11Y=none
cd "$XDG_RUNTIME_DIR"
export WLR_BACKENDS=x11 WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman
printf 'xwayland disable\noutput * mode 1280x800\ndefault_border none\nfor_window [title="fraction"] floating enable\n' >config
sway -c "$PWD/config" >sway.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || :; wait "$pid" || :; cd /; rm -rf "$XDG_RUNTIME_DIR"' EXIT
until test -S wayland-1;do kill -0 "$pid" || { cat sway.log; exit 1; };sleep .1;done
export SWAYSOCK=$(echo "$PWD"/sway-ipc.*.sock) WAYLAND_DISPLAY=wayland-1
for n in 1.25 1.5; do
  swaymsg -q output '*' scale "$n"
  SCALE=$n "$check" fraction
done
swaymsg -q output '*' scale 1
export DRAG_FILE="$PWD/测试 file"
printf dragged >"$DRAG_FILE"
await_event() { until grep -q "$1" "$2"; do kill -0 "$3"; sleep .05; done; }
"$check" sender >send &
s=$!
await_event READY send "$s"
"$check" receiver >recv &
r=$!
await_event READY recv "$r"
xdotool mousemove 800 300 click 1
printf 'copy中' | wl-copy --type 'text/plain;charset=utf-8'
await_event CLIP_READ recv "$r"
xdotool key F2
await_event CLIP_OK recv "$r"
test "$(wl-paste -n)" = "Copy中"
xdotool mousemove 300 300 mousedown 1
await_event DRAG send "$s"
for x in 400 600 800 900;do xdotool mousemove "$x" 300;sleep .1;done
xdotool mouseup 1
wait "$s"
await_event DROP_OK recv "$r"
kill "$r"
grep CLIP_OK recv
grep DROP_OK recv
grep COPY_OK send
