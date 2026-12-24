#!/usr/bin/env bash
set -eu
moon run --target native --release tests/pdf_suite
swift tests/pdf_suite/read.swift
python3 -m pip install --target _build/pdf-tools --only-binary=:all: pypdfium2==4.30.0
PYTHONPATH=_build/pdf-tools python3 -B tests/pdf_suite/read.py
clang -fmodules -fobjc-arc tests/pdf_suite/save.m _build/macos/libnb_host_macos.a \
  -framework Foundation -framework AppKit -framework Metal -framework QuartzCore \
  -framework CoreText -framework CoreGraphics -framework ImageIO -framework UniformTypeIdentifiers -o _build/pdf-save
if [[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]; then
  _build/pdf-save _build/sample.pdf "$(mktemp -d)/output.pdf"
fi
