// SVG files in the image decoder of the page, in the browsers that are installed.
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import * as browsers from "playwright";

const decoder = await readFile(new URL("../../platform/web/image_decoder.mjs", import.meta.url));
const requests = [];
const server = createServer((request, response) => {
  requests.push(request.url);
  const script = request.url === "/image_decoder.mjs";
  response.setHeader("content-type", script ? "text/javascript" : "text/html");
  response.end(script ? decoder : request.url === "/" ? "<!doctype html>" : "");
});
await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
const origin = `http://127.0.0.1:${server.address().port}`;

const ns = `xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"`;
const laughs = link => `<g id="a0"><rect width="9" height="9"/></g>` +
  Array.from({ length: 12 }, (_, i) => `<g id="a${i + 1}">${link(`a${i}`).repeat(10)}</g>`).join("");
const masks = link => laughs(id => `<rect width="9" height="9" ${link(id.slice(1))}/>`)
  .replaceAll("<g ", "<mask ").replaceAll("</g>", "</mask>");
const red = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC", "base64");
const dot = (w, h) => {
  const file = Buffer.from(red);
  file.writeUInt32BE(w, 16);
  file.writeUInt32BE(h, 20);
  return "data:image/png;base64," + file.toString("base64");
};
const inside = svg => `<image width="4" height="4" xlink:href="data:image/svg+xml;base64,${btoa(svg)}"/>`;

// Each answers [state, width, height, full width, full height, colours at the points asked for].
const cases = {
  "natural size from the view box alone": {
    svg: `<svg ${ns} viewBox="0 0 30 20"><rect width="30" height="20" fill="#f00"/></svg>`,
    side: 90, points: [[1, 1], [88, 58]], want: [1, 90, 60, 30, 20, ["255,0,0,255", "255,0,0,255"]],
  },
  "only the size": {
    svg: `<svg ${ns} width="1in" height="50%" viewBox="0 0 30 20"/>`, side: 0, want: [1, 0, 0, 96, 10, []],
  },
  "no size at all, stretched": {
    svg: `<svg ${ns}><rect width="150" height="150" fill="#00f"/></svg>`,
    side: 600, points: [[290, 10], [310, 10]], want: [1, 600, 300, 300, 150, ["0,0,255,255", "0,0,0,0"]],
  },
  "sharp at every size": {
    svg: `<svg ${ns} width="8" height="8"><rect width="4" height="8"/></svg>`,
    side: 1600, points: [[798, 800], [801, 800]], want: [1, 1600, 1600, 8, 8, ["0,0,0,255", "0,0,0,0"]],
  },
  // The same sizes are in "the size of a file is worked out after its style" for native.
  ...Object.fromEntries([
    [`style="width:24px;height:24px"`, "", 24, 24],
    [`viewBox="0 0 30 20" style="width:60px"`, "", 60, 40],
    [`viewBox="0 0 30 20" width="9" height="9" style="width:auto;height:40px!important"`, "svg{height:7px}", 60, 40],
    [`viewBox="0 0 30 20" id="i" class="c"`, "#i{width:30px}.c{width:40px}svg{width:50px}svg,b{height:20px}", 30, 20],
    [`viewBox="0 0 30 20"`, "@media print{svg{width:9px}}@media screen{svg{width:60px}}svg{width:calc(1px + 1px)}", 60, 40],
    [`viewBox="0 0 30 20" font-size="20" width="3em"`, "", 60, 40],
    [`viewBox="0 0 30 20" width="60"`, "svg{min-width:200px;max-height:5px;padding:9px;border:5px solid red;inline-size:9px!important}", 60, 40],
    [`viewBox="0 0 30 20" width="60" style="inline-size:9px!important;max-width:9px!important;margin:9px"`, "", 60, 40],
  ].map(([root, sheet, w, h], i) => [`the size after the style, ${i}`, {
    svg: `<svg ${ns} ${root}><style>${sheet}</style><rect width="1000" height="1000" fill="#f00"/></svg>`,
    side: Math.max(w, h) * 2, points: [[1, 1], [w * 2 - 2, h * 2 - 2]], want: [1, w * 2, h * 2, w, h, ["255,0,0,255", "255,0,0,255"]],
  }])),
  "the size of a file in a file, after its style": {
    svg: `<svg ${ns} viewBox="0 0 40 40"><image href="data:image/svg+xml;base64,${
      btoa(`<svg ${ns} style="width:20px;height:20px"><rect width="99" height="99" fill="#f00"/></svg>`)}"/></svg>`,
    side: 40, points: [[1, 1], [18, 18], [22, 22]], want: [1, 40, 40, 40, 40, ["255,0,0,255", "255,0,0,255", "0,0,0,0"]],
  },
  "currentColor is black": {
    svg: `<svg ${ns} viewBox="0 0 4 4"><rect width="4" height="4" fill="currentColor"/></svg>`,
    side: 4, points: [[2, 2]], want: [1, 4, 4, 4, 4, ["0,0,0,255"]],
  },
  "text": {
    svg: `<svg ${ns} viewBox="0 0 40 40"><text x="0" y="36" font-family="sans-serif" font-weight="bold" font-size="48">I</text></svg>`,
    side: 400, points: "ink", want: [1, 400, 400, 40, 40, [true]],
  },
  "a style sheet": {
    svg: `<svg ${ns} viewBox="0 0 4 4"><style>.a{fill:url(#g)}@media all{#b{fill:#0f0}}</style><linearGradient id="g"><stop stop-color="#f00"/></linearGradient><rect class="a" width="2" height="4"/><rect id="b" x="2" width="2" height="4"/></svg>`,
    side: 40, points: [[5, 5], [35, 5]], want: [1, 40, 40, 4, 4, ["255,0,0,255", "0,255,0,255"]],
  },
  "no script, nothing from outside": {
    svg: `<?xml-stylesheet href="${origin}/sheet"?><svg ${ns} viewBox="0 0 4 4" onload="fetch('${origin}/onload')">
      <style>@import url(${origin}/import); @font-face { font-family: f; src: url(${origin}/font) }</style>
      <script>fetch("${origin}/script"); document.documentElement.innerHTML = ""</script>
      <script href="${origin}/script-file"/>
      <rect width="4" height="4" fill="#0f0"/><text font-family="f">x</text>
      <image width="4" height="4" href="${origin}/picture"/><use href="${origin}/use#a"/>
      <foreignObject width="4" height="4"><iframe xmlns="http://www.w3.org/1999/xhtml" src="${origin}/frame"/></foreignObject></svg>`,
    side: 40, points: [[20, 35]], want: [1, 40, 40, 4, 4, ["0,255,0,255"]],
  },
  "an SVG in an SVG": {
    svg: `<svg ${ns} viewBox="0 0 4 4">${inside(`<svg ${ns} viewBox="0 0 4 4">${inside(`<svg ${ns} viewBox="0 0 1 1"><rect width="1" height="1" fill="#00f"/></svg>`)}</svg>`)}</svg>`,
    side: 40, points: [[20, 20]], want: [1, 40, 40, 4, 4, ["0,0,255,255"]],
  },
  "a billion SVGs": {
    svg: `<svg ${ns}>${inside(`<svg ${ns}>${laughs(id => `<use xlink:href="#${id}"/>`)}</svg>`)}</svg>`, side: 9, state: 4,
  },
  "a billion uses": { svg: `<svg ${ns}>${laughs(id => `<use xlink:href="#${id}"/>`)}</svg>`, side: 9, state: 4 },
  "a billion masks by style sheet": {
    svg: `<svg ${ns}><style>${Array.from({ length: 13 }, (_, i) => `.m${i}{mask:url(#a${i})}`).join("")}</style>${
      laughs(id => `<rect width="9" height="9" class="m${id.slice(1)}"/>`).replaceAll("<g ", "<mask ").replaceAll("</g>", "</mask>")}</svg>`,
    side: 9, state: 4,
  },
  // What is not in a plain form is taken out, and the rest is drawn.
  ...Object.fromEntries(["href", "xlink:href"].flatMap(name => ["#%61ID", "#&#92;61ID", " #aID", "", "x.svg#aID"].map(form =>
    [`${name}="${form}"`, { drawn: laughs(id => `<use ${name}="${form.replace("ID", id.slice(1))}"/>`) }]))),
  ...Object.fromEntries(["url(\\23 aID)", "u\\72l(#aID)", "url('#aID')", "url(/**/#aID)", "url/**/(#aID)", "URL(#aID)", "url( #aID )",
    "var(--m)", "url(#%61ID)", "image-set('#aID' 1x)", "src('#aID')"].flatMap(form => [
      [`mask="${form}"`, { drawn: masks(id => `mask="${form.replace("ID", id)}"`) }],
      // The browser itself writes some of these in the plain form. Then they are counted.
      [`style="mask:${form}"`, { states: [1, 4], svg: `<svg ${ns}>${masks(id => `style="--m:url(#a${id});mask:${form.replace("ID", id)}"`)}</svg>`, side: 9 }],
      [`<style> mask:${form}`, { states: [1, 4], svg: `<svg ${ns}><style>${Array.from({ length: 13 }, (_, i) =>
        `.m${i}{--m:url(#a${i});mask:${form.replace("ID", i)}}`).join("")}</style>${masks(id => `class="m${id}"`)}</svg>`, side: 9 }],
    ])),
  "a billion patterns by inheritance": {
    svg: `<svg ${ns}>${Array.from({ length: 12 }, (_, i) => `<pattern id="p${i + 1}" width="9" height="9"><g fill="url(#p${i})">${
      `<rect width="9" height="9"/>`.repeat(10)}</g></pattern>`).join("")}<rect width="9" height="9" fill="url(#p12)"/></svg>`, side: 9, state: 4,
  },
  "a billion uses in a picture of a filter": {
    svg: `<svg ${ns}><filter id="f"><feImage xlink:href="data:image/svg+xml;base64,${
      btoa(`<svg ${ns}>${laughs(id => `<use href="#${id}"/>`)}</svg>`)}"/></filter><rect width="9" height="9" filter="url(#f)"/></svg>`, side: 9, state: 4,
  },
  ...Object.fromEntries(["mask", "marker", "fill"].flatMap(name => [
    [`${name} by a variable with a second choice`, { drawn: masks(id => `style="${name}:var(--x,url(#a${id}))"`) }],
    [`${name} by a variable with a second choice in a sheet`, { drawn: `<style>${Array.from({ length: 13 }, (_, i) =>
      `.m${i}{${name}:var(--x,url(#a${i}))}`).join("")}</style>${masks(id => `class="m${id}"`)}` }],
  ])),
  "a billion patterns by inheritance from outside": {
    svg: `<svg ${ns}>${Array.from({ length: 12 }, (_, i) => `<g fill="url(#p${i})"><pattern id="p${i + 1}" width="9" height="9">${
      `<rect width="9" height="9"/>`.repeat(10)}</pattern></g>`).join("")}<rect width="9" height="9" fill="url(#p12)"/></svg>`, side: 9, state: 4,
  },
  "markers at every point of a short path": {
    svg: `<svg ${ns}>${Array.from({ length: 3 }, (_, i) => `<marker id="m${i + 1}"><path ${i ? `marker-mid="url(#m${i})"` : ""} d="M0 0${
      "h1".repeat(100)}"/></marker>`).join("")}<path marker-mid="url(#m3)" d="M0 0${"h1".repeat(100)}"/></svg>`, side: 9, state: 4,
  },
  "one long path many times": {
    svg: `<svg ${ns}><path id="a0" d="M0 0${"L9 9L0 5".repeat(1e5)}" stroke="red"/>${Array.from({ length: 4 }, (_, i) =>
      `<g id="a${i + 1}">${`<use href="#a${i}"/>`.repeat(10)}</g>`).join("")}</svg>`, side: 9, state: 4,
  },
  // As browsers draw it: an arrow has no arrow of its own.
  "a sheet that gives every path an arrow, also the one in the arrow": {
    svg: `<svg ${ns} viewBox="0 0 4 4"><style>path{marker-end:url(#m)}</style><marker id="m" markerUnits="userSpaceOnUse" markerWidth="4" markerHeight="4" refX="1" refY="1"><path d="M0 0h2v2h-2z" fill="red"/></marker><path d="M0 2h2" stroke="blue"/></svg>`,
    side: 40, points: [[25, 25]], want: [1, 40, 40, 4, 4, ["255,0,0,255"]],
  },
  "a line of 10,000 points with markers": {
    svg: `<svg ${ns} viewBox="0 0 9 9"><marker id="m"><circle r="1"/></marker><path marker-mid="url(#m)" fill="none" stroke="red" d="M0 0${
      Array.from({ length: 1e4 }, (_, i) => `L${i % 9}.25 ${i % 7}.75`).join("")}"/></svg>`, side: 9, state: 1,
  },
  "patterns in patterns": {
    svg: `<svg ${ns} viewBox="0 0 9 9" fill="url(#g)"><linearGradient id="g"><stop stop-color="red"/></linearGradient>${
      `<pattern width="9" height="9">`.repeat(60)}${"</pattern>".repeat(60)}<rect width="9" height="9"/></svg>`,
    side: 9, states: [1, 4],
  },
  "a pattern that inherits itself": {
    svg: `<svg ${ns} viewBox="0 0 9 9" fill="url(#p)"><pattern id="p" width="1" height="1"><rect width="9" height="9"/><rect width="9" height="9" fill="red"/></pattern><rect width="9" height="9"/></svg>`,
    side: 9, points: [[5, 5]], want: [1, 9, 9, 9, 9, ["255,0,0,255"]],
  },
  "loops that hide a billion uses": {
    states: [1, 4], side: 9, svg: `<svg ${ns}>${Array.from({ length: 12 }, (_, i) => `<g id="a${i + 1}">${`<use href="#a${i}"/>`.repeat(10)}<g id="b${i + 1}">${
      `<use href="#a${i + 1}"/>`.repeat(10)}</g></g>`).reverse().join("")}<rect id="a0" width="9" height="9"/><use href="#b12"/></svg>`,
  },
  "a loop": { drawn: `<g id="a"><use href="#b"/></g><g id="b"><use href="#a"/><rect width="9" height="9"/></g>` },
  "a sheet that fits only the size it is drawn at": {
    svg: `<svg ${ns} viewBox="0 0 9 9"><style>${Array.from({ length: 13 }, (_, i) => `svg[width="9"] .m${i}{mask:url(#a${i})}`).join("")}</style>${
      masks(id => `class="m${id}"`)}</svg>`, side: 9, state: 4,
  },
  "pictures in the picture": {
    svg: `<svg ${ns} viewBox="0 0 4 4">${`<image width="4" height="4" href="${dot(1, 1)}"/>`.repeat(50)}</svg>`,
    side: 40, points: [[20, 20]], want: [1, 40, 40, 4, 4, ["255,0,0,255"]],
  },
  "a picture of 16 million pixels many times": {
    svg: `<svg ${ns} viewBox="0 0 4 4">${`<image width="4" height="4" href="${dot(4000, 4000)}"/>`.repeat(500)}</svg>`, side: 40, state: 1,
  },
  "more pixels than that in two pictures": {
    svg: `<svg ${ns}>${inside(`<svg ${ns}><image href="${dot(4000, 4000)}"/></svg>`)}<image href="${dot(1, 1)}"/></svg>`, side: 40, state: 4,
  },
  "a billion entities": {
    svg: `<!DOCTYPE svg [<!ENTITY a0 "xxxxxxxxxx">${Array.from({ length: 12 }, (_, i) =>
      `<!ENTITY a${i + 1} "${`&a${i};`.repeat(10)}">`).join("")}]><svg ${ns}><text>&a12;</text></svg>`,
    side: 9, state: 2,
  },
  "a huge view box": {
    svg: `<svg ${ns} viewBox="0 0 1e30 1e30"><rect width="1e30" height="1e30"/></svg>`,
    side: 10, points: [[5, 5]], want: [1, 10, 10, 1e9, 1e9, null],
  },
  "a filter region of 1e9": {
    svg: `<svg ${ns} viewBox="0 0 10 10"><filter id="f" filterUnits="userSpaceOnUse" width="1e9" height="1e9"><feGaussianBlur stdDeviation="1e6"/></filter><rect width="9" height="9" filter="url(#f)"/></svg>`,
    side: 10, points: [[5, 5]], want: [1, 10, 10, 10, 10, null],
  },
  "not an SVG": { svg: `<svg ${ns}><g></svg>`, side: 9, state: 2 },
};

for (const item of Object.values(cases)) {
  if (item.drawn) Object.assign(item, { svg: `<svg ${ns} viewBox="0 0 9 9">${item.drawn}</svg>`, side: 9, state: 1 });
}

async function run({ svg, side, points }) {
  const { connectImages } = await import("/image_decoder.mjs");
  const drawn = [];
  const hooks = connectImages({
    wake() {},
    renderer: { writeSurface(_, __, write) {
      const canvas = Object.assign(document.createElement("canvas"), { width: port.image_w(ticket), height: port.image_h(ticket) });
      const target = canvas.getContext("2d");
      write(target);
      const pixels = target.getImageData(0, 0, canvas.width, canvas.height).data;
      if (points === "ink") drawn.push(pixels.some(byte => byte > 0));
      else for (const [x, y] of points ?? []) drawn.push([...pixels.subarray((y * canvas.width + x) * 4, (y * canvas.width + x) * 4 + 4)].join());
      return 1;
    } },
  });
  const port = hooks.imports;
  const bytes = new TextEncoder().encode(svg);
  let packed = "";
  for (let i = 0; i < bytes.length; i += 2) packed += String.fromCharCode(bytes[i] | (bytes[i + 1] ?? 0) << 8);
  const started = performance.now();
  const ticket = port.image_open(packed, bytes.length, "image/svg+xml");
  port.image_decode(ticket, 0, side);
  while (port.image_state(ticket) === 0) await new Promise(resolve => setTimeout(resolve, 5));
  if (port.image_w(ticket)) port.image_place(ticket, 1, 1);
  const result = [port.image_state(ticket), port.image_w(ticket), port.image_h(ticket),
    port.image_full_w(ticket), port.image_full_h(ticket), drawn];
  hooks.dispose();
  return { result, ms: performance.now() - started };
}

let failed = 0;
for (const name of (process.env.SVG_BROWSERS ?? "chromium,webkit").split(",")) {
  const browser = await browsers[name].launch();
  try {
    const page = await browser.newPage();
    await page.goto(origin);
    requests.length = 0;
    for (const [title, item] of Object.entries(cases)) {
      try {
        const { result, ms } = await Promise.race([page.evaluate(run, item),
          new Promise((_, stop) => setTimeout(stop, 5000, new Error("still drawing after 5 s")))]);
        if (item.states) assert(item.states.includes(result[0]), `state ${result[0]}`);
        else if (item.state) assert.equal(result[0], item.state);
        else assert.deepEqual(result.map((part, i) => i === 5 && !item.want[5] ? null : part), item.want);
        assert(ms < 3000, `${ms} ms`);
      } catch (error) {
        failed++;
        console.error(`FAIL ${name}: ${title}\n${error.message}`);
      }
    }
    assert.deepEqual(requests.filter(url => url !== "/image_decoder.mjs" && url !== "/favicon.ico"), []);
    console.log(`${name} ${browser.version()}: ${Object.keys(cases).length} SVG files`);
  } finally {
    await browser.close();
  }
}
server.close();
process.exitCode = failed ? 1 : 0;
