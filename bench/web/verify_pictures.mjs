// Makes pictures smaller with the browser's own decoder, in a worker and, where the page's content
// policy allows none, on the page.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readdir, readFile } from "node:fs/promises";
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
for (const path of ["shrink.mjs", ...modules.map(name => "js/" + name)]) {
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

async function setUp() {
  const { packBytesU16, unpackU16Bytes } = await import("/js/nb_wire.mjs");
  const { connectShrink } = await import("/shrink.mjs");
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
  globalThis.app = (await WebAssembly.instantiate(mod, { host: adapter.imports })).exports;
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

async function pictures({ turned, alpha, webp }, hasWorker) {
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
  const last = start(large, 400, 85);
  await new Promise(resolve => setTimeout(resolve, 10));
  adapter.dispose();
  await new Promise(resolve => setTimeout(resolve, 100));
  check(app.answers(last) === 0, "an answer after the page let go");
  globalThis.Worker = real;
}

async function run(type) {
  const browser = await type.launch({ headless: true });
  try {
    for (const path of ["/", "/no-worker"]) {
      const page = await browser.newPage(), errors = [];
      page.on("pageerror", error => errors.push(error.message));
      await page.goto(`http://127.0.0.1:${server.address().port}${path}`);
      await page.evaluate(setUp);
      await page.evaluate(`(${pictures})(${JSON.stringify(fixtures)}, ${path === "/"})`);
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
