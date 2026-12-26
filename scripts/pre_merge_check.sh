#!/usr/bin/env bash
# Pre-merge check for NativeBit.
#
#   bash scripts/pre_merge_check.sh [--pkg <dir>]... [--target <all|native|js|wasm-gc|wasm>]
#                                   [--test "<command>"]...
#
#   1. `moon fmt` on the selected packages; fails if any file under them changed or differs from the index.
#   2. `moon info` on the selected packages; prints any change (a notice, not a failure).
#   3. `moon check --deny-warn` on the selected packages for --target (default: all).
#   4. Each --test command under `bash -eo pipefail -c`.
#
# Without --pkg, step 1 covers every package (as CI's `moon fmt` does) and steps 2-3 the portable
# ones. --pkg must name a package directory inside this checkout. Sibling checkouts a workspace
# points at are compared before and after, so a sibling is never written. Runs under /bin/bash 3.2.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$ROOT"

usage() {
  sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
}

# -- selection (NativeBit) -----------------------------------------------------------------------

TARGET="all"
PKGS=()
TESTS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pkg) PKGS+=("$2"); shift 2 ;;
    --target) TARGET="$2"; shift 2 ;;
    --test) TESTS+=("$2"); shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "pre_merge_check: unknown option: $1" >&2; exit 2 ;;
  esac
done
if [[ ${#PKGS[@]} -eq 0 ]]; then
  CHECK_PATHS=()
  if [[ -f "$ROOT/scripts/check_core_semantic_purity.py" ]]; then
    while IFS= read -r pkg; do
      [[ -n "$pkg" ]] && PKGS+=("$pkg")
    done < <(python3 -B "$ROOT/scripts/check_core_semantic_purity.py" --list-pure-packages)
    while IFS= read -r path; do
      [[ -n "$path" ]] && CHECK_PATHS+=("$path")
    done < <(python3 -B "$ROOT/scripts/check_core_semantic_purity.py" --list-check-paths)
  fi
  FMT_PKGS=()
  while IFS= read -r pkg; do
    FMT_PKGS+=("$pkg")
  done < <(find . \( -name _build -o -name .mooncakes -o -name node_modules -o -name .git \) -prune \
    -o \( -name moon.pkg -o -name moon.pkg.json \) -print | sed 's|/moon.pkg[.json]*$||' | LC_ALL=C sort -u)
  # Files moon fmt may touch: the whole checkout.
  SCOPE=(.)
else
  CHECK_PATHS=("${PKGS[@]}")
  for pkg in "${PKGS[@]}"; do
    real="$(cd "$ROOT/$pkg" 2>/dev/null && pwd -P)" ||
      { echo "pre_merge_check: --pkg $pkg is not a directory" >&2; exit 2; }
    case "$real/" in
      "$ROOT"/*) ;;
      *) echo "pre_merge_check: --pkg $pkg resolves outside this checkout ($real)" >&2; exit 2 ;;
    esac
  done
  FMT_PKGS=("${PKGS[@]}")
  # Files the selected packages own; the root package owns only top-level files.
  SCOPE=()
  for pkg in "${PKGS[@]}"; do
    if [[ "$pkg" == "." ]]; then
      for file in ./*; do
        [[ -f "$file" ]] && SCOPE+=("$file")
      done
    else
      SCOPE+=("$pkg")
    fi
  done
fi

# Run Moon from the workspace root for all members.
PROJECTS=(.)
FMT_PROJECTS=(.)
packages_of() {
  if [[ "$2" == fmt ]]; then
    printf '%s\n' "${FMT_PKGS[@]}"
  else
    printf '%s\n' "${PKGS[@]}"
  fi
}

compile() {
  if [[ -f "$ROOT/scripts/check_core_semantic_purity.py" ]]; then
    python3 -B "$ROOT/scripts/check_core_semantic_purity.py"
  fi
  if [[ -f "$ROOT/scripts/check_package_boundaries.py" ]]; then
    python3 -B "$ROOT/scripts/check_package_boundaries.py"
  fi
  if [[ -f "$ROOT/scripts/check_faults.py" ]]; then
    python3 -B "$ROOT/scripts/check_faults.py"
  fi
  if [[ -f "$ROOT/scripts/check_js_runtime_isolation.py" ]]; then
    python3 -B "$ROOT/scripts/check_js_runtime_isolation.py"
  fi
  if [[ -f "$ROOT/scripts/check_wire_abi_parity.py" ]]; then
    python3 -B "$ROOT/scripts/check_wire_abi_parity.py"
  fi
  moon check --deny-warn --target "$TARGET" ${CHECK_PATHS[@]+"${CHECK_PATHS[@]}"}
}

# -- shared steps: keep identical in nativebit and taskdesk ---------------------------------------

# Every moon.work member outside this checkout, as an absolute path.
siblings() {
  local project work member
  for project in . "${FMT_PROJECTS[@]}"; do
    work="$ROOT/$project/moon.work"
    [[ -f "$work" ]] || continue
    for member in $(sed -n 's/^[[:space:]]*"\([^"]*\)".*/\1/p' "$work"); do
      # Physical path: find does not descend into a member that is itself a symlink.
      member="$(cd "$ROOT/$project/$member" 2>/dev/null && pwd -P)" || continue
      case "$member/" in
        "$ROOT"/*) ;;
        *) echo "$member" ;;
      esac
    done
  done | LC_ALL=C sort -u
}

# One checksum line per file under the given paths, build output excluded.
snapshot() {
  [[ $# -gt 0 ]] || return 0
  find "$@" \( -name _build -o -name .mooncakes -o -name node_modules -o -name .git \) -prune \
    -o -type f -print | LC_ALL=C sort | tr '\n' '\0' | xargs -0 cksum
}

# Paths whose checksum line differs between two snapshots.
changed() {
  { diff <(printf '%s\n' "$1") <(printf '%s\n' "$2") || true; } |
    sed -n 's/^[<>] [0-9]* [0-9]* //p' | LC_ALL=C sort -u
}

# run_moon <fmt|info> <project>...: moon on the step's packages of each project.
run_moon() {
  local command="$1" project pkg packages
  shift
  for project in "$@"; do
    packages=()
    while IFS= read -r pkg; do
      [[ -n "$pkg" ]] && packages+=("$pkg")
    done < <(packages_of "$project" "$command")
    if [[ ${#packages[@]} -gt 0 ]]; then
      (cd "$ROOT/$project" && moon "$command" "${packages[@]}")
    fi
  done
}

SIBLINGS=()
while IFS= read -r sibling; do
  [[ -n "$sibling" ]] && SIBLINGS+=("$sibling")
done < <(siblings)
SIBLINGS_BEFORE="$(snapshot ${SIBLINGS[@]+"${SIBLINGS[@]}"})"

echo "==> [1/4] Checking MoonBit formatting (moon fmt, then every file under the selected packages)"
BEFORE="$(snapshot "${SCOPE[@]}")"
run_moon fmt "${FMT_PROJECTS[@]}"
AFTER="$(snapshot "${SCOPE[@]}")"
if [[ "$BEFORE" != "$AFTER" ]]; then
  echo "FAIL: moon fmt produced formatting changes. Run 'moon fmt' and commit them:" >&2
  changed "$BEFORE" "$AFTER" | sed 's/^/  /' >&2
  exit 1
fi
# What gets committed is the index: a fix moon fmt wrote on an earlier run but nobody staged
# would pass the snapshot comparison above.
UNSTAGED="$(git -C "$ROOT" diff --name-only -- "${SCOPE[@]}" |
  { grep -E '(\.mbt|\.mbt\.md|(^|/)moon\.(pkg|mod)(\.json)?)$' || true; })"
if [[ -n "$UNSTAGED" ]]; then
  echo "FAIL: formatter inputs differ from the index. Stage them (git add) and run again:" >&2
  printf '%s\n' "$UNSTAGED" | sed 's/^/  /' >&2
  exit 1
fi

echo "==> [2/4] Checking public interfaces (moon info)"
run_moon info "${PROJECTS[@]}"
AFTER_INFO="$(snapshot "${SCOPE[@]}")"
if [[ "$AFTER" != "$AFTER_INFO" ]]; then
  echo "NOTICE: moon info changed these files; review and commit them:"
  changed "$AFTER" "$AFTER_INFO" | sed 's/^/  /'
else
  echo "No interface changes."
fi

echo "==> [3/4] Compiling with moon check --deny-warn"
compile

SIBLINGS_AFTER="$(snapshot ${SIBLINGS[@]+"${SIBLINGS[@]}"})"
if [[ "$SIBLINGS_BEFORE" != "$SIBLINGS_AFTER" ]]; then
  echo "FAIL: the check wrote to a sibling checkout:" >&2
  changed "$SIBLINGS_BEFORE" "$SIBLINGS_AFTER" | sed 's/^/  /' >&2
  exit 1
fi

echo "==> [4/4] Running change-specific tests (${#TESTS[@]} command(s))"
for command in ${TESTS[@]+"${TESTS[@]}"}; do
  echo "  + $command"
  bash -eo pipefail -c "$command"
done

echo "PRE_MERGE_CHECK_PASS"
