# NativeBit Electron 35.0.0 baseline

This app provides the Electron workloads for two runners. The [macOS runner](../run_bench.py) collects W0–W7 and samples process trees. The [Windows runner](../../scripts/windows_acceptance.py) pairs W0, W1, W2 and W5 with the Windows workbench on the same PC.

Use this baseline for the shared **workbench**. See the [browser harness](../web/README.md)
for Logviewer scrolling and the [Explorer measurements](../../docs/phase6.md#本地构建记录)
for file import, search and sort. Record the Git revision and the display
configuration with each new result.

## macOS

Run from the repository root with Xcode, MoonBit, Python 3, Node.js and npm. The live runner reads both the native executable and the stripped preview Wasm. Installing Electron enables the peer comparison.

```sh
./scripts/build_macos_host.sh
moon build --target native --release --strip apps/workbench apps/workbench_gates
python3 -B scripts/nativebit.py release-check
python3 bench/run_bench.py --mode ci
npm install --prefix bench/electron-baseline --include=dev --no-package-lock --no-audit --no-fund
python3 bench/run_bench.py --mode live --out-json _build/bench/phase3_live_results.json
```

- **W0** measures from process launch to the first result line for Electron. The renderer signals after its second `requestAnimationFrame` callback. This is a startup proxy. NativeBit uses a Metal presentation timestamp.
- **W1** measures idle CPU and memory over 10 seconds by default. The runner includes descendant processes such as the renderer and GPU process.
- **W2–W7** cover list scrolling, streaming while typing, animation, 5K typing, scrolling during composition and concurrent windows. Browser frame intervals include display pacing. Compare total CPU and memory separately from rendering time.

The [preview check](../../docs/development.md#browser-preview) rebuilds the stripped Wasm-GC module and runs the Node interaction checks. The subsequent `ci` run also checks the native workbench and deterministic scripts before live measurement. Archive the JSON before repeating the live command with the same
output path. Record the refresh rate and power source with the results. The
[Phase 3 report](../../docs/phase3-benchmark-report.md) describes the original
60 Hz and 120 Hz display setup.

## Windows x64

Use the [Windows acceptance kit](../../docs/windows-acceptance.md) on a physical PC. From the directory containing `NativeBit.exe`, install the peer and replace the display description with the actual configuration.

```powershell
npm install --prefix bench/electron-baseline --include=dev --no-audit --no-fund
python scripts/windows_acceptance.py --bench W1 --idle-ms 10000 --display "GPU model, monitor, 120 Hz"
python scripts/windows_acceptance.py --bench W0 W2 W5 --display "GPU model, monitor, 120 Hz"
```

The runner alternates launch order over ten pairs per workload by default. W0 times both processes until the first result line. W1 samples idle CPU and working set for both process trees after each app reports `BENCH_IDLE_READY`. Use matching display scales and hardware compositing. W2 and W5 measure through the return of the NativeBit frame call including Present, or the next Electron animation frame callback. These measurements do not establish input-to-display latency. The WARP smoke test runs without publishing benchmark timings.
