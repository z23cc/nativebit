# Native benchmark gate

Build the macOS host and the separate native executable from the module root.

```sh
bash scripts/build_macos_host.sh --min-macos 14.0
MACOSX_DEPLOYMENT_TARGET=14.0 moon build --target native --release examples/bench_gate
_build/native/release/build/examples/bench_gate/bench_gate.exe --workload W2 --impl elm
python3 -B bench/run_bench.py --mode compare --workloads W2,W8
```

The executable accepts W2 and W8 with `elm`, `signal`, or `tsx`. The TSX
dispatch arm currently emits `status: "unavailable"`. Compare mode builds the
release executable and runs three interleaved rounds per workload by default.
It rotates the starting implementation each round and records the sampling
order in `round_orders`. Each invocation has a 120-second timeout.
It writes `_build/bench/compare_results.json` unless `--out-json` is supplied.
The JSON retains the sample records, verdicts, medians, environment disclosure,
and full source commit SHAs. Git SHAs gain a `-dirty` suffix when the worktree
has uncommitted changes. An unavailable implementation has a null SHA.

| BENCH_JSON field | Meaning |
| --- | --- |
| `workload`, `impl` | Requested workload and implementation. |
| `status` | `unavailable` for the TSX placeholder. |
| `valid`, `frames`, `accepted` | Validity, expected sample count and accepted frame count. Validity also requires GPU timing and the expected visible text count for each sample. |
| `cpu_p50_ms`, `cpu_p95_ms`, `cpu_p99_ms` | Nearest-rank thread CPU percentiles from scroll or cell write through submit return and result handling. |
| `elapsed_p50_ms`, `elapsed_p95_ms`, `elapsed_p99_ms` | Nearest-rank wall percentiles over the same interval. |
| `gpu_p50_ms`, `gpu_p95_ms`, `commit_complete_p95_ms` | GPU execution and commit-to-completion timing, collected after the CPU and wall clocks stop. |
| `shape_calls`, `shape_cpu_total_ms`, `shape_wall_total_ms`, `shape_cpu_p95_ms`, `shape_cpu_pct`, `glyph_hits`, `glyph_misses` | CoreText timing and rendering cache counters after warmup. |
| `node_counts`, `visible_text_counts`, `text_digests` | Live scene node count, visible text node count, and a digest of visible text, styling, and placement for each accepted sample. |
| `nbfp_digests` | FNV-1a hashes of the submitted NBFP base packets in accepted sample order. Packet hashes are diagnostic only. |

Elm dispatches a message and Signal writes the cell's signal before running
their usual frame and submit paths. Each renderer uses a 2160×1400 offscreen
target at 2× with the same macOS host resources. W2 has 20 warmup frames and
240 samples with the workbench W2 scroll sequence and 20 pt rows. Each
mounted row has a box and a label to match Signal's virtual-list row API. W8
has 60 warmup writes and 600 samples over a 20-row, 50-column grid. Each write
changes one cell in row-major order.

After an accepted submit, the executable walks the actual scene in child order
and includes text whose layout rectangle intersects the viewport and ancestor
clips. For each entry it records font size, text color, wrapping, resolved
color and opacity, code text mode, and the absolute and clipped bounds snapped
to device pixels. The text itself is prefixed with its UTF-16 code-unit length
and a colon. The digest uses the existing FNV-1a key hash over the combined
UTF-16 string. The executable computes both frame hashes after the timed
interval. W2 expects 35 visible labels per sampled frame and W8 expects all
1,000 cells. Compare mode requires matching digests and at most 5% difference
from Elm's scene node count in every corresponding frame. It compares the
median of the round p95s for W2 and p99s for W8 with Elm, for CPU and elapsed
time separately. Equality passes. A failed parity or sample validity check
makes the implementation invalid and gives the compare command a nonzero
exit status. Timing failures are recorded in the JSON verdict.

The native CI gate runs the benchmark package tests with a deterministic
shaper and submit callback. Compare mode collects local timings separately.
