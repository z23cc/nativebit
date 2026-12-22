#!/bin/sh
set -eu

if [ "$(uname -s)" != Linux ]; then
  echo 'Skipping Signal allocation regression: the test requires Linux with GNU ld --wrap (unsupported by macOS ld).'
  exit 0
fi

cd "$(dirname "$0")/../.."
exec moon test --target native --release --deny-warn tests/alloc_regression
