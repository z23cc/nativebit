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

export function compareParity(reference, sample, { workload }) {
  const mismatches = [];
  const frames = Math.max(reference.text_digests.length, sample.text_digests.length);
  for (let i = 0; i < frames; i++) {
    const elmText = reference.text_digests[i];
    const actualText = sample.text_digests[i];
    if (elmText !== actualText) {
      mismatches.push({
        frame: i + 1,
        component: "text_digest",
        elm: elmText ?? null,
        actual: actualText ?? null,
      });
    }
  }
  if (EDITOR_WORKLOADS.has(workload)) {
    const refOverlays = reference.overlay_digests ?? [];
    const actOverlays = sample.overlay_digests ?? [];
    const overlayFrames = Math.max(refOverlays.length, actOverlays.length);
    for (let i = 0; i < overlayFrames; i++) {
      if (refOverlays[i] !== actOverlays[i]) {
        mismatches.push({
          frame: i + 1,
          component: "overlay_digest",
          elm: refOverlays[i] ?? null,
          actual: actOverlays[i] ?? null,
        });
      }
    }
  }
  const nodeFrames = Math.max(reference.node_counts.length, sample.node_counts.length);
  for (let i = 0; i < nodeFrames; i++) {
    const elmNodes = reference.node_counts[i];
    const actualNodes = sample.node_counts[i];
    if (
      typeof elmNodes !== "number" ||
      typeof actualNodes !== "number" ||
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

export function summarizeRun(raw) {
  const timings = summarizeTimings(raw.frame_ms);
  const expectedVisible = raw.expected_visible;
  const visibleOk =
    raw.visible_text_counts.length === raw.frames &&
    raw.visible_text_counts.every((count) => count === expectedVisible);
  const valid = raw.accepted === raw.frames && visibleOk;
  const parityDigest = {
    text_digests_sha256: digestSeries(raw.text_digests),
    node_counts_sha256: digestSeries(raw.node_counts),
    node_count_min: Math.min(...raw.node_counts),
    node_count_max: Math.max(...raw.node_counts),
    nbfp_digests_sha256: digestSeries(raw.nbfp_digests),
  };
  if (EDITOR_WORKLOADS.has(raw.workload)) {
    parityDigest.overlay_digests_sha256 = digestSeries(raw.overlay_digests ?? []);
  }
  const out = {
    workload: raw.workload,
    impl: raw.impl,
    frames: raw.frames,
    accepted: raw.accepted,
    valid,
    expected_visible: expectedVisible,
    visible_text_ok: visibleOk,
    ...timings,
    parity_digest: parityDigest,
  };
  if (raw.ime) {
    out.ime = raw.ime;
  }
  if (raw.impl === "tsx") {
    const expectedCalls = EXPECTED_TSX_HANDLER_CALLS[raw.workload];
    const calls = raw.app_handler_calls ?? [];
    out.app_handler_calls_expected = expectedCalls;
    out.app_handler_calls_ok =
      calls.length === raw.frames && calls.every((n) => n === expectedCalls);
    out.app_handler_calls_total = calls.reduce((a, b) => a + b, 0);
    out.bundle_calls_total = (raw.bundle_calls ?? []).reduce((a, b) => a + b, 0);
  }
  return out;
}

export function aggregateWorkload(workload, rawByImpl) {
  const result = {};
  for (const impl of ALL_IMPLS) {
    const runs = rawByImpl[impl].map(summarizeRun);
    const allValid = runs.length > 0 && runs.every((r) => r.valid);
    result[impl] = {
      valid: allValid,
      medians: {
        p50_ms: median(runs.map((r) => r.p50_ms)),
        p95_ms: median(runs.map((r) => r.p95_ms)),
        p99_ms: median(runs.map((r) => r.p99_ms)),
      },
      parity_digest: runs[0]?.parity_digest ?? null,
      runs,
    };
  }
  const elmRef = rawByImpl.elm[0];
  const roundConsistency = {
    elm: rawByImpl.elm.slice(1).map((run, idx) => ({
      round: idx + 2,
      ...compareParity(elmRef, run, { workload }),
    })),
  };
  const vsElm = {};
  for (const impl of ["signal", "tsx"]) {
    const rounds = rawByImpl[impl].map((run, idx) => ({
      round: idx + 1,
      ...compareParity(rawByImpl.elm[idx] ?? elmRef, run, { workload }),
    }));
    vsElm[impl] = {
      match: rounds.every((r) => r.match),
      rounds,
    };
  }
  const allMatch =
    roundConsistency.elm.every((r) => r.match) &&
    vsElm.signal.match &&
    vsElm.tsx.match;
  return {
    parity: {
      status: allMatch ? "match" : "mismatch",
      elm_round_consistency: roundConsistency.elm,
      vs_elm: vsElm,
    },
    implementations: result,
  };
}

function parseArgs(argv) {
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
      if (!value) throw new Error("--workloads requires a comma-separated list");
      opts.workloads = value.split(",").map((w) => w.trim()).filter(Boolean);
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

async function runElm(workload) {
  const { canvas, mirror } = createStage();
  const shaper = createShaper();
  const renderer = createRenderer(canvas, shaper);
  let lastPacked = "";
  let lastLen = 0;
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
    publish_ax_snapshot: mirrorHost.publish_ax_snapshot,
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
      const rc = exports.bench_step(i, nowMs);
      if (rc < 0) throw new Error("elm warmup step failed: " + rc);
      nowMs += meta.interval_ms;
    }
    const frame_ms = [];
    const node_counts = [];
    const visible_text_counts = [];
    const text_digests = [];
    const nbfp_digests = [];
    const overlay_digests = [];
    let accepted = 0;
    for (let i = 0; i < meta.frames; i++) {
      const t0 = performance.now();
      const rc = exports.bench_step(meta.warmup + i, nowMs);
      const t1 = performance.now();
      if (rc < 0) throw new Error("elm sample step failed: " + rc);
      frame_ms.push(t1 - t0);
      if (rc === 1) {
        accepted++;
        const parity = JSON.parse(exports.bench_frame_parity_json(lastPacked, lastLen));
        node_counts.push(parity.nodes);
        visible_text_counts.push(parity.visible_texts);
        text_digests.push(parity.text_digest);
        nbfp_digests.push(parity.nbfp_digest);
        if (meta.is_editor) overlay_digests.push(parity.overlay_digest);
      }
      nowMs += meta.interval_ms;
    }
    const ime = JSON.parse(exports.bench_ime_json());
    return {
      workload, impl: "elm", frames: meta.frames, accepted,
      expected_visible: meta.expected_visible,
      frame_ms, node_counts, visible_text_counts, text_digests, nbfp_digests,
      ...(meta.is_editor ? { overlay_digests } : {}),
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
    publish_ax_snapshot: mirrorHost.publish_ax_snapshot,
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
      const rc = exports.bench_step(i);
      if (rc < 0) throw new Error("signal warmup step failed: " + rc);
    }
    const frame_ms = [];
    const node_counts = [];
    const visible_text_counts = [];
    const text_digests = [];
    const nbfp_digests = [];
    const overlay_digests = [];
    let accepted = 0;
    for (let i = 0; i < meta.frames; i++) {
      const t0 = performance.now();
      const rc = exports.bench_step(meta.warmup + i);
      const t1 = performance.now();
      if (rc < 0) throw new Error("signal sample step failed: " + rc);
      frame_ms.push(t1 - t0);
      if (rc === 1) {
        accepted++;
        const parity = JSON.parse(exports.bench_frame_parity_json(lastPacked, lastLen));
        node_counts.push(parity.nodes);
        visible_text_counts.push(parity.visible_texts);
        text_digests.push(parity.text_digest);
        nbfp_digests.push(parity.nbfp_digest);
        if (meta.is_editor) overlay_digests.push(parity.overlay_digest);
      }
    }
    const ime = JSON.parse(exports.bench_ime_json());
    return {
      workload, impl: "signal", frames: meta.frames, accepted,
      expected_visible: meta.expected_visible,
      frame_ms, node_counts, visible_text_counts, text_digests, nbfp_digests,
      ...(meta.is_editor ? { overlay_digests } : {}),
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
      publish_ax_snapshot: mirrorHost.publish_ax_snapshot,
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
      const rc = session.exports.bench_step(i);
      if (rc < 0) throw new Error("tsx warmup step failed: " + rc);
    }
    const frame_ms = [];
    const node_counts = [];
    const visible_text_counts = [];
    const text_digests = [];
    const nbfp_digests = [];
    const overlay_digests = [];
    const app_handler_calls = [];
    const bundle_calls = [];
    let accepted = 0;
    for (let i = 0; i < meta.frames; i++) {
      const appBefore = session.appJsCalls;
      const bundleBefore = session.bundleCalls;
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
        node_counts.push(parity.nodes);
        visible_text_counts.push(parity.visible_texts);
        text_digests.push(parity.text_digest);
        nbfp_digests.push(parity.nbfp_digest);
        if (meta.is_editor) overlay_digests.push(parity.overlay_digest);
      }
    }
    const ime = JSON.parse(session.exports.bench_ime_json());
    return {
      workload, impl: "tsx", frames: meta.frames, accepted,
      expected_visible: meta.expected_visible,
      frame_ms, node_counts, visible_text_counts, text_digests, nbfp_digests,
      app_handler_calls, bundle_calls,
      ...(meta.is_editor ? { overlay_digests } : {}),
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

  const allParityMatch = Object.values(workloadsOutput).every(
    (w) => w.parity.status === "match",
  );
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
      timing_method: "performance.now() around per-frame input + WebDriver/SignalWebDriver step (main thread)",
      parity_definition:
        "Same as macOS examples/bench_gate/measure.mbt: visible text digest (FNV-1a), NBFP overlay quad digest for W3/W5/W6, and scene node counts within 5% of Elm",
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
