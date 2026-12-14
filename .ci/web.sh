#!/usr/bin/env bash
set -euo pipefail

npm ci --prefix bench/web --ignore-scripts --no-audit --no-fund
CHROME_PATH=$(node -p "require('./bench/web/node_modules/playwright').chromium.executablePath()")
export CHROME_PATH
test -x "$CHROME_PATH"
moon check --deny-warn --target wasm-gc headless platform/web examples/web_workbench
moon info --target wasm-gc headless platform/web examples/web_workbench
for pkg in headless platform/web examples/web_workbench; do
  diff -u "$pkg/pkg.generated.mbti" "_build/wasm-gc/debug/check/$pkg/${pkg##*/}.mbti"
done

node --test scripts/test_ui_actions.mjs scripts/test_ui_visual.mjs
node platform/web/js/test_explorer_files.mjs
node scripts/test_ui_tree.mjs
python3 -B scripts/build_web_workbench.py
python3 -B scripts/build_web_workbench.py --cross-browser
python3 -B scripts/test_ui_cli.py -v
export NATIVEBIT_TEST_WEB=1
python3 -B scripts/test_nativebit.py -v
python3 -B scripts/test_explorer.py -v

moon check --deny-warn --target wasm-gc examples/web_probe examples/web_probe/browser
moon check --deny-warn --target wasm examples/web_probe
moon test --target wasm-gc -p z23cc/nativebit/examples/web_probe
python3 -B scripts/run_web_probe.py
