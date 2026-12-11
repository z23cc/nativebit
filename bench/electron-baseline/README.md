# NativeBit Electron Baseline Harness (`W0`–`W7`)

Minimal peer Electron/Chromium application for fair process-tree comparison against `examples/workbench` (`docs/phase3-spec.md` §4.3.2).

## Methodology Alignment
- **W0 (Cold Startup)**: Measures `posix_spawn` → first post-paint `requestAnimationFrame` + compositor commit (`bench-first-paint`), explicitly **not** `ready-to-show`.
- **W1 (10s Idle)**: Measures whole-process-tree memory (`phys_footprint` across Main + Renderer + GPU + Helper processes) and `proc_pid_rusage` CPU% after initial settle.
- **W2–W5, W7**: Mirrors 100k VirtualList scroll, stream/typing latency, spring transform animation, 5K single-field typing, and dual-window + inspector concurrency.

## Setup (optional, for fixed-hardware comparison)
```bash
cd bench/electron-baseline
npm install
cd ../..
python3 bench/run_bench.py --mode live
```
