import { readFile } from "node:fs/promises";
import assert from "node:assert/strict";
import { engines } from "./engines.mjs";

const code = await readFile(new URL("../../platform/web/wide.mjs", import.meta.url), "base64");
for (const engine of engines) {
  const browser = await engine.launch({ headless: true });
  try {
    const page = await browser.newPage();
    for (const cpu of [true, false]) {
      const sample = await page.evaluate(async ([url,cpu]) => {
        const { wide } = await import(url);
        const canvases = [];
        const make = (width, height) => {
          const canvas = Object.assign(document.createElement("canvas"), { width, height });
          canvases.push(canvas);
          return canvas;
        };
        const output = wide.context(make(2, 1)), stage = wide.context(make(2, 1));
        if (cpu) {
          const get = HTMLCanvasElement.prototype.getContext;
          HTMLCanvasElement.prototype.getContext = function(type, options) {
            return type === "webgl2" ? null : get.call(this, type, options);
          };
          globalThis.reset = () => { HTMLCanvasElement.prototype.getContext = get; };
        }
        let image;
        const api = wide.imports(output, stage, make, v => { image = v; return 42n; });
        const active = api.wide_probe(2, 0);
        const p3 = output.getContextAttributes?.().colorSpace === "display-p3";
        const words = [0x4400, 0x4400, 0x4400, 0x3c00, 0x3800, 0xb400, 0, 0x3800];
        const result = api.wide_upload(2, 1, String.fromCharCode(...words));
        const ctx = image.draw().getContext("2d");
        if (cpu) globalThis.reset();
        const sample = { active, p3, id: Number(result), bad: Number(api.wide_upload(2, 1, "")),
          pixels: [...ctx.getImageData(0,0,2,1).data], raw: [...image.data],
          gpu: !!image.texture, tones: [0,1,2].map(k => {image.draw([-2,k]);return ctx.getImageData(0,0,1,1).data[0];}), sdr: api.wide_probe(0, 0), srgb: image.draw().getContext("2d").getImageData(1,0,1,1).data[0], unknown: api.wide_probe(2, 2) };
        const tex = image.texture;
        if (tex) {
          const gl = canvases.map(c => c.getContext("webgl2")).find(g => g?.isTexture(tex));
          image.release();
          sample.deleted = !gl.isTexture(tex);
        }
        return sample;
      }, ["data:text/javascript;base64," + code,cpu]);
      if (cpu) assert.equal(sample.gpu,false);
      if (sample.gpu) assert.equal(sample.deleted,true);
      assert.ok(sample.srgb >= 254);
      assert.equal(sample.active, +sample.p3);
      assert.equal(sample.id, 42);
      assert.equal(sample.bad, 0);
      assert.ok([255,188,232].every((v,i) => Math.abs(v - sample.tones[i]) <= 2));
      assert.equal(sample.sdr, 0);
      assert.equal(sample.unknown, -1);
      assert.deepEqual(sample.raw, [0x4400,0x4400,0x4400,0x3c00,0x3800,0xb400,0,0x3800]);
      assert.ok(sample.pixels.slice(0, 4).every(c => c >= 254));
      assert.ok(Math.abs(sample.pixels[4] - (sample.p3 ? 222 : 255)) <= 2 && sample.pixels[5] < 4 && Math.abs(sample.pixels[7]-128) <= 1);
      console.log("WIDE_PASS", engine.name(), sample);
    }
  } finally { await browser.close(); }
}
