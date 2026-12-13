# Logviewer Web benchmark

Build and serve the standalone Logviewer template from the repository root. The CLI serves a Release-stripped Wasm-GC build and prints a loopback URL. Keep that process running during measurements.

```sh
python3 scripts/nativebit.py new /tmp/nativebit-logs --template logviewer
python3 scripts/nativebit.py run /tmp/nativebit-logs --target web
```

In another terminal, install the pinned Playwright dependencies and run the benchmark with the URL printed by the server. Keep the browser in the foreground. The benchmark opens Chromium and WebKit in sequence at 1060 × 720 CSS pixels and DPR 1.

```sh
npm ci --prefix bench/web --ignore-scripts --no-audit --no-fund
bench/web/node_modules/.bin/playwright install chromium webkit
node bench/web/logviewer.mjs http://127.0.0.1:PORT/ > logviewer.json
node bench/web/logviewer.mjs http://127.0.0.1:PORT/ --cycles 100 > logviewer-cycles.json
```

The runner writes one JSON object with a result per browser. It exits nonzero if a browser fails to start, an invariant fails, or the wheel workload fails to advance the log rows. Timing and heap values are observations. Compare runs on the same machine, browser versions, power mode and display refresh rate.

| Field | Measurement |
| --- | --- |
| `firstAcceptedMs` | Time since navigation start at the first successful host submit, including download and instantiation. |
| `counters` | Host rAF callbacks and accepted frames, live Scene nodes (stat 18), cumulative layouts (19), cumulative submit attempts (20), and reported JS heap bytes. Heap is `"N/A"` when the browser omits the API. |
| `idle` | Counter deltas after fonts and frames settle, over at least 10 seconds without input. rAF, submit attempts and accepted frames must all have zero delta. |
| `scroll` | One 20 CSS px wheel step per display callback, with 30 warm-up steps and 120 measured steps. Includes raw rAF intervals, host rAF callback duration including the Wasm step, their p95s, the renderer's rolling submit p95, counter deltas including warm-up, and the first mirrored row position before and after the workload. |
| `lifecycle` | Optional same-document remounts on the original canvas, followed by a final dispose. Each dispose checks listener deregistration, ResizeObserver disconnection, shape and icon release calls, the Scene stat, cleared mirror and IME resources, removal of the debug handle, and stopped frame work. Each remount needs a fresh host and an accepted first frame. |

The lifecycle probe runs in a separate page. It accounts for explicit host registration and release calls and observable session state. JS heap readings cover browser-reported JS memory. GPU and Wasm memory reclamation require separate measurement.
