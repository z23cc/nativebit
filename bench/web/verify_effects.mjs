// Draws the sample programs of `packages/nativebit/effect/samples` with WebGL and compares them with
// the CPU version, then takes WebGL away from a window in every way a browser does. A browser
// without WebGL 2 fails here.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readdir, readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { once } from "node:events";
import { fileURLToPath } from "node:url";
import { engines } from "./engines.mjs";

const root = new URL("../../", import.meta.url);
execFileSync("moon", ["build", "--target", "wasm-gc", "--release", "--strip", "tests/effects_web"],
  { cwd: fileURLToPath(root), stdio: "inherit" });
const files = new Map([["/probe.wasm", ["application/wasm",
  await readFile(new URL("_build/wasm-gc/release/build/z23cc/nativebit_tests/effects_web/effects_web.wasm", root))]]]);
const renderer = (await readdir(new URL("platform/web/js/", root))).filter(name => /^nb_.*\.mjs$/.test(name));
for (const path of ["effects.mjs", ...renderer.map(name => "js/" + name)]) {
  files.set("/" + path, ["text/javascript", await readFile(new URL("platform/web/" + path, root))]);
}
files.set("/", ["text/html", "<canvas width=100 height=80></canvas>"]);

const server = createServer((req, res) => {
  const [type, body] = files.get(req.url) ?? [];
  res.writeHead(body ? 200 : 404, { "Content-Type": type ?? "text/plain" }).end(body);
});

// Runs in the page. `connect` starts the probe with an adapter of its own.
async function setUp() {
  const { createRenderer } = await import("/js/nb_canvas_renderer.mjs");
  const { connectEffects } = await import("/effects.mjs");
  const mod = await WebAssembly.compile(await (await fetch("/probe.wasm")).arrayBuffer(),
    { builtins: ["js-string"], importedStringConstants: "_" });
  const contexts = [], getContext = HTMLCanvasElement.prototype.getContext;
  HTMLCanvasElement.prototype.getContext = function (type, ...rest) {
    if (type !== "webgl2") return getContext.call(this, type, ...rest);
    const gl = globalThis.noWebGL ? null : getContext.call(this, type, ...rest);
    if (gl) contexts.push(gl);
    return gl;
  };
  globalThis.check = (ok, what) => { if (!ok) throw new Error(what); };
  globalThis.until = async (what, done) => {
    const start = performance.now();
    while (!done()) {
      check(performance.now() - start < 20000, "timeout: " + what);
      await new Promise(resolve => setTimeout(resolve, 5));
    }
  };
  globalThis.connect = async () => {
    const canvas = document.querySelector("canvas"), renderer = createRenderer(canvas, {});
    const page = { canvas, surface: null, writes: 0, beforeDraw() {}, contexts, wakes: 0 };
    const write = renderer.writeSurface;
    renderer.writeSurface = (id, gen, draw) => write(id, gen, ctx => {
      draw(ctx);
      page.surface = ctx;
      page.writes++;
    });
    page.adapter = connectEffects({ renderer, wake() { page.wakes++; } });
    const { effect_draw } = page.adapter.imports;
    const host = { ...renderer.imports, ...page.adapter.imports, effect_draw(...args) {
      page.beforeDraw();
      return effect_draw(...args);
    } };
    page.app = (await WebAssembly.instantiate(mod, { host })).exports;
    page.pixel = () => [...page.surface.getImageData(50, 40, 1, 1).data];
    return page;
  };
}

async function samples() {
  const page = await connect(), { app } = page, faults = [];
  const ids = Array.from({ length: app.sample_count() }, (_, i) => app.sample_open(i));
  check(ids.length >= 40 && ids.every(id => id > 0), "no WebGL 2 here");
  for (const [i, id] of ids.entries()) {
    await until("compile sample " + i, () => app.state(id) !== "");
    check(app.state(id) === "ready", `sample ${i} ${app.state(id)}`);
    check(app.sample_draw(i, id), "sample not drawn " + i);
    const { data } = page.surface.getImageData(0, 0, page.surface.canvas.width, page.surface.canvas.height);
    const fault = app.sample_fault(i, String.fromCharCode(...data));
    if (fault) faults.push(fault);
    app.close(id);
  }
  check(!faults.length, faults.join("\n"));
  // A closed program is forgotten by the compiler's timer too.
  const closed = ids.map((_, i) => app.sample_open(i));
  closed.forEach(app.close);
  const bad = app.open("float4 shade(SHADE_INPUTS float x, float y) { return nothing; }");
  await until("the refusal", () => app.state(bad) !== "");
  const reason = app.state(bad);
  check(reason.startsWith("refused: ") && reason.includes("nothing"), "no reason: " + reason);
  app.sample_open(0);
  page.adapter.dispose();
  await new Promise(resolve => setTimeout(resolve, 50));
  return ids.length;
}

async function losses() {
  const page = await connect(), { app } = page;
  const near = (red, what) => {
    const [r, g, , a] = page.pixel();
    check(Math.abs(r - red) <= 1 && Math.abs(g - 129) <= 1 && a === 255, `${what}: ${page.pixel()}`);
  };
  let ms = 1000;
  const frame = what => {
    const fault = app.step(ms += 16);
    check(fault === "", `${what}: ${fault}`);
  };
  const settled = async what => {
    await until(what, () => app.needs_frame());
    frame(what);
  };
  app.mount();
  frame("mount");
  await settled("first picture");
  near(255, "first picture");
  const gl = page.contexts.at(-1), loss = gl.getExtension("WEBGL_lose_context");
  // A context may be restored once every listener has heard of its loss.
  const lost = () => new Promise(resolve =>
    gl.canvas.addEventListener("webglcontextlost", () => setTimeout(resolve), { once: true }));

  // WebGL goes while the box is still: its picture stays, and the next one comes with WebGL.
  let gone = lost();
  loss.loseContext();
  await gone;
  app.set_level(0.5);
  frame("without WebGL");
  check(page.writes === 1 && !app.needs_frame(), "the window does not rest without WebGL");
  near(255, "last picture");
  loss.restoreContext();
  await settled("WebGL back");
  near(128, "WebGL back");

  // The canvases and WebGL both go in the frame that draws.
  gone = lost();
  page.beforeDraw = () => {
    page.beforeDraw = () => {};
    loss.loseContext();
    page.canvas.dispatchEvent(new Event("contextrestored"));
  };
  app.set_level(0.25);
  frame("all gone");
  check(page.writes === 2, "drew without WebGL");
  await gone;
  frame("a frame without WebGL");
  loss.restoreContext();
  await settled("all back");
  near(64, "all back");
  check(page.writes === 3, "drawn too often");
  app.dispose();
  page.adapter.dispose();
}

async function without() {
  globalThis.noWebGL = true;
  const page = await connect(), { app } = page;
  app.mount();
  app.step(1000);
  const fault = app.step(1016);
  check(fault === "effect not drawn: no graphics device", "said " + fault);
  check(!app.needs_frame() && page.writes === 0, "the window does not rest");
  app.dispose();
  page.adapter.dispose();
}

async function run(type) {
  const browser = await type.launch({ headless: true });
  try {
    const page = await browser.newPage(), errors = [];
    page.on("pageerror", error => errors.push(error.message));
    await page.goto(`http://127.0.0.1:${server.address().port}/`);
    await page.evaluate(setUp);
    const count = await page.evaluate(samples);
    await page.evaluate(losses);
    await page.evaluate(without);
    assert.deepEqual(errors, []);
    console.log(type.name(), `effects PASS, ${count} samples`);
  } finally {
    await browser.close();
  }
}

try {
  await once(server.listen(0, "127.0.0.1"), "listening");
  const results = await Promise.allSettled(engines.map(run));
  for (const result of results) if (result.status === "rejected") console.error(result.reason);
  assert.ok(results.every(r => r.status === "fulfilled"), "effects suite did not complete");
} finally {
  server.close();
  server.closeAllConnections();
}
