import fs from "node:fs";
import { createRequire } from "node:module";
import { dirname, extname, join } from "node:path";
import { canvasViewport, runSteps, validateSteps } from "./ui_actions.mjs";
import { readTree } from "./ui_tree.mjs";
import { capture, compare, auditLayout } from "./ui_visual.mjs";

const origin = "https://nativebit.test";
const mime = { ".html": "text/html; charset=utf-8", ".mjs": "text/javascript", ".wasm": "application/wasm" };
const json = value => JSON.stringify(value, null, 2) + "\n";

function save(file, bytes) {
  fs.mkdirSync(dirname(file), { recursive: true });
  fs.writeFileSync(file, bytes, { flag: "wx" });
}

function validateScene(config) {
  const { scene } = config;
  if (!scene || Object.keys(scene).some(key => !["steps", "responses"].includes(key)) || !scene.steps?.length) {
    throw new Error("Expected a script containing a nonempty steps array");
  }
  validateSteps(scene.steps);
  const fixtures = scene.responses === undefined ? [] : scene.responses;
  if (!Array.isArray(fixtures)) throw new Error("Expected a responses array");
  const routes = new Set();
  for (const row of fixtures) {
    if (!row || !["GET", "POST"].includes(row.method) || typeof row.url !== "string" ||
        !row.url.startsWith(origin + "/api/") || new URL(row.url).href !== row.url ||
        !Number.isInteger(row.status) || row.status < 200 || row.status > 599 ||
        typeof row.body !== "string") {
      throw new Error("Expected a GET/POST fixture under https://nativebit.test/api/ with status and body");
    }
    if (row.delayMs !== undefined &&
        (!Number.isInteger(row.delayMs) || row.delayMs < 0 || row.delayMs > 60000)) {
      throw new Error("Expected fixture delayMs in 0..60000");
    }
    const key = row.method + " " + row.url;
    if (routes.has(key)) throw new Error("Duplicate response: " + key);
    routes.add(key);
  }
  const names = new Set(["failure", "report"]);
  for (const step of scene.steps) {
    if (step.action !== "snapshot") continue;
    const key = step.name.toLowerCase();
    if (names.has(key)) throw new Error("Duplicate or reserved snapshot name: " + step.name);
    names.add(key);
  }
  if (config.command === "test-ui" && names.size === 2) throw new Error("test-ui needs a snapshot step");
}

function replayOutput(config) {
  if (!config.out_dir) return fs.mkdtempSync(join(dirname(dirname(config.site)), "ui-"));
  fs.mkdirSync(dirname(config.out_dir), { recursive: true });
  fs.mkdirSync(config.out_dir);
  return config.out_dir;
}

// Serve the staged site in memory. No listener, host checkout or live HTTP backend is needed.
async function mount(page, site, inspectActions, responses = []) {
  const files = new Map();
  for (const folder of ["", "js/"]) {
    for (const name of fs.readdirSync(join(site, folder))) {
      const contentType = mime[extname(name)];
      if (!contentType) continue;
      let body = fs.readFileSync(join(site, folder, name));
      if (name === "app.mjs" && !folder) {
        let inspector =
          'import {inspectFrames as armNativeBitInspector} from "./js/nb_canvas_renderer.mjs";\n' +
          'globalThis.__nbInspection = armNativeBitInspector(document.querySelector("#app"));\n';
        if (inspectActions) inspector +=
          'import {inspectActions as armNativeBitActions} from "./js/nb_web_host.mjs";\n' +
          'globalThis.__nbInspection.actions = armNativeBitActions(document.querySelector("#app"));\n';
        body = Buffer.concat([Buffer.from(inspector), body]);
      }
      files.set(origin + "/" + folder + name, { contentType, body });
    }
  }
  await page.context().route("**/*", route => {
    const file = files.get(route.request().url());
    return file ? route.fulfill(file) : route.abort();
  });
  // Use the page clock so overlapping requests complete at reproducible times.
  if (responses.length) await page.addInitScript(rows => {
    const fetch = window.fetch.bind(window);
    window.fetch = async (input, init) => {
      const request = new Request(input, init);
      const row = rows.find(r => r.method === request.method && r.url === request.url);
      if (!row) return fetch(request);
      request.signal.throwIfAborted();
      if (row.delayMs) await new Promise((resolve, reject) => {
        const abort = () => {
          clearTimeout(timer);
          reject(request.signal.reason);
        };
        const timer = setTimeout(() => {
          request.signal.removeEventListener("abort", abort);
          resolve();
        }, row.delayMs);
        request.signal.addEventListener("abort", abort, { once: true });
      });
      const body = [204, 205, 304].includes(row.status) ? null : row.body;
      return new Response(body, { status: row.status, headers: { "Content-Type": "application/json" } });
    };
  }, responses);
  const epoch = Date.UTC(2025, 0, 1);
  await page.clock.install({ time: new Date(epoch) });
  await page.clock.pauseAt(new Date(epoch + 60000));
  await page.goto(origin + "/index.html");
  await page.evaluate(async () => {
    await import("/app.mjs");
    await document.fonts.ready;
  });
}

function readActions(page) {
  return page.evaluate(() => globalThis.__nbInspection.actions.read());
}

function runScene(page, scene, advance, { snapshot = () => {}, onStep } = {}) {
  return runSteps(scene.steps, {
    page, readTree: () => readTree(page), advance, snapshot, onStep,
    invokeAction: id => page.evaluate(id => globalThis.__nbInspection.actions.invoke(id), id),
  });
}

async function replay(page, config, report, advance) {
  const { out, snapshots } = report;
  // A dangling baseline link must not become a reference to a newly captured PNG.
  if (config.command === "test-ui" && !config.record) {
    for (const step of config.scene.steps) {
      if (step.action !== "snapshot") continue;
      const file = join(config.baseline_dir, step.name + ".png");
      if (!fs.statSync(file, { throwIfNoEntry: false })?.isFile()) throw new Error("Missing baseline: " + file);
    }
  }
  const snapshot = async name => {
    const tree = await readTree(page);
    const actions = await readActions(page);
    const png = await capture(page);
    save(join(out, name + ".png"), png);
    save(join(out, name + ".json"), json(actions === null ? tree : { ...tree, actions }));
    const row = { name, warnings: auditLayout(tree, await canvasViewport(page)) };
    snapshots.push(row);
    if (config.command !== "test-ui" || config.record) return;
    const baseline = fs.readFileSync(join(config.baseline_dir, name + ".png"));
    const { diff, ...stats } = await compare(page, png, baseline);
    Object.assign(row, stats);
    if (diff) {
      save(join(out, name + ".diff.png"), diff);
      throw new Error(name + ": " + stats.differentPixels + " pixels differ");
    }
  };
  await runScene(page, config.scene, advance, {
    snapshot,
    onStep(index, step) { report.step = index + 1; report.action = step.action; },
  });
  if (config.record) {
    fs.mkdirSync(dirname(config.baseline_dir), { recursive: true });
    fs.mkdirSync(config.baseline_dir);
    for (const { name } of snapshots) {
      fs.copyFileSync(join(out, name + ".png"), join(config.baseline_dir, name + ".png"), fs.constants.COPYFILE_EXCL);
    }
  }
}

async function main(config) {
  const { command, width, height, browser = "chromium", theme = "light", scale, at = 64 } = config;
  const report = { ok: false, platform: process.platform, browser, viewport: { width, height }, scale, theme, at };
  const recordsReplay = command === "replay" || command === "test-ui";
  if (recordsReplay || Object.hasOwn(config, "scene")) validateScene(config);
  if (recordsReplay) {
    report.out = replayOutput(config);
    report.snapshots = [];
    if (config.baseline_dir) report.baseline = config.baseline_dir;
  }
  let engine, page;
  try {
    const require = createRequire(new URL("../bench/web/package.json", import.meta.url));
    let playwright;
    try { playwright = require("playwright"); }
    catch { throw new Error("Install Playwright from bench/web (see docs/ui-testing.md)"); }
    engine = await playwright[browser].launch();
    report.version = engine.version();
    page = await engine.newPage({ viewport: report.viewport, deviceScaleFactor: scale, colorScheme: theme,
      serviceWorkers: "block", locale: "en-US", timezoneId: "UTC" });
    page.setDefaultTimeout(10000);
    const errors = [];
    page.on("pageerror", error => errors.push(error));
    const advance = async ms => {
      await page.clock.runFor(ms);
      if (errors.length) throw errors[0];
    };
    const inspectActions = config.scene || config.actions || config.updates || config.layout || command === "actions";
    await mount(page, config.site, inspectActions, config.scene?.responses);
    await advance(at);
    if (!await page.evaluate(() => globalThis.__nbInspection?.count)) throw new Error("No accepted frame");
    if (report.out) {
      await replay(page, config, report, advance);
      report.ok = true;
    } else if (command === "snapshot") {
      save(config.out, await capture(page));
      console.log(json({ ...report, ok: true, out: config.out }));
    } else {
      if (config.scene) await runScene(page, config.scene, advance);
      let data;
      if (command === "actions") {
        data = { actions: await readActions(page) ?? [] };
      } else {
        const tree = await readTree(page);
        data = command === "tree" ? tree : {
          ...report, ok: true, tree, warnings: auditLayout(tree, await canvasViewport(page)),
          paint: await page.evaluate(() => {
            const { count, frame } = globalThis.__nbInspection;
            const commands = frame.commands.map(({ tag, words }) => ({ tag, words }));
            return { count, frame: { ...frame, commands } };
          }),
        };
        if (config.actions) data.actions = await readActions(page) ?? [];
        if (config.damage) data.damage = await page.evaluate(() => globalThis.__nbInspection.damage ?? null);
        if (config.layout) data.layout = await page.evaluate(() => globalThis.__nbInspection.actions.layout());
        if (config.updates) data.updates = await page.evaluate(() => globalThis.__nbInspection.actions.updates()) ?? [];
      }
      if (config.out) save(config.out, json(data));
      else process.stdout.write(json(data));
    }
  } catch (error) {
    if (!report.out) throw error;
    report.error = error.message;
    if (page) {
      try { save(join(report.out, "failure.png"), await capture(page)); } catch {}
      try { save(join(report.out, "failure.json"), json(await readTree(page))); } catch {}
    }
    process.exitCode = 1;
  } finally {
    await engine?.close();
    if (report.out) {
      save(join(report.out, "report.json"), json(report));
      process.stdout.write(json(report));
    }
  }
}

try {
  const config = JSON.parse(fs.readFileSync(0, "utf8"));
  for (const key of ["browser", "theme", "at"]) if (config[key] === null) delete config[key];
  await main(config);
} catch (error) {
  console.error("nativebit:", error.message);
  process.exitCode = 1;
}
