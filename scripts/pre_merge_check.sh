#!/usr/bin/env bash
# Pre-merge verification for nativebit:
#   1. `moon fmt` + `git diff --exit-code` (blocks unformatted changes)
#   2. `moon info` interface (.mbti) diff notice
#   3. `moon check --deny-warn` on relevant targets/packages
#   4. Change-specific test commands passed via --test
#
# Usage:
#   bash scripts/pre_merge_check.sh \
#     [--target <all|native|js|wasm-gc|wasm>] \
#     [--pkg <dir>]... \
#     [--test "<command>"]... \
#     [--allow-dirty]

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

TARGET="all"
PKGS=()
TESTS=()
ALLOW_DIRTY=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)
      TARGET="$2"
      shift 2
      ;;
    --pkg)
      PKGS+=("$2")
      shift 2
      ;;
    --test)
      TESTS+=("$2")
      shift 2
      ;;
    --allow-dirty)
      ALLOW_DIRTY=1
      shift
      ;;
    -h|--help)
      sed -n '2,15p' "$0"
      exit 0
      ;;
    *)
      echo "pre_merge_check: unknown option: $1" >&2
      exit 2
      ;;
  esac
done

DEFAULT_PORTABLE_PKGS=(
  README.mbt.md nativebit.mbt cmd/main engine element headless signal base http
  dock workspace filetree streams editor terminal
  examples/workbench_app examples/gallery_app examples/logviewer_app examples/explorer_app
)

if [[ ${#PKGS[@]} -eq 0 ]]; then
  PKGS=("${DEFAULT_PORTABLE_PKGS[@]}")
fi

echo "==> [1/4] Checking MoonBit formatting (moon fmt + git diff --exit-code)"
if [[ "$ALLOW_DIRTY" -eq 0 ]]; then
  moon fmt
  if ! git diff --exit-code -- '*.mbt' '*.mbtx' >/dev/null; then
    echo "FAIL: moon fmt produced formatting changes. Run 'moon fmt' and commit them:" >&2
    git diff --stat -- '*.mbt' '*.mbtx' >&2
    exit 1
  fi
else
  BEFORE_DIFF="$(git diff -- '*.mbt' '*.mbtx')"
  moon fmt
  AFTER_DIFF="$(git diff -- '*.mbt' '*.mbtx')"
  if [[ "$BEFORE_DIFF" != "$AFTER_DIFF" ]]; then
    echo "FAIL: moon fmt modified files; format before merging." >&2
    git diff --stat -- '*.mbt' '*.mbtx' >&2
    exit 1
  fi
fi

echo "==> [2/4] Checking public interfaces (moon info)"
moon info
MBTI_DIFF="$(git diff --stat -- '*.mbti')"
if [[ -n "$MBTI_DIFF" ]]; then
  echo "NOTICE: .mbti public interface changes detected:"
  echo "$MBTI_DIFF"
  git diff -- '*.mbti'
else
  echo "No .mbti interface changes."
fi

echo "==> [3/4] Compiling with moon check --deny-warn --target $TARGET"
moon check --deny-warn --target "$TARGET" "${PKGS[@]}"

echo "==> [4/4] Running change-specific tests (${#TESTS[@]} command(s))"
for cmd in "${TESTS[@]}"; do
  echo "  + $cmd"
  bash -c "$cmd"
done

echo "PRE_MERGE_CHECK_PASS"
