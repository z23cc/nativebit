import assert from "node:assert/strict";
import { chromium } from "playwright";

const url = process.argv[2];
const viewport = { width: 1180, height: 760 };

async function scroll({ traceDraw }) {
  const warmup = 30, samples = 120;
  const host = window.__nbWebHost;
  const canvas = document.querySelector("#workbench");
  const list = document.querySelector('#mirror [role="listbox"]').getBoundingClientRect();
  const wheel = { clientX: list.x + list.width / 2, clientY: list.y + list.height / 2,
    deltaY: 20, deltaMode: 0, cancelable: true };
  const raf = window.requestAnimationFrame.bind(window);
  const frame = () => new Promise(raf);
  const p95 = samples => samples.sort((a, b) => a - b)[Math.ceil(samples.length * 0.95) - 1];
  const steps = [];
  let drawTime = 0, calls = 0, attributes = 0;
  if (!traceDraw) {
    // The renderer's submit timer excludes Wasm and post-submit ARIA updates.
    window.requestAnimationFrame = callback => raf(now => {
      const before = host.rafCount;
      const start = performance.now();
      callback(now);
      if (host.rafCount !== before) steps.push(performance.now() - start);
    });
  } else {
    // Each pass runs in its own document so instrumentation cannot affect the baseline.
    const observer = new MutationObserver(records => { attributes += records.length; });
    observer.observe(document.querySelector("#mirror"), { attributes: true, subtree: true });
    for (const type of [CanvasRenderingContext2D, OffscreenCanvasRenderingContext2D]) {
      const drawImage = type.prototype.drawImage;
      type.prototype.drawImage = function (...args) {
        const start = performance.now();
        drawImage.apply(this, args);
        drawTime += performance.now() - start;
        calls++;
      };
    }
  }
  const intervals = [], drawTimes = [];
  let previous = await frame();
  const begin = host.stat(8);
  // The renderer reports a rolling p95 over exactly 120 Accepted submissions.
  for (let i = -warmup; i < samples; i++) {
    if (document.hidden || !document.hasFocus()) throw new Error("Keep Chromium in the foreground");
    const count = host.stat(0);
    drawTime = 0;
    canvas.dispatchEvent(new WheelEvent("wheel", wheel));
    const now = await frame();
    if (host.stat(0) !== count + 1) throw new Error("Expected one Accepted frame per scroll step");
    if (i >= 0) {
      intervals.push(now - previous);
      drawTimes.push(drawTime);
    } else {
      calls = attributes = 0;
    }
    previous = now;
  }
  const scrollPt = (host.stat(8) - begin) / 10;
  if (traceDraw) return { scrollPt, attributes, drawCalls: calls, drawP95: p95(drawTimes) };
  if (steps.length !== warmup + samples) throw new Error(`Unexpected callback count: ${steps.length}`);
  const measured = steps.slice(warmup);
  const stepAvg = measured.reduce((a, b) => a + b) / measured.length;
  return { scrollPt, stepAvg, stepP95: p95(measured), submitP95: host.p95, intervalP95: p95(intervals) };
}

const browser = await chromium.launch({ headless: false });
try {
  const cdp = await browser.newBrowserCDPSession();
  const { gpu } = await cdp.send("SystemInfo.getInfo");
  console.log("Chromium", browser.version(), gpu.auxAttributes.glRenderer, gpu.featureStatus["2d_canvas"],
    gpu.featureStatus.gpu_compositing);
  assert.equal(gpu.featureStatus["2d_canvas"], "enabled", "Hardware Canvas2D required");
  assert.equal(gpu.featureStatus.gpu_compositing, "enabled", "Hardware compositing required");
  for (const deviceScaleFactor of [1, 2]) {
    const page = await browser.newPage({ viewport, deviceScaleFactor });
    const result = { dpr: deviceScaleFactor };
    for (const traceDraw of [false, true]) {
      await page.goto(url);
      await page.bringToFront();
      await page.waitForFunction(() => window.__nbWebHost && !__nbWebHost.pendingFrame);
      assert.deepEqual(await page.evaluate(() => {
        const canvas = document.querySelector("#workbench");
        return [devicePixelRatio, canvas.width, canvas.height];
      }), [deviceScaleFactor, viewport.width * deviceScaleFactor, viewport.height * deviceScaleFactor]);
      const data = await page.evaluate(scroll, { traceDraw });
      assert.equal(data.scrollPt, 3000);
      if (traceDraw) assert(data.drawCalls > 0, "Expected Canvas2D draw calls");
      Object.assign(result, data);
    }
    console.log("CANVAS_SCROLL", JSON.stringify(result, (_, v) => typeof v === "number" ? +v.toFixed(3) : v));
    await page.close();
  }
} finally {
  await browser.close();
}
