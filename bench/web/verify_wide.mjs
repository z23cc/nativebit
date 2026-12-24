import { readFile } from "node:fs/promises";
import assert from "node:assert/strict";
import { engines } from "./engines.mjs";

const code = await readFile(new URL("../../platform/web/wide.mjs", import.meta.url), "base64");
for (const engine of engines) {
  const browser = await engine.launch({ headless: true });
  try {
    const page = await browser.newPage();
    const sample = await page.evaluate(async url => {
      const { wide } = await import(url);
      const make = (width, height) => Object.assign(document.createElement("canvas"), { width, height });
      const output = wide.context(make(2, 1)), stage = wide.context(make(2, 1));
      let image;
      const api = wide.imports(output, stage, make, v => { image = v; return 42n; });
      const active = api.wide_probe(2, 0);
      const p3 = output.getContextAttributes?.().colorSpace === "display-p3";
      const words = [0x4400, 0x4400, 0x4400, 0x3c00, 0x3800, 0xb400, 0, 0x3800];
      const result = api.wide_upload(2, 1, String.fromCharCode(...words));
      const ctx = image.canvas.getContext("2d");
      return { active, p3, id: Number(result), bad: Number(api.wide_upload(2, 1, "")),
        pixels: [...ctx.getImageData(0,0,2,1).data], raw: [...image.data],
        sdr: api.wide_probe(0, 0), unknown: api.wide_probe(2, 2) };
    }, "data:text/javascript;base64," + code);
    assert.equal(sample.active, +sample.p3);
    assert.equal(sample.id, 42);
    assert.equal(sample.bad, 0);
    assert.equal(sample.sdr, 0);
    assert.equal(sample.unknown, -1);
    assert.deepEqual(sample.raw, [0x4400,0x4400,0x4400,0x3c00,0x3800,0xb400,0,0x3800]);
    assert.ok(sample.pixels.slice(0, 4).every(c => c >= 254));
    assert.ok(Math.abs(sample.pixels[4] - (sample.p3 ? 222 : 255)) <= 2 && sample.pixels[5] < 4 && Math.abs(sample.pixels[7]-128) <= 1);
    console.log("WIDE_PASS", engine.name(), sample);
  } finally { await browser.close(); }
}
