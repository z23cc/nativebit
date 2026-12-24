#!/bin/sh
set -eu
out=$1
export XDG_RUNTIME_DIR=$(mktemp -d)
export HOME=$XDG_RUNTIME_DIR
export PULSE_SERVER="unix:$XDG_RUNTIME_DIR/socket" PULSE_SINK=nb_null PULSE_SOURCE=nb_null.monitor
export LIBGL_ALWAYS_SOFTWARE=1 GST_AUDIO_SINK=fakesink NB_PRIVATE_AUDIO=1
pulseaudio -n --daemonize=no --exit-idle-time=-1 --use-pid-file=no --disable-shm=yes \
 -L "module-native-protocol-unix socket=$XDG_RUNTIME_DIR/socket auth-anonymous=1" \
 -L 'module-null-sink sink_name=nb_null rate=48000 channels=2' >"$HOME/log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || :; wait "$pid" || :; rm -rf "$XDG_RUNTIME_DIR"' EXIT
for i in $(seq 100); do pactl info >/dev/null 2>&1 && break; sleep .05; done
test "$(pactl list short sinks | cut -f2)" = nb_null || { cat "$HOME/log"; exit 1; }
NB_NO_MEDIA_SERVER=1 PULSE_SERVER="unix:$HOME/absent" GST_PLUGIN_FEATURE_RANK=avdec_h264:NONE,openh264dec:NONE \
  timeout 20 "$out/media"
dbus-run-session -- timeout 50 "$out/media"
