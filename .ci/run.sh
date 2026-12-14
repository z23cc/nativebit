#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -yqq --no-install-recommends ca-certificates curl gcc libc6-dev python3 git
export MOON_HOME=/tmp/moon
curl -fsSL --retry 3 https://cli.moonbitlang.com/install/unix.sh -o /tmp/install-moon.sh
bash /tmp/install-moon.sh latest
export PATH="$MOON_HOME/bin:$PATH"
moon version --all

# Woodpecker shares the checkout. Keep builds and generated test projects private to each step.
if [[ "$1" != core ]]; then
  mkdir /tmp/nativebit
  git archive HEAD | tar -x -C /tmp/nativebit
  cd /tmp/nativebit
fi
bash ".ci/$1.sh"
