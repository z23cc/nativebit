import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  aggregateWorkload,
  compareParity,
  digestSeries,
  median,
  nearestRankPercentile,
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
    assert.deepEqual(compareParity(elm, exact, { workload: "W3" }), {
      match: true,
      mismatch_count: 0,
      mismatches: [],
    });

    const bad = {
      text_digests: ["aaa", "DIFF"],
      overlay_digests: ["o1", "ODIFF"],
      node_counts: [100, 106],
    };
    const res = compareParity(elm, bad, { workload: "W3" });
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

  it("aggregates rounds and exposes deterministic digest hashes", () => {
    const makeRaw = (impl, ms) => ({
      workload: "W2",
      impl,
      frames: 2,
      accepted: 2,
      expected_visible: 35,
      frame_ms: [ms, ms + 1],
      node_counts: [140, 140],
      visible_text_counts: [35, 35],
      text_digests: ["d1", "d2"],
      nbfp_digests: ["p1", "p2"],
      ...(impl === "tsx" ? { app_handler_calls: [0, 0], bundle_calls: [0, 0] } : {}),
    });
    const summary = summarizeRun(makeRaw("tsx", 2.0));
    assert.equal(summary.valid, true);
    assert.equal(summary.app_handler_calls_ok, true);
    assert.equal(summary.parity_digest.text_digests_sha256, digestSeries(["d1", "d2"]));

    const agg = aggregateWorkload("W2", {
      elm: [makeRaw("elm", 3.0), makeRaw("elm", 4.0), makeRaw("elm", 5.0)],
      signal: [makeRaw("signal", 1.0), makeRaw("signal", 2.0), makeRaw("signal", 3.0)],
      tsx: [makeRaw("tsx", 1.5), makeRaw("tsx", 2.5), makeRaw("tsx", 3.5)],
    });
    assert.equal(agg.parity.status, "match");
    assert.equal(agg.implementations.elm.medians.p50_ms, 4);
    assert.equal(agg.implementations.signal.medians.p50_ms, 2);
    assert.equal(agg.implementations.tsx.medians.p50_ms, 2.5);
  });
});
