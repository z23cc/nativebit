# Browser replays and Logviewer benchmarks

Use Node.js 24 from the repository root. Install the pinned Playwright
dependencies and both browser engines once. The commands below use a POSIX shell.

```sh
npm ci --prefix bench/web --ignore-scripts --no-audit --no-fund
PLAYWRIGHT_SKIP_BROWSER_GC=1 bench/web/node_modules/.bin/playwright install chromium webkit
```

## Choose the build

- For the minimal Web preview, run `python3 -B scripts/nativebit.py release-check` from a source checkout. The [budget and Node checks](../../docs/development.md#browser-preview) require no browser installation.
- For the shared workbench, follow the [Chrome and cross-browser commands](../../docs/development.md#web-workbench). Its budget includes production JavaScript and HTML.
- For an external application, keep the matching [SDK snapshot](../../docs/sdk.md) with the results. Start a fixed build with `run` or serve a packaged site. A `dev` restart can change the URL and interrupt sampling.

## Explorer replay

The first command exercises the importer in Node. The second generates and
serves an external Explorer project, then runs the [replay](verify_explorer.mjs)
in Chromium and WebKit. Without `NATIVEBIT_TEST_WEB=1`, the Python suite skips
the browser case.

```sh
node platform/web/js/test_explorer_files.mjs
NATIVEBIT_TEST_WEB=1 python3 -B scripts/test_explorer.py -v
```

To test an existing [packaged site](../../docs/package-app.md#run-the-packaged-explorer),
start its server first. Pass the actual site URL to the runner in another
terminal. Set `EXPLORER_SCREENSHOTS` to a directory to keep screenshots.

```sh
node bench/web/verify_explorer.mjs http://127.0.0.1:8000/
```

Expect a `WEB_EXPLORER_PASS` line for each engine. At DPR 2 the replay changes
the viewport from 1060 × 720 to 390 × 600 and back. It checks search and sort
cancellation, two 120,000-line files, worker creation and termination, startup
fallback, a failed batch and copy during replacement. It uses a synthetic
drop and a clipboard substitute. [Safari and assistive technology](../../docs/device-evidence.md#safari)
have a separate manual procedure.

For the other templates and the shared workbench, see the [browser commands](../../docs/development.md#web-workbench).

## Logviewer benchmark

Build and serve the standalone Logviewer template from the repository root. The CLI serves a Release-stripped Wasm-GC build and prints a loopback URL. Keep that process running during measurements.

```sh
python3 scripts/nativebit.py new /tmp/nativebit-logs --template logviewer
python3 scripts/nativebit.py doctor /tmp/nativebit-logs --target web
python3 scripts/nativebit.py run /tmp/nativebit-logs --target web
```

In another terminal, replace `PORT` with the port printed by the server. Keep the browser in the foreground. The benchmark opens Chromium and WebKit in sequence at 1060 × 720 CSS pixels and DPR 1.

```sh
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

## Video

Run `node bench/web/verify_video.mjs` to build the Wasm-GC fixture and run the
Signal player, video adapter and Canvas surfaces in Chromium and WebKit. Each
engine reports a missing H.264 codec explicitly. The suite requires at least
one real decode. Two loopback ports exercise CORS without external services.

At 1.0 s the browser and desktop probes sample the sky (30, 30), moving sun
(130, 94) and ridge (60, 175) of the generated 320 × 180 clip. Expected RGB
values are (246, 188, 137), (255, 246, 201) and (35, 72, 92). The tolerance
is 12 per channel for YUV conversion and browser color management (WebKit
varied by up to 10). Alpha must be 255. A limited-range white or a second
sRGB conversion falls outside these bounds.

## Effects

Run `node bench/web/verify_effects.mjs` to draw the fixed and random programs of
`packages/nativebit/effect/samples` with WebGL in Chromium and WebKit and compare
every pixel with the CPU version. It then takes the WebGL context and the canvases
away from a window, and runs one without WebGL 2. A browser that has no WebGL 2
to begin with fails the suite.
