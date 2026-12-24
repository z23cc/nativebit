// SVG files as images of a Web app, from the file to the canvas behind the surface. What the
// renderer draws is tested in packages/nativebit/vector; here is what only a browser can show.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readdir, readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { once } from "node:events";
import { fileURLToPath } from "node:url";

const { chromium, webkit } = await import(process.env.PLAYWRIGHT_MODULE || "playwright");
const root = new URL("../../", import.meta.url);
execFileSync("moon", ["build", "--target", "wasm-gc", "--release", "--strip", "tests/svg_web"],
  { cwd: fileURLToPath(root), stdio: "inherit" });
// Text has to stay clear of the styles of the page. Late is a font of macOS that comes from the server.
const page = `<style>@font-face { font-family: Late; src: url(/late.ttf) }
  @font-face { font-family: Late; font-weight: 700; src: url(/late-bold.ttf) }
  * { letter-spacing: 9px; text-transform: uppercase; direction: rtl }</style><canvas width=64 height=64></canvas>`;
const files = new Map([["/", ["text/html", page]],
  ["/late.ttf", ["font/ttf", await readFile("/System/Library/Fonts/Supplemental/Courier New.ttf")]],
  ["/late-bold.ttf", ["font/ttf", await readFile("/System/Library/Fonts/Supplemental/Courier New Bold.ttf")]],
  ["/app.wasm", ["application/wasm",
    await readFile(new URL("_build/wasm-gc/release/build/z23cc/nativebit_tests/svg_web/svg_web.wasm", root))]]]);
const renderer = (await readdir(new URL("platform/web/js/", root))).filter(name => /^nb_.*\.mjs$/.test(name));
for (const path of ["image_decoder.mjs", "text_outlines.mjs", ...renderer.map(name => "js/" + name)]) {
  files.set("/" + path, ["text/javascript", await readFile(new URL("platform/web/" + path, root))]);
}
const others = [];
const server = createServer(async (request, response) => {
  // Long enough to draw without it.
  if (request.url === "/late-bold.ttf") await new Promise(resolve => setTimeout(resolve, 300));
  const file = files.get(request.url);
  if (!file) {
    others.push(request.url);
    return response.writeHead(404).end();
  }
  response.writeHead(200, { "Content-Type": file[0] }).end(file[1]);
});
server.listen(0, "127.0.0.1");
await once(server, "listening");
const origin = `http://127.0.0.1:${server.address().port}`;

const ns = `xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"`;
const shown = 1, tooComplex = 2, notLoaded = 3;
// A red and a half transparent blue pixel.
const png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAADklEQVR4nGP4z8AAQg0AD3oDfnfpf5cAAAAASUVORK5CYII=";
const laughs = Array.from({ length: 12 }, (_, i) =>
  `<g id="a${i + 1}">${`<use href="#a${i}"/>`.repeat(10)}</g>`).join("");
const deep = n => "<g>".repeat(n) + "</g>".repeat(n);
const cases = {
  "a gradient by a style sheet": {
    svg: `<svg ${ns} viewBox="0 0 4 4"><style>.a{fill:url(#g)}</style><linearGradient id="g"><stop stop-color="#f00"/>
      </linearGradient><rect class="a" width="2" height="4"/><rect x="2" width="2" height="4" fill="#0f0" opacity=".5"/></svg>`,
    side: 40, points: [[5, 5], [35, 5]], want: ["255,0,0,255", "0,255,0,128"],
  },
  "a picture inside of the file": {
    svg: `<svg ${ns} viewBox="0 0 2 1"><image width="2" height="1" style="image-rendering:pixelated" href="${png}"/></svg>`,
    side: 40, points: [[5, 10], [35, 10]], want: ["255,0,0,255", "0,0,255,128"],
  },
  // U+2588 is a full block. The black square and the heart are pictures with colors.
  "text without its color glyphs": {
    svg: `<svg ${ns} viewBox="0 0 40 10" font-family="Menlo" font-size="10"><text y="9" fill="#f00">\u2588</text>
      <text x="10" y="9">\u2b1b</text><text x="25" y="9">\ud83d\udda4</text></svg>`,
    side: 400, points: [[30, 50], [150, 50], [300, 50]], want: ["255,0,0,255", "0,0,0,0", "0,0,0,0"],
    unsupported: "text: color glyphs",
  },
  "lines along the text": {
    svg: `<svg ${ns} viewBox="0 0 100 100" font-family="Arial" font-size="40"><g stroke-width="0" fill="#00f">
      <text y="40" text-decoration="underline line-through overline" xml:space="preserve">    </text></g></svg>`,
    side: 100, points: [[20, 3], [20, 20], [20, 29], [20, 38], [20, 44], [20, 48]],
    want: ["0,0,255,255", "0,0,0,0", "0,0,255,255", "0,0,0,0", "0,0,255,255", "0,0,0,0"],
  },
  "text of a size without reason": {
    svg: `<svg ${ns} viewBox="0 0 4 4"><rect width="4" height="4" fill="#0f0"/><g transform="scale(1e-7)">
      <text font-size="9e5">\ufdfd W</text><text font-size="1e30">W</text><text font-size="1e-30">W</text>
      <text font-size="NaN">W</text></g></svg>`,
    side: 40, points: [[20, 30]], want: ["0,255,0,255"],
  },
  "ten thousand different letters": {
    svg: `<svg ${ns}><text>${Array.from({ length: 10_000 }, (_, i) => String.fromCharCode(0x4e00 + i)).join("")}</text></svg>`,
    side: 40, state: tooComplex,
  },
  "two thousand brackets": {
    svg: `<svg ${ns} viewBox="0 0 4 4"><rect width="4" height="4" fill="#0f0"/><text x="5" font-family="Arial">${"(".repeat(2000)}</text></svg>`,
    side: 40, points: [[20, 30]], want: ["0,255,0,255"],
  },
  "nothing from outside": {
    svg: `<?xml-stylesheet href="${origin}/sheet"?><svg ${ns} viewBox="0 0 4 4" onload="fetch('${origin}/onload')">
      <style>@import url(${origin}/import); @font-face { font-family: f; src: url(${origin}/font) }</style>
      <script>fetch("${origin}/script")</script><rect width="4" height="4" fill="#0f0"/>
      <image width="4" height="4" href="${origin}/picture"/><use href="${origin}/use#a"/>
      <foreignObject width="4" height="4"><img xmlns="http://www.w3.org/1999/xhtml" src="${origin}/html"/></foreignObject></svg>`,
    side: 40, points: [[20, 20]], want: ["0,255,0,255"],
  },
  "as large as it gets": {
    svg: `<svg ${ns} viewBox="0 0 4 4"><rect width="4" height="4" fill="#0f0"/></svg>`,
    side: 2000, points: [[1, 1], [1998, 1998]], want: ["0,255,0,255", "0,255,0,255"],
  },
  "a billion uses": { svg: `<svg ${ns}><path id="a0" d="M0 0h9v9z"/>${laughs}</svg>`, side: 40, state: tooComplex },
  "half a million levels": { svg: `<svg ${ns}>${deep(500_000)}</svg>`, side: 40, state: tooComplex },
};

// Text that the browser draws too, in the same fonts.
const text = body => `<svg ${ns} viewBox="0 0 200 200" width="200" height="200" font-family="Arial" font-size="40">${body}</svg>`;
const texts = {
  "plain text": text(`<text x="10" y="50">Hamburg</text>
    <text x="10" y="110" font-family="Times New Roman" font-style="italic" font-weight="700">fiQ &amp; 12</text>
    <text x="10" y="150" font-family="None, Verdana" font-size="12">Small letters, AVATAR</text>`),
  "a gradient": text(`<linearGradient id="g"><stop stop-color="#f00"/><stop offset="1" stop-color="#00f"/></linearGradient>
    <text x="10" y="110" font-size="60" font-weight="700" fill="url(#g)">Ramp</text>`),
  "a clip by text": text(`<clipPath id="c"><text x="10" y="120" font-size="70" font-weight="700">Clip</text></clipPath>
    <g clip-path="url(#c)"><rect width="100" height="200" fill="#0a0"/><rect x="100" width="100" height="200" fill="#a0a"/></g>`),
  "a mask by text": text(`<mask id="m"><rect width="200" height="200" fill="#fff"/><text x="10" y="120" font-size="70">Hole</text></mask>
    <rect y="50" width="200" height="100" fill="#06c" mask="url(#m)"/>`),
  "a pattern of text": text(`<pattern id="p" width="50" height="40" patternUnits="userSpaceOnUse"><text y="30">ab</text></pattern>
    <rect width="200" height="200" fill="url(#p)"/>`),
  "a turned parent": text(`<g transform="translate(100 100) rotate(30) skewX(20)"><text text-anchor="middle" y="12">Rotated</text></g>`),
  "a stroke": text(`<text x="10" y="120" font-size="70" font-weight="700" fill="#fd0" stroke="#000" stroke-width="3" stroke-linejoin="round">Rose</text>`),
  "places of letters": text(`<text x="10 50 100" y="40 60 40" rotate="0 20 -20">abcd</text><text x="190" y="110" text-anchor="end">end</text>
    <text x="10" y="110" dx="0 8 8" dy="0 6 -12">st<tspan fill="#c00">ep</tspan></text><text x="10" y="180" textLength="180">wide</text>`),
  "other scripts": text(`<g font-size="30"><text x="5" y="40">中文字体，漢字</text><text x="190" y="90" direction="rtl">السلام (اثنان) ab</text>
    <text x="190" y="140" direction="rtl">שלום (א) 12</text><text x="10" y="180">e\u0301 नमस्ते Ωж</text></g>`),
  "a long word": text(`<text x="190" y="110" font-size="20" font-weight="700" direction="rtl">${"ببسـ".repeat(7)}</text>`),
  "tiny and huge units": text(`<g transform="translate(10 80) scale(20)"><text font-size="2" fill="#c00">Tiny</text></g>
    <g transform="translate(10 160) scale(.01)"><text font-size="6000">Huge</text></g>`),
  "a slant that the font does not have": text(`<text x="10" y="110" font-family="PingFang SC" font-style="italic">字 fly</text>`),
  "a blur": text(`<filter id="f"><feGaussianBlur stdDeviation="3"/></filter><text x="10" y="110" font-size="60" filter="url(#f)">Blur</text>`),
};
// The share of the ink that may differ. An outline traced at 128 px to the em is off by a thousandth of
// it, which is 0.2 px here for letters of 200 px, on both sides of strokes that are 6 to 25 px wide.
// Smaller letters keep the smoothing of the system in the <img> of WebKit.
const tolerance = 0.06;

async function run(type) {
  const browser = await type.launch({ headless: true });
  try {
    const page = await browser.newPage();
    const errors = [];
    page.on("pageerror", error => errors.push(String(error)));
    await page.goto(origin);
    const formats = await page.evaluate(async files => {
      const { connectImages } = await import("/image_decoder.mjs");
      const { packBytesU16 } = await import("/js/nb_wire.mjs");
      let wake;
      const hooks = connectImages({ wake() { wake(); } }), p = hooks.imports;
      const results = [];
      for (const [mime, encoded] of Object.entries(files)) {
        const bytes = Uint8Array.from(atob(encoded), c => c.charCodeAt(0));
        const id = p.image_open(packBytesU16(bytes), bytes.length, mime);
        const animated = /png|webp/.test(mime);
        const frame = animated && await globalThis.ImageDecoder?.isTypeSupported(mime) ? 2 : 0;
        await new Promise(resolve => { wake = resolve; p.image_decode(id, frame, 128); });
        const state = p.image_state(id);
        if (state === 1 && frame) {
          const row = p.image_pixels(id);
          if (row.charCodeAt(1) !== 65535 || row.charCodeAt(5) || row.charCodeAt(10) !== 255)
            throw new Error(mime + ": wrong composition");
        }
        results.push([mime, frame, state]);
        p.image_close(id);
      }
      hooks.dispose();
      return results;
    }, {
      "image/png": "iVBORw0KGgoAAAANSUhEUgAAAAYAAAACCAYAAAB7Xa1eAAAACGFjVEwAAAADAAAAAiDj2+wAAAAaZmNUTAAAAAAAAAAGAAAAAgAAAAAAAAAAAAEAFAAAF4RfmAAAABVJREFUeJxjYGD4/x+CUQETugAMAACxsgP/9QCBwwAAABpmY1RMAAAAAQAAAAQAAAACAAAAAAAAAAAAAwAZAACKW3OOAAAAHWZkQVQAAAACeJxj/M/A8J+BgYGBEUIxMIFJJAAAVikDAjKJnmEAAAAaZmNUTAAAAAMAAAAEAAAAAgAAAAIAAAAAAAEABAAAUZ965QAAABdmZEFUAAAABHicY2SAg///QSQTQgACAC05AgJkrOjtAAAAAElFTkSuQmCC",
      "image/webp": "UklGRrwAAABXRUJQVlA4WAoAAAASAAAABQAAAQAAQU5JTQYAAAAAAAAAAgBBTk1GKAAAAAAAAAAAAAEAAAEAADIAAAJWUDhMDwAAAC8BQAAABxDR//4HIqL/AQBBTk1GLgAAAAAAAAAAAAMAAAEAAHgAAABWUDhMFgAAAC8DQAAADxDzv//zHw4UAgiAgiai//FBTk1GKgAAAAEAAAAAAAMAAAEAAPoAAAJWUDhMEQAAAC8DQAAQDxAx//MfjDJE9D8AAA==",
      "image/jxl": "/woAEBAJCAABADQASxiLFcJJ2uUBnEBtTw==",
      "image/avif": "AAAAIGZ0eXBhdmlmAAAAAGF2aWZtaWYxbWlhZk1BMUIAAADrbWV0YQAAAAAAAAAhaGRscgAAAAAAAAAAcGljdAAAAAAAAAAAAAAAAAAAAAAOcGl0bQAAAAAAAQAAAB5pbG9jAAAAAEQAAAEAAQAAAAEAAAETAAAAHgAAAChpaW5mAAAAAAABAAAAGmluZmUCAAAAAAEAAGF2MDFDb2xvcgAAAABqaXBycAAAAEtpcGNvAAAAFGlzcGUAAAAAAAAAAQAAAAEAAAAQcGl4aQAAAAADCAgIAAAADGF2MUOBAAwAAAAAE2NvbHJuY2x4AAEADQAGgAAAABdpcG1hAAAAAAAAAAEAAQQBAoMEAAAAJm1kYXQSAAoIGAAGCAhoNCAyEBAAAAAHyC+IW5gcmkeq1G8=",
    });
    for (const [mime, frame, state] of formats) {
      assert.ok(state === 1 || (state === 3 && mime === "image/jxl"), mime + " state " + state);
      console.log(type.name(), mime, frame, state);
    }
    const { results, inks, late, ends, odd, fontMs, calls } = await page.evaluate(async ({ cases, texts }) => {
      const { createRenderer } = await import("/js/nb_canvas_renderer.mjs");
      const { connectImages } = await import("/image_decoder.mjs");
      const { connectOutlines } = await import("/text_outlines.mjs");
      const renderer = createRenderer(document.querySelector("canvas"), {});
      let surface;
      const imports = { ...renderer.imports, surface_upload(id, gen, ...rest) {
        return renderer.imports.surface_upload(id, gen, ...rest) &&
          renderer.writeSurface(id, gen, target => { surface = target; });
      } };
      const images = connectImages({ renderer, wake() {} });
      const outlines = connectOutlines(), calls = { longest: 0, canvases: [] };
      function text_outline(...line) {
        const create = document.createElement, start = performance.now();
        document.createElement = function (...tag) {
          const element = create.apply(document, tag);
          if (tag[0] === "canvas") calls.canvases.push(element);
          return element;
        };
        try {
          return outlines.imports.text_outline(...line);
        } finally {
          delete document.createElement;
          calls.longest = Math.max(calls.longest, performance.now() - start);
        }
      }
      const module = await WebAssembly.compile(await (await fetch("/app.wasm")).arrayBuffer(),
        { builtins: ["js-string"], importedStringConstants: "_" });
      const app = (await WebAssembly.instantiate(module, { host: { ...imports, ...images.imports, text_outline, wake_after() {} } })).exports;
      async function settle() {
        const start = performance.now();
        let state, longest = 0;
        do {
          await new Promise(requestAnimationFrame);
          const before = performance.now();
          state = app.step(Math.floor(before));
          longest = Math.max(longest, performance.now() - before);
        } while (!state && performance.now() - start < 10_000);
        return { state, longest };
      }
      const look = points => points.map(([x, y]) => surface && String(surface.getImageData(x, y, 1, 1).data));
      async function draw(name, { svg, side, points = [] }) {
        surface = null;
        app.show(name, svg, side);
        return { ...await settle(), colours: look(points), unsupported: app.unsupported(svg) };
      }
      // The system opens its emoji font for the first color glyph of a process. A cold machine takes a second for
      // that in WebKit, for any page, so it happens before the clock.
      const warm = document.createElement("canvas").getContext("2d", { willReadFrequently: true });
      const start = performance.now();
      warm.font = "100px Menlo";
      warm.fillText("\u2588\u2b1b\ud83d\udda4", 0, 100);
      warm.getImageData(0, 0, 1, 1);
      const fontMs = performance.now() - start;
      const [first] = Object.values(cases);
      const results = { "before install_svg": await draw("before", first) };
      app.install();
      const side = 1000, inks = {};
      for (const [name, svg] of Object.entries(texts)) {
        calls.longest = 0;
        const { state, unsupported } = await draw(name, { svg, side });
        const image = new Image();
        image.src = "data:image/svg+xml," + encodeURIComponent(svg.replace(`width="200" height="200"`, `width="${side}"
          height="${side}" text-rendering="geometricPrecision" style="-webkit-font-smoothing: antialiased"`));
        await image.decode();
        const own = Object.assign(document.createElement("canvas"), { width: side, height: side }).getContext("2d");
        own.drawImage(image, 0, 0);
        const [ours, theirs] = [surface, own].map(target => {
          target.globalCompositeOperation = "destination-over";
          target.fillStyle = "#fff";
          target.fillRect(0, 0, side, side);
          return target.getImageData(0, 0, side, side).data;
        });
        let off = 0, ink = 0;
        for (let i = 0; i < ours.length; i++) {
          off += Math.abs(ours[i] - theirs[i]);
          ink += 255 - theirs[i];
        }
        inks[name] = { state, unsupported, ink, off: off / ink, longest: calls.longest };
      }
      for (const [name, one] of Object.entries(cases)) results[name] = await draw(name, one);
      // The system font has more space between the letters of a small size.
      const small = "A label of 13 px in the system font", ends = [];
      await draw("small", { side, svg: `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 250 250">
        <text y="100" font-family="system-ui" font-size="13">${small}</text></svg>` });
      const { data } = surface.getImageData(0, 0, side, side), ruler = document.createElement("canvas").getContext("2d");
      ends.push(data.reduce((end, v, i) => i % 4 === 3 && v > 127 ? Math.max(end, (i >> 2) % side) : end, 0) * 250 / side);
      ruler.font = "13px system-ui";
      ends.push(ruler.measureText(small).actualBoundingBoxRight);
      // Only the feet of the letters in Late reach the points. Its bold face starts to load once the other is there.
      const late = [], points = [[144, 47], [144, 97]];
      app.show("late", `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100" font-size="50" font-family="Late, Arial"
        stroke="#000" stroke-width="9"><text y="50">iiiii</text><text y="100" font-weight="700">iiiii</text></svg>`, 200);
      for (let i = 0; i < 3; i++) {
        await settle();
        late.push(look(points));
        await document.fonts.ready;
        app.fonts_changed();
      }
      const odd = outlines.imports.text_outline("", 'No"ne\\', "", 0);
      images.dispose();
      outlines.dispose();
      return { results, inks, late, ends, odd, fontMs,
        calls: calls.canvases.map(canvas => [canvas.width, canvas.height, canvas.isConnected]) };
    }, { cases, texts });
    console.log(`${type.name()}: the first color glyph took the system ${fontMs.toFixed(1)} ms`);
    assert.equal(results["before install_svg"].state, notLoaded);
    for (const [name, { state = shown, want = [], unsupported }] of Object.entries(cases)) {
      const got = results[name];
      assert.equal(got.state, state, `${type.name()}: ${name}`);
      assert.deepEqual(got.colours, want, `${type.name()}: ${name}`);
      if (unsupported) assert.equal(got.unsupported, unsupported);
      assert.ok(got.longest < 1000, `${type.name()}: ${name} held the page for ${got.longest} ms`);
      console.log(`${type.name()}: ${name}, longest block ${got.longest.toFixed(1)} ms`);
    }
    for (const [name, { state, unsupported, ink, off, longest }] of Object.entries(inks)) {
      console.log(`${type.name()}: ${name}, ${(off * 100).toFixed(1)}% of the ink differs, longest line ${longest.toFixed(1)} ms`);
      assert.deepEqual([state, unsupported], [shown, ""], `${type.name()}: ${name}`);
      assert.ok(ink > 1e6 && off < tolerance, `${type.name()}: ${name} differs by ${off} of the ink`);
    }
    assert.ok(Math.abs(ends[0] - ends[1]) < 1, `${type.name()}: a label in the system font ends at ${ends}`);
    assert.equal(odd, "", `${type.name()}: a missing family with a quote in its name`);
    const [no, yes] = ["0,0,0,0", "0,0,0,255"];
    assert.deepEqual(late, [[no, no], [yes, no], [yes, yes]], `${type.name()}: a font that loads late`);
    assert.deepEqual(calls, [[1024, 1024, false]], `${type.name()}: canvases for text`);
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
  }
}

try {
  for (const type of [chromium, webkit]) await run(type);
  assert.deepEqual(others.filter(url => url !== "/favicon.ico"), [], "asked for something outside of the file");
} finally {
  server.close();
  server.closeAllConnections();
}
