# Benchmarks and size budgets

[Documentation](README.md) · [Benchmark tools](../bench/bench_gate/README.md) · [Browser tests](../bench/web/README.md)

Each table names the commit it was measured at. Timings come from one Apple M5 Max unless a section says otherwise.

## Signal and TSX

On macOS, follow the [native benchmark setup](../bench/bench_gate/README.md), then run `python3 -B bench/run_bench.py --mode compare`. The default run interleaves three rounds of Signal and TSX for W2, W3, W5, W6 and W8. These cover list scrolling, editing, IME composition and key handling.

Open `_build/bench/compare_results.json` to check each workload. Signal supplies the reference frames. Matching draw output and passing the timing thresholds are separate results. A successful command can still report a timing failure.

### W2 · Scrolling 100,000 rows

At [`8aaca52`](https://github.com/z23cc/nativebit/commit/8aaca52de86b17e8241294c20d96590407fa7f59), Signal and TSX matched on visible text and normalized drawing commands across 11,520 accepted frames. TSX passed both timing thresholds over 24 interleaved rounds on an Apple M5 Max running macOS 27.3.

| Median of per-round p95s | Signal | TSX | Rounds with lower TSX time |
|---|---:|---:|---:|
| Thread CPU | 0.5241 ms | 0.5176 ms | 17 of 24 |
| Elapsed | 0.5726 ms | 0.5671 ms | 15 of 24 |

To repeat the W2 check after the [native setup](../bench/bench_gate/README.md), run this from the repository root and inspect `verdict` in the output file.

```sh
MACOSX_DEPLOYMENT_TARGET=14.0 python3 -B bench/run_bench.py --mode compare \
  --workloads W2 --rounds 24 --out-json _build/bench/w2.json
```

### W2 · Earlier TSX renderer comparison

At [`d0d9b54`](https://github.com/z23cc/nativebit/commit/d0d9b54d5008682f073b5b508fdfe6bdb1ceff23), each TSX row owns its fixed template subtree. Scrolling no longer allocates a separate Signal handle and cleanup callback for every child. A separate 36-round comparison rotated the order of the two TSX versions and the Signal reference. Each value is the median of the per-round p95s, measured in milliseconds.

| W2 metric | TSX before (`9d57bcb`) | TSX after (`d0d9b54`) | Signal (`d0d9b54`) |
|---|---:|---:|---:|
| Thread CPU p95 | 0.5006 | 0.4927 | 0.5099 |
| Elapsed p95 | 0.5059 | 0.4994 | 0.5163 |

The updated TSX renderer beat the previous version in 21 of 36 rounds for each metric. The gains were small and varied with system load. These results cover W2 only.

## Partial repaint

Applications still submit complete frames. Set desktop flags before launch. Remove them to return to full drawing.

| Renderer | Default | How to check |
|---|---|---|
| [Web Canvas](phase7.md#713-web-局部重绘) | Automatic | [`inspect --damage`](ui-testing.md) reports pixels copied to the display canvas |
| [macOS Metal](phase7.md#714-macos-metal-局部重绘) | Full | Set `NATIVEBIT_METAL_DAMAGE=1` and read `NB_METAL_DAMAGE` on exit. [Measured costs](#metal-repaint-costs) vary between typing and scrolling |
| [Windows x64 D3D11](phase7.md#715-windows-d3d11-局部重绘) | Full | Set `NATIVEBIT_D3D11_DAMAGE=1` and read `NB_D3D11_DAMAGE` on exit. [Compare WARP pixels and check DXGI on hardware](windows-acceptance.md#局部重绘对照) |

Desktop counters measure the area drawn, excluding copies to the display buffer. Measure frame time on the target device before enabling partial repaint by default.

## Metal repaint costs

On an M5 Max at `1454ec5`, 5K text entry took 0.639 ms of GPU time per frame with default rendering and 0.152 ms with partial repaint. A scrolling list took 0.164 and 0.192 ms respectively. These are medians of five run medians from the offscreen W5 and W2 workloads. They include the full texture copy when the backing is used. [Reproduce the measurements](phase7.md#714-macos-metal-局部重绘) with the workbench and the [4K grid benchmark](../bench/metal_damage.m).

## Log viewer resource checks

These measurements come from [Phase 5.3](phase5-spec.md#53-资源与性能验收). The 7.4 verification covers the benchmark build and recording tests.

- **macOS** · The Signal app passed 30 seconds each of idle and scroll checks and 100 window cycles in one process. From window 11 to 100, resident memory grew by 2.12 MiB, down from 32.41 MiB before the fix. Each close left zero live windows and zero in-flight submissions. After two stalled runs, the [30-minute Signal scroll check](phase5-spec.md#53-资源与性能验收) passed on `6bf6572`. All 30 samples reported a visible window, and each minute added at least 516 accepted frames. After five minutes of warmup, RSS stayed between 91.92 and 92.31 MiB.
- **Web** · Chromium 151 and WebKit 26.5 each completed 100 remounts of the Signal app on the same canvas. Every disposal left zero tracked listeners, observers, shapes, icons, Scene nodes and pending frames. At 1060 × 720 and DPR 1, both browsers held 165 live nodes before scrolling and recorded no animation frame callbacks, accepted frames or submit attempts during 10 seconds of idle time. GPU and Wasm heap reclamation were not measured.

See [macOS commands and sampling details](phase5-spec.md#53-资源与性能验收), the [browser benchmark](../bench/web/README.md) and the [Windows W1 workbench test](windows-acceptance.md#同机基准).

## Desktop comparison

These are [Phase 3 measurements](phase3-benchmark-report.md) from 2026-12-11 on an Apple M5 Max with 128 GiB RAM, macOS 27.0.1, AC power, a warm file cache and Metal validation disabled. CPU and memory figures cover the process tree. NativeBit opened on a 60 Hz display and Electron on a 120 Hz display.

| Workload | NativeBit | Electron 35.0.0 |
|---|---:|---:|
| Stripped workbench executable / Electron.app | 2.66 MiB | 243.59 MiB |
| W0 · Startup p50, 10 launches | 228.7 ms | 396.7 ms |
| W1 · Idle CPU over 10 s | 0.0606% | 5.1501% |
| W1 · Idle RSS | 110.6 MiB | 450.5 MiB |
| W2 · 100k-row scroll, total CPU over 240 frames | 688 ms | 1,170 ms |
| W3 · Stream and typing, total CPU over 120 frames | 353 ms | 916 ms |
| W5 · 5K typing, total CPU over 60 frames | 213 ms | 717 ms |
| W7 · Three windows, physical footprint | 382.7 MiB | 764.0 MiB |

For W0, NativeBit used Metal presentation timestamps and Electron signaled after two animation frame callbacks. Those endpoints differ. See the [benchmark harness](../bench/electron-baseline/README.md) for reproduction and the separate Windows protocol.

## Engine CPU cost

The first three cases of the [128-row benchmark](../packages/nativebit/engine/frame_bench_test.mbt) measure reconciliation and packet encoding in isolation. Each entry is the median of five run means on the same M5 Max, alternating the two builds. These timings exclude view construction, layout, host submission and GPU work.

| Operation | Before (`d166935`) | After (`1fd6a37`) |
|---|---:|---:|
| Reconcile unchanged keys | 24.74 µs | 14.88 µs |
| Shift the visible range by one row | 25.34 µs | 17.85 µs |
| Encode 128 visible rectangles | 9.22 µs | 6.79 µs |

```sh
moon bench --target native --release packages/nativebit/engine/frame_bench_test.mbt
```

The fourth case includes both reconciliation and layout. It alternates two prebuilt trees of 128 keyed rows, each with an empty child, shifting the key range by one. On an M5 Max with MoonBit 0.1.20261207, the median of five native Release run means was 39.28 µs at `c6e9224` and 24.99 µs at `00df894` with the same benchmark file. This synthetic case excludes text shaping, drawing and presentation.

## One visible text update

Run `python3 -B bench/compare_root_frames.py` from a checkout with commit
`9263c3bd7` available locally. The script puts the same [benchmark](../tests/microbench/root_frame_bench_test.mbt)
in an archive of that revision and the current workspace, then alternates the
two builds for five rounds with the same MoonBit toolchain and wasm-gc release settings.

Each frame updates the third text cell in row 11 of the first column. The tree
has 100 columns, 20 rows per column and four fixed-size text cells per row.
Timing starts at the signal write and includes acceptance by the in-memory host.
The benchmark verifies one accepted frame per update. It excludes native drawing.
The ordinary frame must take at most twice the median of the five baseline run
means. The script reports the same measurement with `WorkbenchExt` installed separately.

## Web size budgets

Release measurements of 25 December 2026, with every component of the [parity table](parity.md) merged, cover two Web builds. The [preview](../examples/web_preview/) tracks dead code elimination. The [workbench](../apps/web_workbench/) includes the browser host, text input and accessibility.

| Signal release build | Measured | CI limit |
|---|---:|---:|
| Preview Wasm, uncompressed | 97,535 B | 98,200 B |
| Preview defined functions / imports | 483 / 0 | 484 / 0 |
| Workbench Wasm, JS and HTML | 572,191 B | 600,000 B |
| Workbench assets, gzip | 235,909 B | 240,000 B |

The workbench build runs the MoonBit toolchain's `moon-wasm-opt --closed-world -Os --gufa --converge` after linking and bundles its JavaScript with the esbuild version pinned in [bench/web](../bench/web/package.json). The browser tests, benchmark and local server use the optimized `_build/dist/web_workbench.wasm` and `_build/dist/app.mjs`. Moon's intermediate Wasm stays in its build cache. Keep both `moon` and `moon-wasm-opt` on PATH.

The preview limit is a working budget under the unchanged `102,400 B` (100 KiB) and zero-import red lines; [`bench/run_bench.py`](../bench/run_bench.py) records the measured section breakdown behind each change to it. The workbench download budget is enforced at build time. The workbench total includes its Wasm, production JavaScript and HTML. Each file is compressed separately at gzip level 9. The [four templates and RequestLab](phase7.md#74-本地验证记录) are measured separately. The workbench limits apply only to the workbench.
