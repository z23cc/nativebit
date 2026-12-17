import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  aggregateWorkload,
  compareParity,
  digestSeries,
  median,
  nearestRankPercentile,
  parseArgs,
  summarizeRun,
  summarizeTimings,
} from "./web_report.mjs";

describe("web_report helpers", () => {
  it("computes nearest-rank percentiles matching bench/run_bench.py", () => {
    const samples = Array.from({ length: 100 }, (_, i) => i + 1);
    assert.equal(nearestRankPercentile(samples, 50), 50);
    assert.equal(nearestRankPercentile(samples, 95), 95);
    assert.equal(nearestRankPercentile(samples, 99), 99);
    assert.equal(nearestRankPercentile([3.1234, 1.5678, 2.9999], 50), 3);
    assert.throws(() => nearestRankPercentile([], 50));
  });

  it("computes medians for odd and even counts", () => {
    assert.equal(median([5, 1, 3]), 3);
    assert.equal(median([1, 2, 3, 4]), 2.5);
    assert.deepEqual(summarizeTimings([1, 2, 3, 4, 5]), {
      p50_ms: 3,
      p95_ms: 5,
      p99_ms: 5,
    });
  });

  it("rejects empty --workloads", () => {
    assert.throws(() => parseArgs(["--workloads", ""]), /at least one workload/);
    assert.throws(() => parseArgs(["--workloads", ",,"]), /at least one workload/);
    assert.throws(() => parseArgs(["--workloads"]), /requires a comma-separated list/);
  });

  it("compares parity across text digests, overlay digests, and node counts", () => {
    const elm = {
      text_digests: ["aaa", "bbb"],
      overlay_digests: ["o1", "o2"],
      node_counts: [100, 100],
    };
    const exact = {
      text_digests: ["aaa", "bbb"],
      overlay_digests: ["o1", "o2"],
      node_counts: [105, 95],
    };
    assert.deepEqual(compareParity(elm, exact, { workload: "W3", expectedFrames: 2 }), {
      match: true,
      mismatch_count: 0,
      mismatches: [],
    });

    const bad = {
      text_digests: ["aaa", "DIFF"],
      overlay_digests: ["o1", "ODIFF"],
      node_counts: [100, 106],
    };
    const res = compareParity(elm, bad, { workload: "W3", expectedFrames: 2 });
    assert.equal(res.match, false);
    assert.equal(res.mismatch_count, 3);
    assert.deepEqual(
      res.mismatches.map((m) => [m.frame, m.component]),
      [
        [2, "text_digest"],
        [2, "overlay_digest"],
        [2, "node_count"],
      ],
    );
  });

  it("fails closed when frames are missing across all implementations", () => {
    const makeIncomplete = (impl) => ({
      workload: "W5",
      impl,
      frames: 60,
      accepted: 59,
      expected_visible: 1,
      ax_publish_count: 59,
      frame_ms: Array(60).fill(0.2),
      node_counts: Array(59).fill(3),
      visible_text_counts: Array(59).fill(1),
      text_digests: Array(59).fill("aaa"),
      overlay_digests: Array(59).fill("ooo"),
      nbfp_digests: Array(59).fill("ppp"),
      parity_errors: [],
      ...(impl === "tsx" ? { app_handler_calls: Array(60).fill(0), bundle_calls: Array(60).fill(0) } : {}),
    });
    const agg = aggregateWorkload("W5", {
      elm: [makeIncomplete("elm")],
      signal: [makeIncomplete("signal")],
      tsx: [makeIncomplete("tsx")],
    });
    assert.equal(agg.parity.status, "invalid");
    assert.equal(agg.implementations.elm.valid, false);
    assert.equal(agg.implementations.signal.valid, false);
    assert.equal(agg.implementations.tsx.valid, false);
    assert.equal(agg.parity.vs_elm.signal.match, false);
  });

  it("fails closed on identical decode errors across all implementations", () => {
    const makeDecodeErr = (impl) => ({
      workload: "W3",
      impl,
      frames: 120,
      accepted: 120,
      expected_visible: 10,
      ax_publish_count: 120,
      frame_ms: Array(120).fill(1.0),
      node_counts: [],
      visible_text_counts: [],
      text_digests: [],
      overlay_digests: [],
      nbfp_digests: [],
      parity_errors: Array.from({ length: 120 }, (_, i) => ({
        frame: i + 1,
        error: "packet_decode_error",
      })),
      ...(impl === "tsx" ? { app_handler_calls: Array(120).fill(0), bundle_calls: Array(120).fill(0) } : {}),
    });
    const agg = aggregateWorkload("W3", {
      elm: [makeDecodeErr("elm")],
      signal: [makeDecodeErr("signal")],
      tsx: [makeDecodeErr("tsx")],
    });
    assert.equal(agg.parity.status, "invalid");
    assert.ok(agg.parity.invalid_reasons.length >= 3);
    assert.equal(agg.parity.vs_elm.signal.match, false);
    assert.equal(agg.parity.vs_elm.tsx.match, false);
  });

  it("folds TSX app_handler_calls_ok into run validity", () => {
    const badTsx = {
      workload: "W2",
      impl: "tsx",
      frames: 2,
      accepted: 2,
      expected_visible: 35,
      ax_publish_count: 2,
      frame_ms: [1.0, 1.0],
      node_counts: [167, 167],
      visible_text_counts: [35, 35],
      text_digests: ["d1", "d2"],
      nbfp_digests: ["p1", "p2"],
      parity_errors: [],
      app_handler_calls: [0, 1],
      bundle_calls: [0, 2],
    };
    const summary = summarizeRun(badTsx, { expectedFrames: 2 });
    assert.equal(summary.app_handler_calls_ok, false);
    assert.equal(summary.valid, false);
  });

  it("aggregates rounds and exposes deterministic digest hashes", () => {
    const makeRaw = (impl, ms) => ({
      workload: "W2",
      impl,
      frames: 2,
      accepted: 2,
      expected_visible: 35,
      ax_publish_count: 2,
      frame_ms: [ms, ms + 1],
      node_counts: [140, 140],
      visible_text_counts: [35, 35],
      text_digests: ["d1", "d2"],
      nbfp_digests: ["p1", "p2"],
      parity_errors: [],
      ...(impl === "tsx" ? { app_handler_calls: [0, 0], bundle_calls: [0, 0] } : {}),
    });
    const summary = summarizeRun(makeRaw("tsx", 2.0), { expectedFrames: 2 });
    assert.equal(summary.valid, true);
    assert.equal(summary.app_handler_calls_ok, true);
    assert.equal(summary.ax_publish_count, 2);
    assert.equal(summary.parity_digest.text_digests_sha256, digestSeries(["d1", "d2"]));

    const agg = aggregateWorkload(
      "W2",
      {
        elm: [makeRaw("elm", 3.0), makeRaw("elm", 4.0), makeRaw("elm", 5.0)],
        signal: [makeRaw("signal", 1.0), makeRaw("signal", 2.0), makeRaw("signal", 3.0)],
        tsx: [makeRaw("tsx", 1.5), makeRaw("tsx", 2.5), makeRaw("tsx", 3.5)],
      },
      { expectedFrames: 2 },
    );
    assert.equal(agg.parity.status, "match");
    assert.equal(agg.implementations.elm.medians.p50_ms, 4);
    assert.equal(agg.implementations.signal.medians.p50_ms, 2);
    assert.equal(agg.implementations.tsx.medians.p50_ms, 2.5);
  });
});
