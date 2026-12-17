#!/usr/bin/env bash
# Compiles each benchmark workload's TSX screen with nb-tsx (type check
# included) into _build/bench_tsx/<workload>/: app.bundle.js and
# row_templates.ir.json, which `bench_gate --impl tsx` loads.
#
# Usage: bash examples/bench_gate/tsx/build.sh [W2 W8 ...]   (default: all)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
OUT="${ROOT}/_build/bench_tsx"
# Run nb-tsx outside any agent-session environment.
unset CLAUDECODE AI_AGENT

if [[ $# -eq 0 ]]; then
  set -- $(cd "${SCRIPT_DIR}" && ls -1 W*.tsx | sed 's/\.tsx$//')
fi

for workload in "$@"; do
  mkdir -p "${OUT}/${workload}"
  bun run "${ROOT}/tools/nb-tsx/cli.ts" "${SCRIPT_DIR}/${workload}.tsx" \
    -p "${SCRIPT_DIR}/tsconfig.json" --out-dir "${OUT}/${workload}" \
    --ir "${SCRIPT_DIR}/bench.ir.json"
  echo "bench tsx ${workload}: ${OUT}/${workload}/app.bundle.js"
done
