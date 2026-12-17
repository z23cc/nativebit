#!/usr/bin/env bash
# Compiles TSX screens with nb-tsx (type check included) into
# _build/bench_tsx/<screen>/: app.bundle.js and row_templates.ir.json. The
# workload screens (W*.tsx) are what `bench_gate --impl tsx` loads; the focus
# gate screens are what `tsx_focus_wbtest.mbt` loads.
#
# Usage: bash examples/bench_gate/tsx/build.sh [W2 FocusKeymap ...]
#        (default: every screen in this directory)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
OUT="${ROOT}/_build/bench_tsx"
# Run nb-tsx outside any agent-session environment.
unset CLAUDECODE AI_AGENT

if [[ $# -eq 0 ]]; then
  set -- $(cd "${SCRIPT_DIR}" && ls -1 *.tsx | sed 's/\.tsx$//')
fi

for workload in "$@"; do
  mkdir -p "${OUT}/${workload}"
  bun run "${ROOT}/tools/nb-tsx/cli.ts" "${SCRIPT_DIR}/${workload}.tsx" \
    -p "${SCRIPT_DIR}/tsconfig.json" --out-dir "${OUT}/${workload}" \
    --ir "${SCRIPT_DIR}/bench.ir.json"
  echo "bench tsx ${workload}: ${OUT}/${workload}/app.bundle.js"
done
