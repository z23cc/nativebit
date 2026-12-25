import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readdir, readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { once } from "node:events";
import { fileURLToPath } from "node:url";
import { engines } from "./engines.mjs";

const root = new URL("../../", import.meta.url);
execFileSync("moon", ["build", "--target", "wasm-gc", "--release", "--strip", "tests/video_web"],
  { cwd: fileURLToPath(root), stdio: "inherit" });
const wasm = await readFile(new URL("_build/wasm-gc/release/build/z23cc/nativebit_tests/video_web/video_web.wasm", root));
const clips = new Map();
for (const path of ["apps/catalog/sunrise.mp4", "tests/video/end.mp4", "tests/video/clear.webm"]) {
  clips.set(path.slice(path.lastIndexOf("/")), await readFile(new URL(path, root)));
}
const modules = new Map();
// Every module of the renderer, so that one it imports later is not missing here.
const renderer = (await readdir(new URL("platform/web/js/", root))).filter(name => /^nb_.*\.mjs$/.test(name));
for (const path of ["video.mjs", ...renderer.map(name => "js/" + name)]) {
  modules.set("/" + path, await readFile(new URL("platform/web/" + path, root)));
}

let denied = 0;
function serve(req, res) {
  const path = req.url.split("?")[0];
  if (path === "/") return res.writeHead(200, { "Content-Type": "text/html" }).end("<canvas width=320 height=180></canvas>");
  if (path === "/probe.wasm") return res.writeHead(200, { "Content-Type": "application/wasm" }).end(wasm);
  if (modules.has(path)) return res.writeHead(200, { "Content-Type": "text/javascript" }).end(modules.get(path));
  // Redirect to a second loopback port. The adapter rejects direct foreign HTTP URLs.
  if (path === "/deny") return res.writeHead(302, { Location: origin(other) + "/sunrise.mp4" }).end();
  const clip = clips.get(path);
  if (!clip) return res.writeHead(404).end();
  if (req.socket.localPort === other.address().port) denied++;
  const range = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range ?? "");
  const start = range ? Number(range[1]) : 0;
  const end = Math.min(clip.length - 1, Number(range?.[2] || clip.length - 1));
  if (start > end) return res.writeHead(416, { "Content-Range": "bytes */" + clip.length }).end();
  if (range) res.setHeader("Content-Range", `bytes ${start}-${end}/${clip.length}`);
  res.writeHead(range ? 206 : 200, { "Accept-Ranges": "bytes", "Content-Type": "video/" + path.split(".")[1],
    "Content-Length": end - start + 1, "Cache-Control": "no-store" }).end(clip.subarray(start, end + 1));
}
const origin = server => "http://127.0.0.1:" + server.address().port;
const main = createServer(serve), other = createServer(serve);

async function run(type) {
  const browser = await type.launch({ headless: true });
  try {
    const page = await browser.newPage();
    await page.goto(origin(main));
    await page.evaluate(async () => {
      const { connectVideo } = await import("/video.mjs");
      const { createRenderer } = await import("/js/nb_canvas_renderer.mjs");
      const canvas = document.querySelector("canvas"), renderer = createRenderer(canvas, {});
      const create = renderer.imports.surface_create, gen = renderer.imports.surface_device();
      const surface = create(320, 180);
      let target;
      const write = renderer.writeSurface;
      renderer.writeSurface = (id, g, draw) => write(id, g, ctx => { target = ctx; draw(ctx); });
      const { imports: api, offer, dispose } = connectVideo({ canvas, renderer, wake() {} });
      const f = api.frames_new(320, 180);
      const image = document.createElement("canvas");
      image.width = 320;
      image.height = 180;
      const ctx = image.getContext("2d");
      ctx.fillStyle = "red";
      ctx.fillRect(0, 0, 320, 90);
      const a = await createImageBitmap(image), b = await createImageBitmap(image);
      const check = ok => { if (!ok) throw Error("external frame lease"); };
      check(offer(f, 1, a) === "Accepted" && offer(f, 1, b) === "Late" && b.width);
      check(offer(f, 2, b) === "Accepted" && !a.width);
      check(!api.frames_place(f, surface, gen + 1) && b.width);
      check(api.frames_place(f, surface, gen) && !b.width && !api.frames_poll(f));
      check(target.getImageData(5, 5, 1, 1).data[0] === 255 && !target.getImageData(5, 165, 1, 1).data[3]);
      if (globalThis.VideoFrame) {
        const frame = new VideoFrame(image, { timestamp: 0 });
        check(offer(f, 3, frame) === "Accepted" && api.frames_place(f, surface, gen) && !frame.codedWidth);
      }
      const last = await createImageBitmap(image);
      check(offer(f, 4, last) === "Accepted");
      dispose();
      check(!last.width && offer(f, 5, last) === "Closed");
    });
    console.log(type.name(), "external frames PASS");
    const supported = await page.evaluate(() => document.createElement("video").canPlayType('video/mp4; codecs="avc1.64000c"'));
    if (!supported) {
      console.log(type.name(), "skipped, no codec (H.264)");
      return false;
    }
    const before = denied;
    const colors = await page.evaluate(async () => {
      const { createRenderer } = await import("/js/nb_canvas_renderer.mjs");
      const { connectVideo } = await import("/video.mjs");
      const canvas = document.querySelector("canvas"), renderer = createRenderer(canvas, {});
      let surface, writes = 0, ticket;
      const write = renderer.writeSurface;
      renderer.writeSurface = (id, gen, draw) => write(id, gen, ctx => {
        draw(ctx);
        surface = ctx;
        writes++;
      });
      const adapter = connectVideo({ canvas, renderer, wake() {} });
      const api = adapter.imports;
      const host = { ...renderer.imports, ...api, video_open(src) { return ticket = api.video_open(src); } };
      const mod = await WebAssembly.compile(await (await fetch("/probe.wasm")).arrayBuffer(),
        { builtins: ["js-string"], importedStringConstants: "_" });
      const app = (await WebAssembly.instantiate(mod, { host })).exports;
      const check = (ok, what) => { if (!ok) throw new Error(what); };
      let time;
      async function until(label, done, allowError = false) {
        const start = performance.now();
        do {
          await new Promise(requestAnimationFrame);
          time = app.step(Math.floor(performance.now()));
          check(allowError || !app.report(2), label + " decoder error");
          check(performance.now() - start < 8000, label + " timeout at " + time);
        } while (!done());
      }
      const pixels = () => [[30, 30], [130, 94], [60, 175]].map(([x, y]) => [...surface.getImageData(x, y, 1, 1).data]);
      try {
        app.load("/sunrise.mp4");
        const first = app.seek(1);
        await until("paused seek", () => app.report(0) === first && !app.report(3));
        check(Math.abs(time - 1) < 0.05 && writes > 0, "wrong initial frame");
        const sample = pixels();
        app.pause(0);
        await until("play", () => time > 1.3 && writes > 2);
        app.pause(1);
        await until("pause", () => !app.report(3));
        const held = [time, writes, pixels()];
        for (let i = 0; i < 6; i++) await until("hold", () => true);
        check(JSON.stringify(held) === JSON.stringify([time, writes, pixels()]), "paused frame moved");
        app.seek(3.75);
        app.pause(0);
        await until("repeat", () => app.report(1) === 1 && time < 0.9);
        await until("resumed", () => time > 0.1);
        const old = ticket;
        app.load("/sunrise.mp4?second");
        app.pause(1);
        const next = app.seek(2);
        await until("replace", () => app.report(0) === next);
        check(ticket !== old && api.video_read(old, 8) === 4 && !api.video_place(old, 1, 1), "old ticket survived");
        check(Math.abs(time - 2) < 0.05 && app.report(1) === 0, "old report survived");
        const saved = pixels(), last = writes;
        // Three pictures from an element of their own, while the player stays where it is.
        const color = (i, x, y) => [4, 5, 6, 7].map(field => app.still(i, field, x, y));
        const near = (a, b) => a.every((v, i) => Math.abs(v - b[i]) <= 12);
        const at = [[30, 30], [130, 94], [60, 175]];
        app.take("/sunrise.mp4", 320);
        await until("stills", () => app.taken() === 3);
        check(app.still(0, 0) === 320 && app.still(0, 1) === 180 && app.still(0, 3) === 4, "still size");
        check([1, 3.25, 4].every((t, i) => Math.abs(app.still(i, 2) - t) < 0.06), "still times");
        check(at.every(([x, y], i) => near(color(0, x, y), sample[i])), "still colors " + color(0, 30, 30));
        check(!near(color(0, 130, 94), color(1, 130, 94)), "a still of the time before");
        app.take("/sunrise.mp4", 100);
        await until("small stills", () => app.taken() === 3);
        check(app.still(0, 0) === 100 && app.still(0, 1) === 56, "small still size");
        // On its side, pixels twice as wide as high, only the last picture red, a second more sound.
        for (const side of [1, 2]) {
          app.take("/end.mp4", side);
          await until("the last still", () => app.taken() === 3);
          check([0, 1, 2].every(i => app.still(i, 0) === 1 && app.still(i, 1) === side), "a tiny still");
          check([1, 2].every(i => color(i, 0, 0)[0] > 200 && color(i, 0, 0)[2] < 60), "last still " + color(2, 0, 0));
        }
        app.take("/end.mp4", 320);
        await until("the last still at full size", () => app.taken() === 3);
        check(app.still(2, 0) === 36 && app.still(2, 1) === 128, "full size " + [app.still(2, 0), app.still(2, 1)]);
        if (document.createElement("video").canPlayType("video/webm; codecs=vp9")) {
          app.take("/clear.webm", 64);
          await until("transparent stills", () => app.taken() === 3);
          const [r, g, b, a] = color(0, 160, 90);
          check(app.still(0, 0) === 64 && r > 80 && g < 40 && b < 40 && a === 255, "transparent " + [r, g, b, a]);
        }
        app.take("/deny", 100);
        await until("foreign stills", () => app.taken() === 3, true);
        check(app.still(0, 0) === -1 && app.still(2, 0) === -1, "a foreign still");
        check(app.report(0) === next && JSON.stringify(saved) === JSON.stringify(pixels()), "stills moved the player");
        app.load("/deny");
        app.pause(0);
        await until("CORS", () => app.report(2) && !app.report(3), true);
        check(writes === last && JSON.stringify(saved) === JSON.stringify(pixels()), "CORS wrote a frame");
        return sample;
      } finally {
        app.dispose();
        adapter.dispose();
      }
    });
    assert.ok(denied > before, "no request reached the foreign origin");
    const expected = [[246, 188, 137], [255, 246, 201], [35, 72, 92]];
    colors.forEach((pixel, i) => {
      assert.equal(pixel[3], 255);
      expected[i].forEach((channel, j) => assert.ok(Math.abs(pixel[j] - channel) <= 12,
        `sample ${i} was ${pixel} expected ${expected[i]} ±12`));
    });
    console.log(type.name(), "real video PASS", colors);
    return true;
  } finally {
    await browser.close();
  }
}

try {
  for (const server of [main, other]) await once(server.listen(0, "127.0.0.1"), "listening");
  const results = await Promise.allSettled(engines.map(run));
  for (const result of results) if (result.status === "rejected") console.error(result.reason);
  assert.ok(results.every(r => r.status === "fulfilled") && results.some(r => r.value), "real video suite did not complete");
} finally {
  for (const server of [main, other]) { server.close(); server.closeAllConnections(); }
}
