#!/usr/bin/env bash
set -eu
moon run --target native --release tests/pdf_suite
swift tests/pdf_suite/read.swift
python3 -m pip install --target _build/pdf-tools --only-binary=:all: pypdfium2==4.30.0
PYTHONPATH=_build/pdf-tools python3 -B tests/pdf_suite/read.py
