# Web TSX smoke

Run `node platform/web_signal/js/test_tsx_web_host.mjs` from the repository root.
The runner compiles `App.tsx` with Bun, builds the Wasm-GC entry with Moon,
and tests the two together in Node and Chromium. Set `CHROME_PATH` to a
Chromium executable if needed. Set `PLAYWRIGHT_MODULE` to the absolute path
to a local Playwright ESM entry to run the browser test through Playwright.

To embed a compiled bundle, pass its default export and the exact
`row_templates.ir.json` text to `startTsxApp(canvas, mirror, wasmURL, options)`.
Deploy a fresh bundle instance per mounted session. The foreign library in
this directory shows how to export the `SignalWebDriver` methods and the 20
frozen `nb_rt_*` operations. Supply your application's `FormPort` and optional
accepted-frame AX encoder returning an `AxEncodedPacket` when creating the driver. The smoke fixture uses a
local in-memory form backend and generates a small NBAX v7 packet to exercise
the wire handshake while the shared signal AX producer is integrated.

Export `nb_tsx_sync_input()` forwarding to `SignalWebDriver::sync_input` to
publish focus before browser text input without drawing. A Retry returns
`1` and keeps plain characters in the ordered key queue. Entries without
this optional export use that fallback until the next settled frame.
Run `node bench/web/verify_focus.mjs` with Playwright to test both hosts.

`appJsCalls` counts component setup and discrete action dispatch. `bundleCalls`
counts all seven JS lifecycle imports, including runtime flush and drain. A
pure scroll advances neither counter. `connectSse(url, options)` attaches a
fetch stream to the session and delivers its callbacks during a safe drain.
Session disposal closes all attached streams and drops queued work.

The live browser handle exposes `wake()` to schedule a frame after a change
in an external FormPort. The driver observes statuses read by the bundle
before flushing reactive writes. If drain or flush refuses a step, the
browser reports the error through the optional `onError` callback, and the
next wake can retry the pending work.
