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
const files = new Map([["/", ["text/html", "<canvas width=64 height=64></canvas>"]],
  ["/app.wasm", ["application/wasm",
    await readFile(new URL("_build/wasm-gc/release/build/z23cc/nativebit_tests/svg_web/svg_web.wasm", root))]]]);
const renderer = (await readdir(new URL("platform/web/js/", root))).filter(name => /^nb_.*\.mjs$/.test(name));
for (const path of ["image_decoder.mjs", ...renderer.map(name => "js/" + name)]) {
  files.set("/" + path, ["text/javascript", await readFile(new URL("platform/web/" + path, root))]);
}
const others = [];
const server = createServer((request, response) => {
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
  "text is left out": {
    svg: `<svg ${ns} viewBox="0 0 4 4"><rect width="4" height="4" fill="#00f"/><text y="4" font-size="9">M</text></svg>`,
    side: 40, points: [[20, 20]], want: ["0,0,255,255"], unsupported: "text",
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

async function run(type) {
  const browser = await type.launch({ headless: true });
  try {
    const page = await browser.newPage();
    const errors = [];
    page.on("pageerror", error => errors.push(String(error)));
    await page.goto(origin);
    const results = await page.evaluate(async cases => {
      const { createRenderer } = await import("/js/nb_canvas_renderer.mjs");
      const { connectImages } = await import("/image_decoder.mjs");
      const renderer = createRenderer(document.querySelector("canvas"), {});
      let surface;
      const imports = { ...renderer.imports, surface_upload(id, gen, ...rest) {
        return renderer.imports.surface_upload(id, gen, ...rest) &&
          renderer.writeSurface(id, gen, target => { surface = target; });
      } };
      const images = connectImages({ renderer, wake() {} });
      const module = await WebAssembly.compile(await (await fetch("/app.wasm")).arrayBuffer(),
        { builtins: ["js-string"], importedStringConstants: "_" });
      const app = (await WebAssembly.instantiate(module, { host: { ...imports, ...images.imports, wake_after() {} } })).exports;
      async function draw(name, { svg, side, points = [] }) {
        surface = null;
        app.show(name, svg, side);
        const start = performance.now();
        let state, longest = 0;
        do {
          await new Promise(requestAnimationFrame);
          const before = performance.now();
          state = app.step(Math.floor(before));
          longest = Math.max(longest, performance.now() - before);
        } while (!state && performance.now() - start < 10_000);
        return { state, longest, colours: points.map(([x, y]) => surface && String(surface.getImageData(x, y, 1, 1).data)),
          unsupported: app.unsupported(svg) };
      }
      const [first] = Object.values(cases);
      const results = { "before install_svg": await draw("before", first) };
      app.install();
      for (const [name, one] of Object.entries(cases)) results[name] = await draw(name, one);
      images.dispose();
      return results;
    }, cases);
    assert.equal(results["before install_svg"].state, notLoaded);
    for (const [name, { state = shown, want = [], unsupported }] of Object.entries(cases)) {
      const got = results[name];
      assert.equal(got.state, state, `${type.name()}: ${name}`);
      assert.deepEqual(got.colours, want, `${type.name()}: ${name}`);
      if (unsupported) assert.equal(got.unsupported, unsupported);
      assert.ok(got.longest < 1000, `${type.name()}: ${name} held the page for ${got.longest} ms`);
      console.log(`${type.name()}: ${name}, longest block ${got.longest.toFixed(1)} ms`);
    }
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
