# Native benchmark gate

Build the macOS host and the separate native executable from the workspace root.

```sh
bash scripts/build_macos_host.sh --min-macos 14.0
bash packages/runtime/quickjs/build.sh
bash bench/bench_gate/tsx/build.sh
MACOSX_DEPLOYMENT_TARGET=14.0 moon build --target native --release bench/bench_gate
_build/native/release/build/z23cc/nativebit_benchmarks/bench_gate/bench_gate.exe --workload W2 --impl signal
python3 -B bench/run_bench.py --mode compare
```

The executable accepts W2, W8, W3, W5, and W6 with `signal` or `tsx`.
Compare mode compiles the TSX screens and builds the release executable. By
default it runs three interleaved rounds for each of W2, W3, W5, W6, and W8.
It rotates the starting implementation each round and records the sampling
order in `round_orders`. Each invocation has a 120-second timeout.
It writes `_build/bench/compare_results.json` unless `--out-json` is supplied.
The JSON retains the sample records, verdicts, medians, environment disclosure,
and full source commit SHAs. Git SHAs gain a `-dirty` suffix when the worktree
has uncommitted changes. An unavailable implementation has a null SHA.

Signal is the reference. Every Signal round must match the first Signal round.
TSX is compared with the Signal round sampled in the same position.
For valid comparisons, `workloads.W2.tsx.paired.cpu_p95_ms` and the other
timing metrics report how often TSX was faster, tied or slower. The field
`median_delta_ms` is the median of the per-round differences (TSX minus
Signal). Negative values favor TSX. The timing gates still compare the two
implementations' separate medians, so a pass can include slower rounds.

| BENCH_JSON field | Meaning |
| --- | --- |
| `workload`, `impl` | Requested workload and implementation. |
| `valid`, `frames`, `accepted` | Validity, expected sample count and accepted frame count. Validity also requires GPU timing and the expected visible text count for each sample. |
| `cpu_p50_ms`, `cpu_p95_ms`, `cpu_p99_ms` | Nearest-rank thread CPU percentiles from scroll or cell write through submit return and result handling. |
| `elapsed_p50_ms`, `elapsed_p95_ms`, `elapsed_p99_ms` | Nearest-rank wall percentiles over the same interval. |
| `gpu_p50_ms`, `gpu_p95_ms`, `commit_complete_p95_ms` | GPU execution and commit-to-completion timing, collected after the CPU and wall clocks stop. |
| `shape_calls`, `shape_cpu_total_ms`, `shape_wall_total_ms`, `shape_cpu_p95_ms`, `shape_cpu_pct`, `glyph_hits`, `glyph_misses` | CoreText timing and rendering cache counters after warmup. Each TSX run must match Signal’s `shape_calls` and `glyph_hits`. |
| `node_counts`, `visible_text_counts`, `text_digests` | Live scene node count, visible text node count, and a digest of visible text, styling, and placement for each accepted sample. |
| `nbfp_digests` | FNV-1a hashes of the submitted NBFP base packets in accepted sample order. Full packet hashes are diagnostic only. |
| `normalized_nbfp_digests` | Required per-frame parity for the submitted NBFP header and draw stream. The digest ignores frame IDs, shape IDs, clip commands, and clip-induced quad range breaks. It preserves viewport size, scale, clear color, draw order, shape spans and placement, and quad geometry and paint. |
| `overlay_digests` | Editor frame digests of the decoded NBFP quad rectangles and colors in paint order. Compare requires the same digest in each corresponding W3, W5, and W6 frame. |
| `app_handler_calls` | TSX only. Application handler calls per sampled step, the actions `dispatch_pending` ran. Compare judges this count. |
| `js_entries` | TSX only. QuickJS entries per sampled step, dispatch and flush alike. Must be zero on every W2, W3, W5, and W6 sample. W8 reports the count. |
| `write_route_p50_ms`, `write_route_p95_ms` | TSX only. From the host input to `dispatch_pending` returning: for W8 the key routing and the handler. Inside the timed interval. |
| `timed_interval`, `tsx_notes` | TSX only. The timed interval and the setup disclosures below. |

Signal writes the cell's signal before running its usual frame and submit
path. Each renderer uses a 2160×1400 offscreen target at 2× with the same
macOS host resources. W2 has 20 warmup frames and 240 samples with the
workbench W2 scroll sequence and 20 pt rows. Each mounted row is a row box,
an inner row box (centered, growing, gap 8) and the label: the shape the TSX
row template renders, so both versions mount the same nodes. W8 has 60 warmup
writes and 600 samples over a 20-row, 50-column grid. Each write changes one
cell in row-major order.

After an accepted submit, the executable walks the actual scene in child order
and includes text whose layout rectangle intersects the viewport and ancestor
clips. For each entry it records font size, text color, wrapping, resolved
color and opacity, code text mode, and the absolute and clipped bounds snapped
to device pixels. The text itself is prefixed with its UTF-16 code-unit length
and a colon. The digest uses an FNV-1a key hash over the combined UTF-16
string. The executable computes both frame hashes after the timed interval.
W2 expects 35 visible labels per sampled frame and W8 expects all 1,000
cells. Compare mode requires matching digests and at most 5% difference from
Signal's scene node count in every corresponding frame. It compares the TSX
median of the round p95s for W2 and p99s for W8 with Signal's, for CPU and
elapsed time separately. Equality passes. A failed parity or sample validity
check makes the implementation invalid and gives the compare command a
nonzero exit status. Timing failures are recorded in the JSON verdict.

The native CI gate runs the benchmark package tests with a deterministic
shaper and submit callback. Compare mode collects local timings separately.

## Editor workloads

See [shared inputs and layout](workloads/README.md) for the host API. The W3
append and replace generators run on the host. W5 uses a 5120×2880 offscreen
target for its single field. W6 uses a 2160×1400 target and a virtual list
under a composing field.

| Workload | Scene nodes in timed frames | Timing gate |
| --- | --- | --- |
| W3 | 13 nodes. Root, field box and text, log box and nine text entries. | Frame elapsed p95. |
| W5 | 3 nodes. Root, field box and text. | Thread CPU p95. |
| W6 | 145 or 157 nodes across scroll buckets. Root, field box and text, list and three nodes per mounted row. | Scroll elapsed p95. |

The W6 record includes `discard_ime`, `marked_preserved`,
`ime_l1a_l4_dispatches` and `ime_l1a_l4_dispatches_basis`. Compare requires
zero discards, the exact marked string still active, and zero non-IME
dispatches on Signal and TSX in each W6 round. W6 scrolls after starting
composition and sends no further keys, so its key count is zero by
construction. The `cmd-palette-ime` test delivers keys during live
composition and verifies they do not leave IME.

The editor scenes use the production Signal overlay path; TSX shares Signal's
driver. No other rectangles are painted in these fixtures. The overlay digest
therefore covers the caret, selection, and marked underlines as submitted,
including their pixel geometry, paint color, and order.

The existing native benchmark CI step runs these deterministic Signal checks
through the production key dispatcher.

| Gate | Signal scene in `focus_ime_wbtest.mbt` |
| --- | --- |
| `focus-keymap` | Tab enters the roving toolbar, Right moves to its next control, Tab leaves for Jump Top, and Primary+Shift+S routes globally with either Cmd or Ctrl as the primary modifier. |
| `cmd-palette-ime` | Cmd+K opens a trapped palette. The marked `liebiao` leaves the committed query empty, Cmd+M is consumed by IME, and the exact commit `列表` reaches the query. Cocoa Ctrl+N with the move-down selector routes the palette's move command. Return routes its activate command, and closing the palette restores editor focus and retires the palette IME session. |

Signal discards zero compositions during the test. After a successful commit,
Signal retires a clean session without emitting a discard.

## TSX

Each workload's screen is `tsx/<workload>.tsx`. `tsx/build.sh` compiles each
screen with nb-tsx, which runs `bun check` first, into
`_build/bench_tsx/<workload>/`. The contract is `tsx/bench.ir.json`, and
`tsx/bench.d.ts` declares its form operation for the type checker.
`--impl tsx` loads the bundle into QuickJS-NG and mounts it on a
`runtime_abi.RuntimeHost`. Each step writes the host input, runs
`dispatch_pending` and `drain`, then calls `flush`. `flush` runs the bundle's
flush, then `begin_frame`, submit and `on_submit_result`, and passes the
host's submit result back.

- The mount root is each screen's root box, so node counts match Signal.
- Data stays on the host. It sets W2 and W6 rows as the synthetic count and
  scrolls the list by key. It writes W3's log labels through
  `nb_rt_set_text`, finding each one by its own style.
- W8 sends F1, which the root `Keymap` routes to the handler. The handler
  sets one cell, and the bundle's flush applies it with `nb_rt_set_text`.
- The editors are managed `Field`s, multiline for W3 and W6, styled like
  Signal's fields. Typing and composition go to the field and the in-bench
  form backend, not to script. The driver draws the field overlay, as it
  does for Signal.

Compare requires these app handler calls in every sampled step: 0 for W2,
W3, W5 and W6, and exactly 1 for W8. Compare also requires zero QuickJS
entries on each W2, W3, W5 and W6 sample. W8 reports two entries per write,
one to dispatch and one to flush.

Disclosures:

- Setup flushes and submits the mounted frame before warmup. Keys route only
  against an accepted frame, so without it W8's first write is dropped.
- The bundles run with QuickJS's default budgets, as real hosts do. Loading
  and mounting get the startup budget (250 ms); each per-frame entry
  (dispatch, flush, drain) gets 16 ms. W8 mounts 1,000 texts in one entry.
- `bench_gate` links `libnb_qjs.a` itself. Moon does not pass a library's link
  flags on to an executable. `scripts/check_js_runtime_isolation.py` allows
  this one manifest in `ARCHIVE_LINKERS`. The zero-JS roots still cannot reach
  `packages/runtime/`.
- The timed step also holds TSX-only bookkeeping: two `js_entries` reads, two
  clock reads for `write_route` and three counter appends.
- W8's handler computes the cell index and the value string itself. Signal
  gets both precomputed in the workload input, before the timer starts.
  A key carries no data, so the bundle cannot receive them.
- W6's composition starts in warmup. The report covers the 60 scroll frames
  after it.

`tsx_multiline_wbtest.mbt` drives the multiline `Field` in
`tsx/Multiline.tsx`. It covers line breaks in the seed, a paste and a reload,
an over-budget backend value, Enter at the length budget, and line moves and
deletion, batched or frame by frame.

The white-box tests check six W2 checkpoints, nine W8 checkpoints, and
every sampled W3, W5, and W6 frame. They check Signal and TSX against each
other and verify the TSX handler and zero-entry counts. Compare mode checks
every timed frame on all five workloads.

`tsx_focus_wbtest.mbt` runs the focus gates on the TSX path. The screens are
`tsx/FocusKeymap.tsx` and `tsx/CmdPalette.tsx`. CI compiles the screens
before it runs the package tests.
