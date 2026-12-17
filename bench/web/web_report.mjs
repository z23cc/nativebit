#!/usr/bin/env node
/**
 * C2c Web benchmark report runner (observational only, no gate).
 *
 * Runs the W2/W3/W5/W6/W8 workloads in headless Chrome across:
 *   - elm:    wasm-gc WebDriver (platform/web)
 *   - signal: wasm-gc SignalWebDriver (platform/web_signal)
 *   - tsx:    browser-native TSX bundle on SignalWebDriver (platform/web_signal/js/nb_tsx_web_host.mjs)
 *
 * Reuses scripts/chrome_page.mjs and scripts/proc_harness.mjs (C1x).
 */

import { createHash } from "node:crypto";
import { once } from "node:events";
import { access, mkdir, readFile, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { cpus, platform, release } from "node:os";
import { dirname, extname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { withChromePage } from "../../scripts/chrome_page.mjs";
import { withHarness } from "../../scripts/proc_harness.mjs";

const REPO_ROOT = fileURLToPath(new URL("../../", import.meta.url));
export const ALL_WORKLOADS = ["W2", "W3", "W5", "W6", "W8"];
export const ALL_IMPLS = ["elm", "signal", "tsx"];
export const EXPECTED_FRAMES = { W2: 240, W3: 120, W5: 60, W6: 60, W8: 600 };
export const EDITOR_WORKLOADS = new Set(["W3", "W5", "W6"]);
export const EXPECTED_TSX_HANDLER_CALLS = { W2: 0, W3: 0, W5: 0, W6: 0, W8: 1 };

export function nearestRankPercentile(values, pct) {
  if (!Array.isArray(values) || values.length === 0) {
    throw new Error("Cannot compute percentile of empty series");
  }
  const sorted = [...values].sort((a, b) => a - b);
  const idx = Math.max(0, Math.min(sorted.length - 1, Math.ceil((pct / 100) * sorted.length) - 1));
  return Math.round(sorted[idx] * 1000) / 1000;
}

export function median(values) {
  if (!Array.isArray(values) || values.length === 0) {
    throw new Error("Cannot compute median of empty series");
  }
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  const raw = sorted.length % 2 === 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
  return Math.round(raw * 1000) / 1000;
}

export function summarizeTimings(frameMs) {
  return {
    p50_ms: nearestRankPercentile(frameMs, 50),
    p95_ms: nearestRankPercentile(frameMs, 95),
    p99_ms: nearestRankPercentile(frameMs, 99),
  };
}

export function digestSeries(items) {
  const hash = createHash("sha256");
  for (const item of items) {
    hash.update(String(item));
    hash.update("\n");
  }
  return hash.digest("hex");
}

function isValidDigest(value) {
  return typeof value === "string" && value.length > 0 && !value.startsWith("decode_error");
}

export function compareParity(reference, sample, { workload, expectedFrames = EXPECTED_FRAMES[workload] }) {
  const mismatches = [];
  const refTexts = reference?.text_digests ?? [];
  const actTexts = sample?.text_digests ?? [];
  const textFrames = Math.max(expectedFrames ?? 0, refTexts.length, actTexts.length);
  for (let i = 0; i < textFrames; i++) {
    const elmText = refTexts[i];
    const actualText = actTexts[i];
    if (!isValidDigest(elmText) || !isValidDigest(actualText) || elmText !== actualText) {
      mismatches.push({
        frame: i + 1,
        component: "text_digest",
        elm: elmText ?? null,
        actual: actualText ?? null,
      });
    }
  }
  if (EDITOR_WORKLOADS.has(workload)) {
    const refOverlays = reference?.overlay_digests ?? [];
    const actOverlays = sample?.overlay_digests ?? [];
    const overlayFrames = Math.max(expectedFrames ?? 0, refOverlays.length, actOverlays.length);
    for (let i = 0; i < overlayFrames; i++) {
      const elmOverlay = refOverlays[i];
      const actOverlay = actOverlays[i];
      if (!isValidDigest(elmOverlay) || !isValidDigest(actOverlay) || elmOverlay !== actOverlay) {
        mismatches.push({
          frame: i + 1,
          component: "overlay_digest",
          elm: elmOverlay ?? null,
          actual: actOverlay ?? null,
        });
      }
    }
  }
  const refNodes = reference?.node_counts ?? [];
  const actNodes = sample?.node_counts ?? [];
  const nodeFrames = Math.max(expectedFrames ?? 0, refNodes.length, actNodes.length);
  for (let i = 0; i < nodeFrames; i++) {
    const elmNodes = refNodes[i];
    const actualNodes = actNodes[i];
    if (
      !Number.isInteger(elmNodes) ||
      elmNodes <= 0 ||
      !Number.isInteger(actualNodes) ||
      actualNodes <= 0 ||
      Math.abs(elmNodes - actualNodes) * 100 > elmNodes * 5
    ) {
      mismatches.push({
        frame: i + 1,
        component: "node_count",
        elm: elmNodes ?? null,
        actual: actualNodes ?? null,
      });
    }
  }
  return {
    match: mismatches.length === 0,
    mismatch_count: mismatches.length,
    mismatches: mismatches.slice(0, 20),
  };
}

export function summarizeRun(raw, { expectedFrames = EXPECTED_FRAMES[raw.workload] ?? raw.frames } = {}) {
  const errors = [];
  const timings =
    Array.isArray(raw.frame_ms) && raw.frame_ms.length > 0
      ? summarizeTimings(raw.frame_ms)
      : { p50_ms: null, p95_ms: null, p99_ms: null };
  if (raw.frames !== expectedFrames) {
    errors.push(`expected ${expectedFrames} frames, got ${raw.frames}`);
  }
  if (raw.accepted !== expectedFrames) {
    errors.push(`expected ${expectedFrames} accepted frames, got ${raw.accepted}`);
  }
  const parityErrors = Array.isArray(raw.parity_errors) ? raw.parity_errors : [];
  if (parityErrors.length > 0) {
    errors.push(`${parityErrors.length} parity/decode error(s) (first at frame ${parityErrors[0].frame}: ${parityErrors[0].error})`);
  }
  const visibleCounts = Array.isArray(raw.visible_text_counts) ? raw.visible_text_counts : [];
  const expectedVisible = raw.expected_visible;
  const visibleOk =
    visibleCounts.length === expectedFrames &&
    visibleCounts.every((count) => count === expectedVisible);
  if (!visibleOk) {
    errors.push(`visible text count check failed (expected ${expectedFrames} frames of ${expectedVisible})`);
  }
  const textDigests = Array.isArray(raw.text_digests) ? raw.text_digests : [];
  if (textDigests.length !== expectedFrames || !textDigests.every(isValidDigest)) {
    errors.push(`expected ${expectedFrames} valid text digests, got ${textDigests.length}`);
  }
  const nodeCounts = Array.isArray(raw.node_counts) ? raw.node_counts : [];
  if (nodeCounts.length !== expectedFrames || !nodeCounts.every((n) => Number.isInteger(n) && n > 0)) {
    errors.push(`expected ${expectedFrames} positive scene node counts, got ${nodeCounts.length}`);
  }
  const nbfpDigests = Array.isArray(raw.nbfp_digests) ? raw.nbfp_digests : [];
  const overlayDigests = Array.isArray(raw.overlay_digests) ? raw.overlay_digests : [];
  if (EDITOR_WORKLOADS.has(raw.workload)) {
    if (overlayDigests.length !== expectedFrames || !overlayDigests.every(isValidDigest)) {
      errors.push(`expected ${expectedFrames} valid overlay digests, got ${overlayDigests.length}`);
    }
  }
  let appHandlerCallsOk;
  if (raw.impl === "tsx") {
    const expectedCalls = EXPECTED_TSX_HANDLER_CALLS[raw.workload];
    const calls = Array.isArray(raw.app_handler_calls) ? raw.app_handler_calls : [];
    appHandlerCallsOk =
      calls.length === expectedFrames && calls.every((n) => n === expectedCalls);
    if (!appHandlerCallsOk) {
      errors.push(`expected ${expectedFrames} frames with ${expectedCalls} TSX app handler call(s)`);
    }
  }
  const valid = errors.length === 0;
  const parityDigest = {
    text_digests_sha256: digestSeries(textDigests),
    node_counts_sha256: digestSeries(nodeCounts),
    node_count_min: nodeCounts.length > 0 ? Math.min(...nodeCounts) : null,
    node_count_max: nodeCounts.length > 0 ? Math.max(...nodeCounts) : null,
    nbfp_digests_sha256: digestSeries(nbfpDigests),
  };
  if (EDITOR_WORKLOADS.has(raw.workload)) {
    parityDigest.overlay_digests_sha256 = digestSeries(overlayDigests);
  }
  const out = {
    workload: raw.workload,
    impl: raw.impl,
    frames: raw.frames,
    expected_frames: expectedFrames,
    accepted: raw.accepted,
    valid,
    ...(errors.length > 0 ? { errors } : {}),
    expected_visible: expectedVisible,
    visible_text_ok: visibleOk,
    ax_publish_count: raw.ax_publish_count ?? 0,
    ...timings,
    parity_digest: parityDigest,
  };
  if (parityErrors.length > 0) {
    out.parity_errors = parityErrors.slice(0, 20);
  }
  if (raw.ime) {
    out.ime = raw.ime;
  }
  if (raw.impl === "tsx") {
    const calls = Array.isArray(raw.app_handler_calls) ? raw.app_handler_calls : [];
    out.app_handler_calls_expected = EXPECTED_TSX_HANDLER_CALLS[raw.workload];
    out.app_handler_calls_ok = appHandlerCallsOk;
    out.app_handler_calls_total = calls.reduce((a, b) => a + b, 0);
    out.bundle_calls_total = (raw.bundle_calls ?? []).reduce((a, b) => a + b, 0);
  }
  return out;
}

export function aggregateWorkload(workload, rawByImpl, { expectedFrames = EXPECTED_FRAMES[workload] } = {}) {
  const result = {};
  const invalidReasons = [];
  for (const impl of ALL_IMPLS) {
    const rawRuns = Array.isArray(rawByImpl?.[impl]) ? rawByImpl[impl] : [];
    const runs = rawRuns.map((raw) => summarizeRun(raw, { expectedFrames }));
    const allValid = runs.length > 0 && runs.every((r) => r.valid);
    if (runs.length === 0) {
      invalidReasons.push(`${impl}: no runs recorded`);
    } else {
      runs.forEach((r, idx) => {
        if (!r.valid) {
          invalidReasons.push(`${impl} round ${idx + 1}: ${r.errors.join("; ")}`);
        }
      });
    }
    const p50s = runs.map((r) => r.p50_ms).filter((v) => typeof v === "number");
    const p95s = runs.map((r) => r.p95_ms).filter((v) => typeof v === "number");
    const p99s = runs.map((r) => r.p99_ms).filter((v) => typeof v === "number");
    result[impl] = {
      valid: allValid,
      medians:
        p50s.length > 0
          ? { p50_ms: median(p50s), p95_ms: median(p95s), p99_ms: median(p99s) }
          : { p50_ms: null, p95_ms: null, p99_ms: null },
      parity_digest: runs[0]?.parity_digest ?? null,
      runs,
    };
  }
  const elmRuns = Array.isArray(rawByImpl?.elm) ? rawByImpl.elm : [];
  const elmRef = elmRuns[0];
  const roundConsistency = {
    elm: elmRuns.slice(1).map((run, idx) => ({
      round: idx + 2,
      ...compareParity(elmRef, run, { workload, expectedFrames }),
    })),
  };
  const vsElm = {};
  for (const impl of ["signal", "tsx"]) {
    const implRuns = Array.isArray(rawByImpl?.[impl]) ? rawByImpl[impl] : [];
    const rounds = implRuns.map((run, idx) => ({
      round: idx + 1,
      ...compareParity(elmRuns[idx] ?? elmRef, run, { workload, expectedFrames }),
    }));
    vsElm[impl] = {
      match: rounds.length > 0 && rounds.every((r) => r.match),
      rounds,
    };
  }
  const digestsAgree =
    elmRuns.length > 0 &&
    roundConsistency.elm.every((r) => r.match) &&
    vsElm.signal.match &&
    vsElm.tsx.match;
  const allValid = invalidReasons.length === 0;
  const status = !allValid ? "invalid" : digestsAgree ? "match" : "mismatch";
  return {
    parity: {
      status,
      ...(invalidReasons.length > 0 ? { invalid_reasons: invalidReasons } : {}),
      elm_round_consistency: roundConsistency.elm,
      vs_elm: vsElm,
    },
    implementations: result,
  };
}

export function parseArgs(argv) {
  const opts = {
    workloads: [...ALL_WORKLOADS],
    rounds: 3,
    outJson: join(REPO_ROOT, "_build/bench/web_report.json"),
    skipBuild: false,
  };
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--workloads") {
      const value = argv[++i];
      if (value === undefined) throw new Error("--workloads requires a comma-separated list");
      opts.workloads = value.split(",").map((w) => w.trim()).filter(Boolean);
      if (opts.workloads.length === 0) {
        throw new Error("--workloads must name at least one workload");
      }
      for (const w of opts.workloads) {
        if (!ALL_WORKLOADS.includes(w)) {
          throw new Error(`Unknown workload: ${w} (expected one of ${ALL_WORKLOADS.join(",")})`);
        }
      }
    } else if (arg === "--rounds") {
      const value = Number(argv[++i]);
      if (!Number.isInteger(value) || value < 1) {
        throw new Error("--rounds must be a positive integer");
      }
      opts.rounds = value;
    } else if (arg === "--out-json") {
      const value = argv[++i];
      if (!value) throw new Error("--out-json requires a path");
      opts.outJson = resolve(value);
    } else if (arg === "--skip-build") {
      opts.skipBuild = true;
    } else if (arg === "-h" || arg === "--help") {
      console.log(
        "Usage: node bench/web/web_report.mjs [--workloads W2,W3,W5,W6,W8] [--rounds 3] [--out-json <path>] [--skip-build]",
      );
      process.exit(0);
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  return opts;
}

async function runSubprocess(harness, label, cmd, args, { timeoutMs = 120_000 } = {}) {
  const env = { ...process.env };
  delete env.CLAUDECODE;
  delete env.AI_AGENT;
  const proc = harness.spawn(label, cmd, args, { cwd: REPO_ROOT, env });
  const exit = await proc.waitForExit(label, timeoutMs);
  if (exit.code !== 0) {
    throw new Error(`${label} failed (code ${exit.code}):\n${proc.err || proc.out}`);
  }
  return proc.out.trim();
}

async function resolveChromeBinary() {
  if (process.env.CHROME_PATH) return process.env.CHROME_PATH;
  const candidates =
    process.platform === "darwin"
      ? ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"]
      : ["/usr/bin/google-chrome", "/usr/bin/chromium", "/usr/bin/chromium-browser"];
  for (const candidate of candidates) {
    try {
      await access(candidate);
      return candidate;
    } catch {
      // continue
    }
  }
  if (process.env.PLAYWRIGHT_MODULE) {
    const pw = await import(pathToFileURL(process.env.PLAYWRIGHT_MODULE).href);
    const exe = pw.chromium.executablePath();
    if (exe) return exe;
  }
  throw new Error("Chrome binary not found; set CHROME_PATH or PLAYWRIGHT_MODULE");
}

const MIME_TYPES = {
  ".html": "text/html; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".wasm": "application/wasm",
};

const PAGE_HTML = `<!doctype html>
<meta charset="utf-8">
<title>NativeBit C2c Web Report</title>
<style>
  html, body { margin: 0; padding: 0; background: #000; overflow: hidden; }
  canvas { display: block; }
  #mirror { position: absolute; left: 0; top: 0; pointer-events: none; }
</style>
<div id="stage"></div>
<script type="module" src="/bench_runner.mjs"></script>
`;

const BENCH_RUNNER_MJS = `
import { createShaper } from "/platform/web/js/nb_text_shaper.mjs";
import { createRenderer } from "/platform/web/js/nb_canvas_renderer.mjs";
import { createInput } from "/platform/web/js/nb_input_ime.mjs";
import { createMirror } from "/platform/web/js/nb_aria_mirror.mjs";
import { instantiateTsxApp } from "/platform/web_signal/js/nb_tsx_web_host.mjs";

const WASM_OPTS = { builtins: ["js-string"], importedStringConstants: "_" };
let elmModulePromise;
let signalModulePromise;
let runCounter = 0;

function getElmModule() {
  elmModulePromise ??= fetch("/wasm/web_bench_elm.wasm")
    .then(r => { if (!r.ok) throw new Error("elm wasm fetch " + r.status); return r.arrayBuffer(); })
    .then(bytes => WebAssembly.compile(bytes, WASM_OPTS));
  return elmModulePromise;
}

function getSignalModule() {
  signalModulePromise ??= fetch("/wasm/web_bench_signal.wasm")
    .then(r => { if (!r.ok) throw new Error("signal wasm fetch " + r.status); return r.arrayBuffer(); })
    .then(bytes => WebAssembly.compile(bytes, WASM_OPTS));
  return signalModulePromise;
}

function createStage() {
  const stage = document.getElementById("stage");
  stage.textContent = "";
  const canvas = document.createElement("canvas");
  canvas.style.width = "1080px";
  canvas.style.height = "700px";
  const mirror = document.createElement("div");
  mirror.id = "mirror";
  stage.append(canvas, mirror);
  return { canvas, mirror };
}

function primaryMod() {
  const p = navigator.userAgentData?.platform || navigator.platform || "";
  return /Mac|iPhone|iPad|iPod/i.test(p) ? 8 : 2;
}

function recordParity(parity, frameIndex, isEditor, out) {
  if (!parity || parity.error) {
    out.parity_errors.push({ frame: frameIndex, error: parity?.error ?? "null_parity" });
    return;
  }
  out.node_counts.push(parity.nodes);
  out.visible_text_counts.push(parity.visible_texts);
  out.text_digests.push(parity.text_digest);
  out.nbfp_digests.push(parity.nbfp_digest);
  if (isEditor) out.overlay_digests.push(parity.overlay_digest);
}

async function runElm(workload) {
  const { canvas, mirror } = createStage();
  const shaper = createShaper();
  const renderer = createRenderer(canvas, shaper);
  let lastPacked = "";
  let lastLen = 0;
  let axPublishCount = 0;
  let exports;
  const push = (name, ...args) => { exports?.[name]?.(...args); };
  const input = createInput(canvas, push, { forceTextarea: true });
  const mirrorHost = createMirror(mirror, push);
  mirrorHost.negotiate(1);
  const host = {
    ...shaper.imports,
    ...renderer.imports,
    ...input.imports,
    monotonic_ms: () => performance.now(),
    publish_ax_snapshot(packed, len) {
      axPublishCount++;
      return mirrorHost.publish_ax_snapshot(packed, len);
    },
    ax_stage_value: mirrorHost.ax_stage_value,
    submit_frame_ext(basePacked, baseLen, extPacked, extLen) {
      lastPacked = basePacked;
      lastLen = baseLen;
      return renderer.imports.submit_frame_ext(basePacked, baseLen, extPacked, extLen);
    },
  };
  const mod = await getElmModule();
  exports = (await WebAssembly.instantiate(mod, { host })).exports;
  try {
    const initRc = exports.bench_init(workload, 2.0, primaryMod(), 16);
    if (initRc !== 0) throw new Error("elm bench_init failed: " + initRc);
    const meta = JSON.parse(exports.bench_meta_json());
    canvas.style.width = meta.width + "px";
    canvas.style.height = meta.height + "px";
    let nowMs = 1000.0;
    for (let i = 0; i < meta.warmup; i++) {
      exports.bench_prepare_step(i);
      const rc = exports.bench_step(i, nowMs);
      if (rc < 0) throw new Error("elm warmup step failed: " + rc);
      nowMs += meta.interval_ms;
    }
    axPublishCount = 0;
    const frame_ms = [];
    const parityOut = {
      node_counts: [],
      visible_text_counts: [],
      text_digests: [],
      nbfp_digests: [],
      overlay_digests: [],
      parity_errors: [],
    };
    let accepted = 0;
    for (let i = 0; i < meta.frames; i++) {
      exports.bench_prepare_step(meta.warmup + i);
      const t0 = performance.now();
      const rc = exports.bench_step(meta.warmup + i, nowMs);
      const t1 = performance.now();
      if (rc < 0) throw new Error("elm sample step failed: " + rc);
      frame_ms.push(t1 - t0);
      if (rc === 1) {
        accepted++;
        const parity = JSON.parse(exports.bench_frame_parity_json(lastPacked, lastLen));
        recordParity(parity, i + 1, meta.is_editor, parityOut);
      }
      nowMs += meta.interval_ms;
    }
    const ime = JSON.parse(exports.bench_ime_json());
    return {
      workload, impl: "elm", frames: meta.frames, accepted,
      expected_visible: meta.expected_visible,
      ax_publish_count: axPublishCount,
      frame_ms,
      node_counts: parityOut.node_counts,
      visible_text_counts: parityOut.visible_text_counts,
      text_digests: parityOut.text_digests,
      nbfp_digests: parityOut.nbfp_digests,
      parity_errors: parityOut.parity_errors,
      ...(meta.is_editor ? { overlay_digests: parityOut.overlay_digests } : {}),
      ...(ime ? { ime } : {}),
    };
  } finally {
    exports.nb_wb_dispose();
    input.dispose();
    mirrorHost.dispose();
  }
}

async function runSignal(workload) {
  const { canvas, mirror } = createStage();
  const shaper = createShaper();
  const renderer = createRenderer(canvas, shaper);
  let lastPacked = "";
  let lastLen = 0;
  let axPublishCount = 0;
  const input = createInput(canvas, () => {}, { forceTextarea: true, pasteWhileImeInactive: true });
  const mirrorHost = createMirror(mirror, () => {});
  mirrorHost.negotiate(5);
  const unexpectedBundleCall = name => () => {
    throw new Error("Pure Signal unexpectedly called JS bundle primitive: " + name);
  };
  const host = {
    ...shaper.imports,
    ...renderer.imports,
    ...input.imports,
    monotonic_ms: () => performance.now(),
    publish_ax_snapshot(packed, len) {
      axPublishCount++;
      return mirrorHost.publish_ax_snapshot(packed, len);
    },
    ax_stage_value: mirrorHost.ax_stage_value,
    submit_frame_ext(basePacked, baseLen, extPacked, extLen) {
      lastPacked = basePacked;
      lastLen = baseLen;
      return renderer.imports.submit_frame_ext(basePacked, baseLen, extPacked, extLen);
    },
    nb_app_load: unexpectedBundleCall("load"),
    nb_app_mount: unexpectedBundleCall("mount"),
    nb_app_dispatch: unexpectedBundleCall("dispatch"),
    nb_app_flush: unexpectedBundleCall("flush"),
    nb_app_drain: unexpectedBundleCall("drain"),
    nb_app_dispose: unexpectedBundleCall("dispose"),
    nb_app_close: unexpectedBundleCall("close"),
  };
  const mod = await getSignalModule();
  const exports = (await WebAssembly.instantiate(mod, { host })).exports;
  try {
    const initRc = exports.bench_init_signal(workload);
    if (initRc !== 0) throw new Error("signal bench_init_signal failed: " + initRc);
    const meta = JSON.parse(exports.bench_meta_json());
    canvas.style.width = meta.width + "px";
    canvas.style.height = meta.height + "px";
    for (let i = 0; i < meta.warmup; i++) {
      exports.bench_prepare_step(i);
      const rc = exports.bench_step(i);
      if (rc < 0) throw new Error("signal warmup step failed: " + rc);
    }
    axPublishCount = 0;
    const frame_ms = [];
    const parityOut = {
      node_counts: [],
      visible_text_counts: [],
      text_digests: [],
      nbfp_digests: [],
      overlay_digests: [],
      parity_errors: [],
    };
    let accepted = 0;
    for (let i = 0; i < meta.frames; i++) {
      exports.bench_prepare_step(meta.warmup + i);
      const t0 = performance.now();
      const rc = exports.bench_step(meta.warmup + i);
      const t1 = performance.now();
      if (rc < 0) throw new Error("signal sample step failed: " + rc);
      frame_ms.push(t1 - t0);
      if (rc === 1) {
        accepted++;
        const parity = JSON.parse(exports.bench_frame_parity_json(lastPacked, lastLen));
        recordParity(parity, i + 1, meta.is_editor, parityOut);
      }
    }
    const ime = JSON.parse(exports.bench_ime_json());
    return {
      workload, impl: "signal", frames: meta.frames, accepted,
      expected_visible: meta.expected_visible,
      ax_publish_count: axPublishCount,
      frame_ms,
      node_counts: parityOut.node_counts,
      visible_text_counts: parityOut.visible_text_counts,
      text_digests: parityOut.text_digests,
      nbfp_digests: parityOut.nbfp_digests,
      parity_errors: parityOut.parity_errors,
      ...(meta.is_editor ? { overlay_digests: parityOut.overlay_digests } : {}),
      ...(ime ? { ime } : {}),
    };
  } finally {
    exports.nb_tsx_dispose();
    input.dispose();
    mirrorHost.dispose();
  }
}

async function runTsx(workload) {
  const { canvas, mirror } = createStage();
  const shaper = createShaper();
  const renderer = createRenderer(canvas, shaper);
  let lastPacked = "";
  let lastLen = 0;
  let axPublishCount = 0;
  const input = createInput(canvas, () => {}, { forceTextarea: true, pasteWhileImeInactive: true, scriptKeymap: true });
  const mirrorHost = createMirror(mirror, () => {});
  mirrorHost.negotiate(5);
  const runId = ++runCounter;
  const [{ default: app }, templatesRes, mod] = await Promise.all([
    import("/tsx/" + workload + "/app.bundle.js?run=" + runId),
    fetch("/tsx/" + workload + "/row_templates.ir.json"),
    getSignalModule(),
  ]);
  if (!templatesRes.ok) throw new Error("templates fetch failed: " + templatesRes.status);
  const templatesJson = await templatesRes.text();
  const session = await instantiateTsxApp(mod, {
    app,
    templatesJson,
    imports: {
      ...shaper.imports,
      ...renderer.imports,
      ...input.imports,
      publish_ax_snapshot(packed, len) {
        axPublishCount++;
        return mirrorHost.publish_ax_snapshot(packed, len);
      },
      ax_stage_value: mirrorHost.ax_stage_value,
      submit_frame_ext(basePacked, baseLen, extPacked, extLen) {
        lastPacked = basePacked;
        lastLen = baseLen;
        return renderer.imports.submit_frame_ext(basePacked, baseLen, extPacked, extLen);
      },
    },
  });
  try {
    const prepRc = session.exports.bench_prepare_tsx(workload);
    if (prepRc !== 0) throw new Error("tsx bench_prepare_tsx failed: " + prepRc);
    const mountRc = session.mount(primaryMod());
    if (mountRc !== 0) throw new Error("tsx mount failed: " + mountRc);
    const setupRc = session.exports.bench_finish_tsx_setup();
    if (setupRc !== 0) throw new Error("tsx bench_finish_tsx_setup failed: " + setupRc);
    const meta = JSON.parse(session.exports.bench_meta_json());
    canvas.style.width = meta.width + "px";
    canvas.style.height = meta.height + "px";
    for (let i = 0; i < meta.warmup; i++) {
      session.exports.bench_prepare_step(i);
      const rc = session.exports.bench_step(i);
      if (rc < 0) throw new Error("tsx warmup step failed: " + rc);
    }
    axPublishCount = 0;
    const frame_ms = [];
    const parityOut = {
      node_counts: [],
      visible_text_counts: [],
      text_digests: [],
      nbfp_digests: [],
      overlay_digests: [],
      parity_errors: [],
    };
    const app_handler_calls = [];
    const bundle_calls = [];
    let accepted = 0;
    for (let i = 0; i < meta.frames; i++) {
      const appBefore = session.appJsCalls;
      const bundleBefore = session.bundleCalls;
      session.exports.bench_prepare_step(meta.warmup + i);
      const t0 = performance.now();
      const rc = session.exports.bench_step(meta.warmup + i);
      const t1 = performance.now();
      if (rc < 0) throw new Error("tsx sample step failed: " + rc);
      frame_ms.push(t1 - t0);
      app_handler_calls.push(session.appJsCalls - appBefore);
      bundle_calls.push(session.bundleCalls - bundleBefore);
      if (rc === 1) {
        accepted++;
        const parity = JSON.parse(session.exports.bench_frame_parity_json(lastPacked, lastLen));
        recordParity(parity, i + 1, meta.is_editor, parityOut);
      }
    }
    const ime = JSON.parse(session.exports.bench_ime_json());
    return {
      workload, impl: "tsx", frames: meta.frames, accepted,
      expected_visible: meta.expected_visible,
      ax_publish_count: axPublishCount,
      frame_ms,
      node_counts: parityOut.node_counts,
      visible_text_counts: parityOut.visible_text_counts,
      text_digests: parityOut.text_digests,
      nbfp_digests: parityOut.nbfp_digests,
      parity_errors: parityOut.parity_errors,
      app_handler_calls, bundle_calls,
      ...(meta.is_editor ? { overlay_digests: parityOut.overlay_digests } : {}),
      ...(ime ? { ime } : {}),
    };
  } finally {
    session.dispose();
    input.dispose();
    mirrorHost.dispose();
  }
}

window.__runBench = async (workload, impl) => {
  await document.fonts.ready;
  if (impl === "elm") return await runElm(workload);
  if (impl === "signal") return await runSignal(workload);
  if (impl === "tsx") return await runTsx(workload);
  throw new Error("Unknown impl: " + impl);
};
window.__benchReady = true;
`;

async function startAssetServer() {
  const routes = new Map([
    ["/wasm/web_bench_elm.wasm", join(REPO_ROOT, "_build/wasm-gc/release/build/examples/web_bench_elm/web_bench_elm.wasm")],
    ["/wasm/web_bench_signal.wasm", join(REPO_ROOT, "_build/wasm-gc/release/build/examples/web_bench_signal/web_bench_signal.wasm")],
  ]);
  const server = createServer(async (req, res) => {
    try {
      const url = new URL(req.url, "http://127.0.0.1");
      const pathname = url.pathname;
      if (pathname === "/" || pathname === "/index.html") {
        res.writeHead(200, { "Content-Type": MIME_TYPES[".html"] });
        res.end(PAGE_HTML);
        return;
      }
      if (pathname === "/bench_runner.mjs") {
        res.writeHead(200, { "Content-Type": MIME_TYPES[".mjs"] });
        res.end(BENCH_RUNNER_MJS);
        return;
      }
      let filePath = routes.get(pathname);
      if (!filePath && pathname.startsWith("/platform/web/js/")) {
        filePath = join(REPO_ROOT, pathname.slice(1));
      } else if (!filePath && pathname.startsWith("/platform/web_signal/js/")) {
        filePath = join(REPO_ROOT, pathname.slice(1));
      } else if (!filePath && pathname.startsWith("/tsx/")) {
        filePath = join(REPO_ROOT, "_build/bench_tsx", pathname.slice("/tsx/".length));
      }
      if (!filePath || !resolve(filePath).startsWith(resolve(REPO_ROOT))) {
        res.writeHead(404);
        res.end("Not found");
        return;
      }
      const data = await readFile(filePath);
      const mime = MIME_TYPES[extname(filePath)] ?? "application/octet-stream";
      res.writeHead(200, { "Content-Type": mime });
      res.end(data);
    } catch (error) {
      res.writeHead(error?.code === "ENOENT" ? 404 : 500);
      res.end(String(error));
    }
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const { port } = server.address();
  return { server, baseUrl: `http://127.0.0.1:${port}` };
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  const chromeBinary = await resolveChromeBinary();

  let gitSha = "";
  let gitDirty = false;
  await withHarness("web-report-build", async (harness) => {
    gitSha = await runSubprocess(harness, "git-sha", "git", ["rev-parse", "HEAD"]);
    const status = await runSubprocess(harness, "git-status", "git", ["status", "--porcelain"]);
    gitDirty = status.length > 0;
    if (!opts.skipBuild) {
      console.log(`Building TSX bundles for ${opts.workloads.join(", ")}...`);
      await runSubprocess(harness, "tsx-build", "bash", [
        "examples/bench_gate/tsx/build.sh",
        ...opts.workloads,
      ]);
      console.log("Building wasm-gc benchmark modules...");
      await runSubprocess(harness, "moon-build", "moon", [
        "build",
        "--target",
        "wasm-gc",
        "--release",
        "--strip",
        "examples/web_bench_elm",
        "examples/web_bench_signal",
      ]);
    }
  });

  const { server, baseUrl } = await startAssetServer();
  const roundOrders = {};
  const workloadsOutput = {};
  let browserInfo = {};
  try {
    await withChromePage(
      chromeBinary,
      async (call) => {
        browserInfo = await call("Browser.getVersion").catch(() => ({}));
        await call("Page.enable");
        await call("Page.navigate", { url: `${baseUrl}/` });
        for (let i = 0; i < 200; i++) {
          const check = await call("Runtime.evaluate", {
            expression: "Boolean(window.__benchReady)",
            returnByValue: true,
          });
          if (check.result?.value) break;
          await new Promise((r) => setTimeout(r, 25));
        }

        for (const workload of opts.workloads) {
          const rawByImpl = { elm: [], signal: [], tsx: [] };
          roundOrders[workload] = [];
          for (let round = 0; round < opts.rounds; round++) {
            const start = round % ALL_IMPLS.length;
            const order = [...ALL_IMPLS.slice(start), ...ALL_IMPLS.slice(0, start)];
            roundOrders[workload].push(order);
            for (const impl of order) {
              console.log(`Running ${workload} ${impl} (${round + 1}/${opts.rounds})...`);
              const evalRes = await call("Runtime.evaluate", {
                expression: `window.__runBench(${JSON.stringify(workload)}, ${JSON.stringify(impl)})`,
                awaitPromise: true,
                returnByValue: true,
              });
              if (evalRes.exceptionDetails) {
                const desc =
                  evalRes.exceptionDetails.exception?.description ??
                  evalRes.exceptionDetails.text ??
                  "unknown error";
                throw new Error(`${workload} ${impl} round ${round + 1} failed: ${desc}`);
              }
              rawByImpl[impl].push(evalRes.result.value);
            }
          }
          workloadsOutput[workload] = aggregateWorkload(workload, rawByImpl);
          const parity = workloadsOutput[workload].parity.status;
          const summary = ALL_IMPLS.map((impl) => {
            const m = workloadsOutput[workload].implementations[impl].medians;
            return `${impl}(p50=${m.p50_ms}ms p95=${m.p95_ms}ms p99=${m.p99_ms}ms)`;
          }).join(" | ");
          console.log(`${workload} [parity=${parity}]: ${summary}`);
        }
      },
      120_000,
    );
  } finally {
    server.close();
  }

  const allParityMatch =
    opts.workloads.length > 0 &&
    Object.values(workloadsOutput).every((w) => w.parity.status === "match");
  const report = {
    report_kind: "c2c_web_report",
    observational_only: true,
    gate: false,
    generated_at: new Date().toISOString(),
    rounds: opts.rounds,
    disclosure: {
      git_sha: `${gitSha}${gitDirty ? "-dirty" : ""}`,
      platform: `${platform()} ${release()}`,
      cpu_model: cpus()[0]?.model ?? "unknown",
      cpu_count: cpus().length,
      node_version: process.version,
      chrome_binary: chromeBinary,
      browser_product: browserInfo.product ?? "unknown",
      browser_user_agent: browserInfo.userAgent ?? "unknown",
      timing_method:
        "performance.now() around per-frame input application + WebDriver/SignalWebDriver step (main thread; workload inputs prepared before the timed span)",
      parity_definition:
        "Shared examples/bench_gate/shared definitions: visible text digest (FNV-1a), NBFP overlay quad digest for W3/W5/W6, and scene node counts within 5% of Elm; fail-closed on missing frames, decode errors, or invalid runs",
      ax_disclosure:
        "All three Web implementations run their production Web AX path inside the timed frame (Elm WebDriver.publish_accepted; Signal/TSX SignalWebDriver with SceneDriver.encode_ax_packet_v5). macOS bench_gate does no AX work, so Web-vs-macOS comparisons include AX only on Web.",
      input_semantics:
        "The drivers receive the same characters, scroll offsets and marked text. Elm W3/W5 simulate browser keydown, text commit and keyup without DOM event delivery. Only the commit carries the current session and an increasing Web edit sequence. Native Elm embeds the edit in the key event with the workload sequence. Signal and TSX send W3/W5 text directly to SceneDriver as KeyInput::text. Elm W6 uses a synthetic IME event with empty chars instead of native key 45/'z'.",
    },
    round_orders: roundOrders,
    parity_summary: {
      all_match: allParityMatch,
      by_workload: Object.fromEntries(
        Object.entries(workloadsOutput).map(([w, data]) => [w, data.parity.status]),
      ),
    },
    workloads: workloadsOutput,
  };

  await mkdir(dirname(opts.outJson), { recursive: true });
  await writeFile(opts.outJson, JSON.stringify(report, null, 2) + "\n", "utf8");
  console.log(`Wrote Web benchmark report JSON to ${opts.outJson}`);
}

const isMain =
  process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  main().catch((error) => {
    console.error(error);
    process.exitCode = 1;
  });
}
