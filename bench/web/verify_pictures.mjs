// Makes pictures smaller with the browser's own decoder, in a worker and, where the page's content
// policy allows none, on the page. Then exports a node of a window and compares it with the window.
// NB_PICTURES names a folder for the exports.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readdir, readFile, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { once } from "node:events";
import { fileURLToPath } from "node:url";
import { engines } from "./engines.mjs";

const root = new URL("../../", import.meta.url);
execFileSync("moon", ["build", "--target", "wasm-gc", "--release", "--strip", "tests/pictures_web"],
  { cwd: fileURLToPath(root), stdio: "inherit" });
const files = new Map([["/probe.wasm", ["application/wasm",
  await readFile(new URL("_build/wasm-gc/release/build/z23cc/nativebit_tests/pictures_web/pictures_web.wasm", root))]]]);
const modules = (await readdir(new URL("platform/web/js/", root))).filter(name => /^nb_.*\.mjs$/.test(name));
for (const path of ["box_effects.mjs", ...["shrink.mjs", "node_reader.mjs", ...modules].map(name => "js/" + name)]) {
  files.set("/" + path, ["text/javascript", await readFile(new URL("platform/web/" + path, root))]);
}
for (const path of ["/", "/no-worker"]) files.set(path, ["text/html", "<canvas width=100 height=80></canvas>"]);
const server = createServer((req, res) => {
  const [type, body] = files.get(req.url) ?? [];
  if (req.url === "/no-worker") res.setHeader("Content-Security-Policy", "worker-src 'none'");
  res.writeHead(body ? 200 : 404, { "Content-Type": type ?? "text/plain" }).end(body);
});

// The files the native hosts are tested with.
const header = await readFile(new URL("platform/windows/native/tests/image_fixtures.h", root), "utf8");
const fixture = name => header.match(new RegExp(`${name} = \\{([^}]*)\\}`))[1].match(/0x[0-9a-f]+|\d+/gi).map(Number);
const fixtures = { turned: fixture("kTurnedJpeg"), alpha: fixture("kAlphaPng"), webp: fixture("kGreenWebp") };
const heic = await readFile(new URL("packages/nativebit/platform/macos/metal_tests/shrink_wbtest.mbt", root), "utf8");
fixtures.heic = heic.match(/shrink_heic : Bytes = b"([^"]*)"/)[1].match(/[0-9a-f]{2}/g).map(byte => parseInt(byte, 16));

async function setUp(hasEffects) {
  const { packBytesU16, unpackU16Bytes } = await import("/js/nb_wire.mjs");
  const { connectShrink } = await import("/js/shrink.mjs");
  const { connectNodeReader } = await import("/js/node_reader.mjs");
  const { createRenderer } = await import("/js/nb_canvas_renderer.mjs");
  const { boxEffects } = await import("/box_effects.mjs");
  const { createShaper } = await import("/js/nb_text_shaper.mjs");
  const mod = await WebAssembly.compile(await (await fetch("/probe.wasm")).arrayBuffer(),
    { builtins: ["js-string"], importedStringConstants: "_" });
  globalThis.check = (ok, what) => { if (!ok) throw new Error(what); };
  globalThis.until = async (what, done) => {
    const start = performance.now();
    while (!done()) {
      check(performance.now() - start < 20000, "timeout: " + what);
      await new Promise(resolve => setTimeout(resolve, 5));
    }
  };
  globalThis.wakes = 0;
  const picked = new Map([["a", new Blob(["photo"])], ["large", new Blob(["x".repeat(101)])], ["gone", new Blob(["x"])]]);
  const takeFile = key => { const file = picked.get(key); picked.delete(key); return file; };
  globalThis.adapter = connectShrink({ wake() { wakes++; }, takeFile });
  const canvas = document.querySelector("canvas"), shaper = createShaper();
  const renderer = globalThis.renderer = createRenderer(canvas, shaper, () => {}, hasEffects ? boxEffects : undefined);
  globalThis.windowPixels = () => canvas.getContext("2d").getImageData(0, 0, 100, 80).data;
  globalThis.exported = scale => {
    const packed = app.export(scale), size = 60 * scale * 50 * scale * 4;
    check(packed.length === size / 2, "no export: " + packed.slice(0, 40));
    return unpackU16Bytes(packed, size);
  };
  globalThis.app = (await WebAssembly.instantiate(mod, { host:
    { ...shaper.imports, ...renderer.imports, ...connectNodeReader({ renderer }).imports, ...adapter.imports } })).exports;
  globalThis.start = (bytes, side, quality) => app.shrink(packBytesU16(Uint8Array.from(bytes)), bytes.length, side, quality);
  globalThis.shrink = async (bytes, side, quality = 85) => {
    const id = start(bytes, side, quality);
    await until("a picture", () => app.answers(id));
    return { id, told: app.told(id), bytes: unpackU16Bytes(app.made(id), app.made_size(id)) };
  };
  // The pixel of a file at a place given as shares of its size.
  globalThis.look = async (bytes, ...places) => {
    const picture = await createImageBitmap(new Blob([bytes]));
    const ctx = new OffscreenCanvas(picture.width, picture.height).getContext("2d");
    ctx.drawImage(picture, 0, 0);
    return places.map(([x, y]) => [...ctx.getImageData(Math.floor(x * picture.width), Math.floor(y * picture.height), 1, 1).data]);
  };
}

async function pictures({ turned, alpha, webp, heic }, hasWorker) {
  const red = ([r, g, b]) => r > 224 && g < 32 && b < 32, blue = ([r, g, b]) => b > 224 && r < 32 && g < 32;
  const workers = [], real = Worker;
  globalThis.Worker = class extends real { constructor(url) { super(url); workers.push(this); } };
  // The eight ways a camera is held. Stored 16 by 32: red below, blue above.
  const places = [[.5, .8], [.5, .8], [.5, .2], [.5, .2], [.8, .5], [.2, .5], [.2, .5], [.8, .5]];
  for (const [turn, [x, y]] of places.entries()) {
    const file = [...turned];
    file[49] = turn + 1;
    const { told, bytes } = await shrink(file, 16), [one, other] = await look(bytes, [x, y], [1 - x, 1 - y]);
    check(told === (turn < 4 ? "8 by 16" : "16 by 8"), `orientation ${turn + 1}: ${told}`);
    check(red(one) && blue(other), `orientation ${turn + 1}: ${one}, ${other}`);
    check(!String.fromCharCode(...bytes).includes("Exif"), "notes are left");
  }
  const clear = await shrink(alpha, 500, 0), [soft] = await look(clear.bytes, [.8, .5]);
  check(clear.told === "2 by 1" && soft[0] > 250 && Math.abs(soft[3] - 128) <= 1, `PNG ${clear.told} ${soft}`);
  const [white] = await look((await shrink(alpha, 500, 100)).bytes, [.8, .5]);
  check(white[1] > 80 && white[3] === 255, "JPEG not on white: " + white);
  const { told } = await shrink(heic, 16);
  check(told === "16 by 8" || told === "unknown", "HEIC " + told);
  check((await shrink(webp, 4)).told === "4 by 2", "WebP");
  // A photo of twelve megapixels with a pattern finer than the result: gray, not one of its colors.
  const photo = new OffscreenCanvas(4000, 3000), ctx = photo.getContext("2d");
  const pattern = new OffscreenCanvas(2, 2), dots = pattern.getContext("2d");
  dots.fillStyle = "#fff";
  dots.fillRect(0, 0, 2, 2);
  dots.fillStyle = "#000";
  dots.fillRect(0, 0, 1, 1);
  dots.fillRect(1, 1, 1, 1);
  ctx.fillStyle = ctx.createPattern(pattern, "repeat");
  ctx.fillRect(0, 0, 4000, 3000);
  const large = [...new Uint8Array(await (await photo.convertToBlob({ type: "image/jpeg" })).arrayBuffer())];
  const small = await shrink(large, 400), [gray] = await look(small.bytes, [.37, .61]);
  check(small.told === "400 by 300" && Math.abs(gray[0] - 128) < 24, `photo ${small.told} ${gray}`);

  // A picked file once, and never one that is too long.
  for (const [key, size] of [["a", 5], ["a", -1], ["large", -1]]) {
    app.read(key, false);
    await until("a file", () => app.read_size() !== -2);
    check(app.read_size() === size, `${key} has ${app.read_size()} bytes`);
  }
  app.read("gone", true);
  check((await shrink(alpha.slice(0, 40), 64)).told === "corrupt", "a cut file");
  check((await shrink([..."II*\0 a TIFF"].map(c => c.charCodeAt()), 64)).told === "unknown", "a TIFF");
  const huge = [...alpha];
  huge.splice(16, 4, 0x7f, 0xff, 0xff, 0xff);
  check((await shrink(huge, 64)).told.startsWith("too large"), "a hostile header");
  // Given up while it runs and while it waits; the next one is not held up.
  const before = workers.length, first = start(large, 400, 85), second = start(turned, 16, 85);
  if (hasWorker) await until("the worker", () => workers.length > before);
  app.stop(first);
  app.stop(second);
  check((await shrink(turned, 16)).told === "16 by 8", "after giving up");
  check(app.read_size() === -2, "read for nobody");
  check(app.answers(first) === 0 && app.answers(second) === 0, "one given up answered");
  check(workers.length > 0 && wakes > 0, "no worker, or the window sleeps");
  // On the page a decode cannot be stopped: the next one waits for its end.
  const decode = createImageBitmap, held = [];
  globalThis.createImageBitmap = async (...args) => {
    await new Promise(resolve => held.push(resolve));
    return decode(...args);
  };
  let faults = [];
  // A worker that breaks as told, and says so twice.
  globalThis.Worker = class {
    postMessage() {
      if (faults[0] === "throws") throw new Error("no copy");
      queueMicrotask(() => {
        if (faults[0] === "late") this.onmessage({ data: 0 });
        this.onmessageerror?.({});
        this.onerror?.({});
      });
    }
    terminate() {}
  };
  for (const fault of ["at once", "throws"]) {
    faults = [fault];
    const count = held.length, given = start(turned, 16, 85);
    await until("a decode on the page", () => held.length > count);
    app.stop(given);
    const next = start(turned, 16, 85);
    await new Promise(resolve => setTimeout(resolve, 50));
    check(held.length === count + 1, "two decodes at once: " + fault);
    held[count]();
    await until("the next decode", () => held.length > count + 1);
    held[count + 1]();
    await until("the next picture", () => app.answers(next));
    check(app.answers(next) === 1 && app.told(next) === "16 by 8" && app.answers(given) === 0, "after a worker that broke: " + fault);
  }
  faults = ["late"];
  check((await shrink(turned, 16)).told === "other" && held.length === 4, "a worker that broke at work");
  globalThis.createImageBitmap = decode;
  globalThis.Worker = real;
  const last = start(large, 400, 85);
  await new Promise(resolve => setTimeout(resolve, 10));
  adapter.dispose();
  await new Promise(resolve => setTimeout(resolve, 100));
  check(app.answers(last) === 0, "an answer after the page let go");
  globalThis.Worker = real;
}

// The card lies at (10, 10) and is 60 by 50. From y = 46 on a bar of the window hides it.
async function exports(hasEffects) {
  // The picture and the icon come a frame after their places.
  for (let i = 0; i < 4; i++) check(app.step(false) === 0, "no frame");
  const before = windowPixels(), one = exported(1), two = exported(2);
  const at = (pixels, scale, x, y) => [...pixels.subarray((y * scale * 60 * scale + x * scale) * 4).subarray(0, 4)];
  for (const [pixels, scale] of [[one, 1], [two, 2]]) {
    const near = (what, x, y, want) => {
      const got = at(pixels, scale, x, y);
      check(got.every((v, i) => Math.abs(v - want[i]) <= 1), `${what} at scale ${scale}: ${got}`);
    };
    near("the ground", 57, 2, [0, 0, 0, 0]);
    near("under the bar", 30, 48, [0, 0, 0, 0]);
    near("the square", 14, 12, [0, 160, 0, 255]);
    near("the circle", 42, 14, [0, 0, 255, 255]);
    near("its corner", 51, 4, [0, 0, 0, 0]);
    near("the picture", 12, 34, [128, 0, 0, 128]);
    near("the icon", 24, 32, [0, 0, 0, 255]);
    near("its hole", 31, 32, [0, 0, 0, 0]);
    near("the text", 41, 35, [200, 0, 160, 255]);
    near("the shadow of the text", 35, 35, hasEffects ? [255, 0, 0, 255] : [0, 0, 0, 0]);
    const shadow = at(pixels, scale, 4, 12);
    check(shadow[3] > 20 && shadow[3] < 200 && shadow[0] === 0, `the shadow at scale ${scale}: ${shadow}`);
  }
  // On white it is what the window shows.
  for (let y = 0; y < 45; y++) for (let x = 0; x < 60; x++) {
    const [b, g, r, a] = at(one, 1, x, y), [R, G, B] = before.subarray(((y + 10) * 100 + x + 10) * 4);
    check([r - R, g - G, b - B].every(d => Math.abs(d + 255 - a) <= 3), `(${x}, ${y}): ${[r, g, b, a]} is ${[R, G, B]}`);
  }
  check(windowPixels().every((v, i) => v === before[i]), "the export shows in the window");
  // The window goes on where it was.
  check(app.step(true) === 0, "no frame after the export");
  const after = windowPixels(), circle = (24 * 100 + 52) * 4;
  check(after[circle + 1] === 200, "the change is missing");
  for (let i = 0; i < after.length; i++) {
    const x = (i >> 2) % 100, y = Math.floor(i / 400);
    if (x < 42 || x >= 62 || y < 14 || y >= 34) check(after[i] === before[i], `(${x}, ${y}) changed`);
  }
  check(app.step(false) === 0, "no second frame after the export");
  check(windowPixels().every((v, i) => v === before[i]), "the window after two changes");
  check(renderer.capture("", 0, "", 0, () => 1) === null, "a packet without a frame");
  // No memory for the copy, and a picture of 12 by 12 whose pixels the browser took away.
  const canvases = OffscreenCanvas.prototype, getContext = canvases.getContext;
  canvases.getContext = function (kind, options) {
    return options?.willReadFrequently ? null : getContext.call(this, kind, options);
  };
  check(app.export(1) === "ReadFailed", "a copy without a context");
  canvases.getContext = getContext;
  const contexts = [CanvasRenderingContext2D, OffscreenCanvasRenderingContext2D].map(type => type.prototype);
  const lost = contexts.map(type => Object.getOwnPropertyDescriptor(type, "isContextLost"));
  for (const type of contexts) type.isContextLost = function () { return this.canvas.width === 12; };
  check(app.export(1) === "ReadFailed", "a picture without its pixels");
  for (const [i, type] of contexts.entries()) {
    delete type.isContextLost;
    if (lost[i]) Object.defineProperty(type, "isContextLost", lost[i]);
  }
  check(exported(1).every((v, i) => v === one[i]), "the export after two that failed");
  // Straight colors for a file, on the grounds an app may have.
  const urls = [];
  for (const ground of [null, "#fff", "#16181d"]) {
    const pixels = two.slice();
    for (let i = 0; i < pixels.length; i += 4) {
      const [b, g, r, a] = pixels.subarray(i, i + 4);
      pixels.set([r, g, b].map(v => a && Math.round(v * 255 / a)), i);
    }
    const layer = new OffscreenCanvas(120, 100);
    layer.getContext("2d").putImageData(new ImageData(new Uint8ClampedArray(pixels), 120, 100), 0, 0);
    const file = document.createElement("canvas"), ctx = file.getContext("2d");
    [file.width, file.height] = [480, 400];
    if (ground) {
      ctx.fillStyle = ground;
      ctx.fillRect(0, 0, 480, 400);
    }
    ctx.imageSmoothingEnabled = false;
    ctx.drawImage(layer, 0, 0, 480, 400);
    urls.push(file.toDataURL());
  }
  return urls;
}

async function run(type) {
  const browser = await type.launch({ headless: true });
  try {
    for (const path of ["/", "/no-worker"]) {
      const page = await browser.newPage(), errors = [];
      page.on("pageerror", error => errors.push(error.message));
      await page.goto(`http://127.0.0.1:${server.address().port}${path}`);
      await page.evaluate(setUp, path === "/");
      await page.evaluate(`(${pictures})(${JSON.stringify(fixtures)}, ${path === "/"})`);
      const urls = await page.evaluate(exports, path === "/");
      if (process.env.NB_PICTURES && path === "/") for (const [i, name] of ["clear", "light", "dark"].entries()) {
        await writeFile(`${process.env.NB_PICTURES}/export-${name}-${type.name()}.png`, urls[i].split(",")[1], "base64");
      }
      assert.deepEqual(errors, []);
      await page.close();
    }
    console.log(type.name(), "pictures PASS");
  } finally {
    await browser.close();
  }
}

try {
  await once(server.listen(0, "127.0.0.1"), "listening");
  const results = await Promise.allSettled(engines.map(run));
  for (const result of results) if (result.status === "rejected") console.error(result.reason);
  assert.ok(results.every(r => r.status === "fulfilled"), "pictures suite did not complete");
} finally {
  server.close();
  server.closeAllConnections();
}
