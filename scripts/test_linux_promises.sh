#!/bin/sh
# Drag a file that is made after the drop between two processes, on X11 and on Wayland.
# Run under an unprivileged uid for wayland: sway refuses to start as root.
set -eu
if [ "$1" != --seat ]; then
  out=$(cd "$1" && pwd)
  "${CXX:-g++}" -std=c++17 -O2 -Wall -Wextra -Werror -DNB_LINUX_TEST platform/linux/native/tests/promises.cpp \
    "$out/host.o" $(pkg-config --cflags --libs gtk4 pangofc libsecret-1) -lEGL -lGLESv2 -o "$out/promises" \
    -Wl,--wrap=gdk_drag_begin,--wrap=gdk_drop_finish,--wrap=g_timeout_add_seconds,--wrap=g_input_stream_read_all_async
  exec dbus-run-session -- xvfb-run -a -s '-screen 0 1280x800x24' timeout 150 sh "$0" --seat "$out/promises" "$2"
fi
check=$2 kind=$3
work=$(mktemp -d)
export TMPDIR="$work/tmp" LIBGL_ALWAYS_SOFTWARE=1 GTK_A11Y=none LC_ALL=C.UTF-8
mkdir "$TMPDIR"
cd "$work"
printf dragged >file
s= r= wm=
trap 'kill $s $r $wm 2>/dev/null || :; cd /; rm -rf "$work"' EXIT
if [ "$kind" = wayland ]; then
  export XDG_RUNTIME_DIR="$work" SWAYSOCK="$work/sway.sock" WLR_BACKENDS=x11 WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman
  printf 'xwayland disable\noutput * mode 1280x800\ndefault_border none\n' >config
  sway -c "$work/config" >sway.log 2>&1 &
  wm=$!
  until test -S wayland-1; do kill -0 "$wm" || { cat sway.log; exit 1; }; sleep .1; done
  export WAYLAND_DISPLAY=wayland-1 GDK_BACKEND=wayland
else
  openbox &
  wm=$!
  until xdotool get_desktop >/dev/null 2>&1; do kill -0 "$wm"; sleep .05; done
  export GDK_BACKEND=x11
fi
await() {
  until grep -q "$1" "$2"; do
    kill -0 "$3" 2>/dev/null || { grep -q "$1" "$2" && break; cat send recv; exit 1; }
    sleep .05
  done
}
place() {
  if [ "$kind" = x11 ]; then
    xdotool search --sync --name '^sender$' windowmove --sync 100 200
    xdotool search --sync --name '^receiver$' windowmove --sync 700 200
  else
    until [ "$(swaymsg -t get_tree | grep -cE '"name": "(sender|receiver)"')" = 2 ]; do sleep .05; done
    swaymsg -q '[title="^sender$"] move left'
  fi
  sleep .2
}
glide() { for x in $1; do xdotool mousemove "$x" 350; sleep .04; done; }
# Not where the drag began: GDK moves its own small window back to there first.
again() {
  sleep .2
  xdotool mousemove 320 400
  sleep .1
  xdotool mousedown 1
}
for mode in ok foreign plain hostile limit refuse abandon cancel withdraw \
  late lateplain lateclose silent stuck ignore quit; do
  : >send
  : >recv
  rm -f withdraw described close ended
  "$check" sender "$mode" "$work/file" >send 2>&1 &
  s=$!
  "$check" receiver "$mode" "$work/file" >recv 2>&1 &
  r=$!
  await READY send "$s"
  await READY recv "$r"
  place
  xdotool mousemove 300 350
  sleep .1
  xdotool mousedown 1
  await DRAG send "$s"
  glide '340 400 500 760 800 840'
  case $mode in
    ok)
      await ENTERED recv "$r"
      glide '500 400'
      await LEFT recv "$r"
      glide '500 760 800'
      ;;
    cancel) glide '500 400' ;;
    withdraw)
      await ENTERED recv "$r"
      : >withdraw
      await WITHDRAWN send "$s"
      sleep .3
      xdotool mouseup 1
      again
      ;;
  esac
  sleep .2
  if grep WANTED send; then echo "$mode: asked before the drop"; exit 1; fi
  if [ "$mode" = cancel ]; then xdotool key Escape; sleep .2; fi
  xdotool mouseup 1
  case $mode in
    late*) sleep .2 ;;
  esac
  case $mode in
    late|lateplain) : >described ;;
    lateclose|silent)
      : >close
      await ENDED recv "$r"
      : >described
      ;;
    stuck|ignore)
      await ENDED send "$s"
      : >ended
      await REFUSED recv "$r"
      again
      ;;
  esac
  wait "$s" || { cat send recv; exit 1; }
  xdotool mouseup 1
  if [ "$mode" = cancel ] || [ "$mode" = withdraw ] || [ "$mode" = quit ]; then
    if [ "$mode" != quit ] && grep DROPPED recv; then echo "$mode: dropped"; exit 1; fi
    kill "$r" 2>/dev/null || :  # It may have seen the end and be gone.
    wait "$r" || :
  else wait "$r" || { cat send recv; exit 1; }; fi
  s= r=
  # Nothing stays behind once both have ended.
  if [ -n "$(ls -A "$TMPDIR")" ]; then ls -lR "$TMPDIR"; echo "$mode: files left"; exit 1; fi
  echo "$kind $mode"
done
echo "LINUX_PROMISES_PASS $kind"
