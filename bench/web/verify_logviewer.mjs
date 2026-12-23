import assert from "node:assert/strict";
import { mkdir } from "node:fs/promises";
import { join } from "node:path";
import { chromium, webkit } from "playwright";

const url = process.argv[2];
assert(url, "usage: node bench/web/verify_logviewer.mjs <url>");
const screenshots = process.env.LOGVIEWER_SCREENSHOTS;
if (screenshots) await mkdir(screenshots, { recursive: true });

const viewports = [{ width: 1060, height: 720 }, { width: 390, height: 600 }];
// NBAX v1 List and Row are exposed by the Web mirror as listbox and option.
const listSelector = '#mirror [role="listbox"][aria-label="Log entries"]';
const rowSelector = '[role="option"][aria-label]';
const timeoutLine = id => `#${id} ERROR 请求超时 🚀`;
const longLine = "#37 DEBUG Batch received " + "节点数据 · sample / ".repeat(180) + "end-of-record";

function visibleRows({ listSelector, rowSelector, afterFirst }) {
  const list = document.querySelector(listSelector);
  if (!list) return null;
  const bounds = list.getBoundingClientRect();
  const labels = Array.from(list.querySelectorAll(rowSelector)).flatMap(row => {
    const box = row.getBoundingClientRect();
    const visible = box.width > 0 && box.height > 0 &&
      box.top >= Math.max(bounds.top, 0) - 1 &&
      box.bottom <= Math.min(bounds.bottom, window.innerHeight) + 1;
    return visible ? [row.getAttribute("aria-label")] : [];
  });
  if (afterFirst !== undefined && (!labels.length || labels[0] === afterFirst)) return null;
  return labels;
}

async function canvasPoint(page, target) {
  const box = await target.boundingBox();
  assert(box?.width > 0 && box.height > 0, `missing canvas hit target for ${target}`);
  const point = { x: box.x + box.width / 2, y: box.y + box.height / 2 };
  const onCanvas = await page.evaluate(({ x, y }) =>
    document.elementFromPoint(x, y) === document.querySelector("#app"), point);
  assert(onCanvas, `pointer must hit the canvas for ${target}`);
  return point;
}

async function settled(page) {
  await page.waitForFunction(() => window.__nbWebHost && !window.__nbWebHost.pendingFrame);
}

async function canvasBrightness(canvas) {
  return canvas.evaluate(node => {
    const { width, height } = node;
    const { data } = node.getContext("2d").getImageData(0, 0, width, height);
    let total = 0, samples = 0;
    for (let y = 8; y < height; y += 16) {
      for (let x = 8; x < width; x += 16) {
        const offset = (y * width + x) * 4;
        if (data[offset + 3] !== 255) throw new Error("LogViewer canvas is not opaque");
        total += data[offset] + data[offset + 1] + data[offset + 2];
        samples++;
      }
    }
    return total / (3 * samples);
  });
}

async function verify(page, engine, viewport, otherViewport) {
  const size = `${viewport.width}x${viewport.height}`;
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.addInitScript(() => {
    const clipboard = { writes: [], replies: [] };
    Object.defineProperty(navigator, "clipboard", {
      value: Object.freeze({
        writeText(text) {
          clipboard.writes.push(text);
          return new Promise((resolve, reject) => {
            clipboard.replies.push(accepted => {
              if (accepted) resolve();
              else reject(new DOMException("Mock clipboard denied", "NotAllowedError"));
            });
          });
        },
      }),
    });
    window.__logviewerClipboard = clipboard;
  });
  assert((await page.goto(url))?.ok(), "LogViewer page did not load");
  await page.waitForFunction(() =>
    window.__nbWebHost?.acceptedFrames > 0 || !document.querySelector("#failure").hidden);
  assert.equal(await page.locator("#failure").textContent(), "");
  // A Signal entry speaks NBAX v6 only.
  assert.equal(await page.evaluate(() => window.__nbWebHost.exports.nb_wb_protocol_version(4)), 6);
  assert.equal(await page.evaluate(() => typeof window.__nbWebHost.exports.nb_wb_input_settled), "function");

  const canvas = page.locator("#app");
  const mirror = page.locator("#mirror");
  const exactText = value => mirror.getByText(value, { exact: true });
  const waitText = value => exactText(value).waitFor({ state: "attached" });
  const button = name => mirror.getByRole("button", { name, exact: true });
  const field = mirror.getByRole("textbox", { name: "Search logs", exact: true });
  const list = page.locator(listSelector);
  const rows = list.locator(rowSelector);
  const rowSelectors = { listSelector, rowSelector };
  const shot = async name => {
    if (screenshots) await page.screenshot({ path: join(screenshots, `${engine}-${size}-${name}.png`) });
  };
  const click = async target => {
    const { x, y } = await canvasPoint(page, target);
    await page.mouse.click(x, y);
    await settled(page);
  };
  const press = async (...keys) => {
    for (const key of keys) {
      await page.keyboard.press(key);
      await settled(page);
    }
  };
  const expectState = async (count, id) => {
    await waitText(`${count} results`);
    await waitText(id === null ? "No matches" : `Line ${id}`);
  };
  const expectVisible = async label => {
    assert((await page.evaluate(visibleRows, rowSelectors))?.includes(label),
      `expected row in the visible list viewport: ${label.split(" ", 1)[0]}`);
  };
  const writes = () => page.evaluate(() => window.__logviewerClipboard.writes);
  const expectCopy = async (trigger, line, accepted) => {
    const before = await writes();
    const status = accepted ? "Copied" : "Copy denied";
    await trigger();
    await page.waitForFunction(length => window.__logviewerClipboard.writes.length > length, before.length);
    assert.deepEqual(await writes(), [...before, line]);
    assert.equal(await exactText(status).count(), 0, `status ${status} appeared before the clipboard settled`);
    await page.evaluate(result => window.__logviewerClipboard.replies.shift()(result), accepted);
    await waitText(status);
    await settled(page);
    assert.deepEqual(await writes(), [...before, line], "a copy was replayed after acknowledgement");
  };
  const stats = () => page.evaluate(() => {
    const host = window.__nbWebHost;
    return {
      liveNodes: host.stat(18), layouts: host.stat(19), renderAttempts: host.stat(20),
      acceptedFrames: host.acceptedFrames,
      jsHeapBytes: performance.memory?.usedJSHeapSize ?? "N/A",
    };
  });

  await waitText("Logbook");
  await expectState(100000, 1);
  await settled(page);
  const initial = await stats();
  assert(initial.liveNodes > 0 && initial.liveNodes < 1000, "initial scene must virtualize 100000 rows");
  assert(initial.layouts > 0 && initial.renderAttempts >= initial.acceptedFrames);
  const light = await canvasBrightness(canvas);
  await shot("initial");

  await canvas.focus();
  await press("Tab", "Tab", "Tab");
  const imeRoute = await page.evaluate(() => {
    if (document.activeElement.matches("textarea[data-nb-ime]")) return "textarea";
    const canvas = document.querySelector("#app");
    if (document.activeElement === canvas && canvas.editContext) return "EditContext";
    throw new Error("Tab did not focus the search input");
  });
  // Synthetic events exercise the browser's active IME bridge without an OS input method.
  await page.evaluate(text => {
    const target = document.querySelector("#app").editContext ?? document.activeElement;
    target.dispatchEvent(new CompositionEvent("compositionstart", { bubbles: true }));
    if (target === document.activeElement) {
      target.dispatchEvent(new CompositionEvent("compositionupdate", { data: text, bubbles: true }));
    } else {
      target.dispatchEvent(new TextUpdateEvent("textupdate", {
        text, updateRangeStart: 0, updateRangeEnd: 0, selectionStart: text.length, selectionEnd: text.length,
      }));
    }
  }, "超时");
  await page.waitForFunction(() => window.__nbWebHost.stat(5) === 1);
  await page.evaluate(() => {
    for (const type of ["keydown", "keyup"]) {
      document.activeElement.dispatchEvent(new KeyboardEvent(type, {
        key: "Enter", code: "Enter", isComposing: true, bubbles: true, cancelable: true,
      }));
    }
  });
  await settled(page);
  assert.equal(await page.evaluate(() => window.__nbWebHost.stat(5)), 1);
  await expectState(100000, 1);
  await page.evaluate(text => {
    const target = document.querySelector("#app").editContext ?? document.activeElement;
    target.dispatchEvent(new CompositionEvent("compositionend", { data: text, bubbles: true }));
  }, "超时");
  await page.waitForFunction(() => window.__nbWebHost.stat(5) === 0);
  assert.equal(await field.textContent(), "超时");
  await expectState(100000, 1);
  await press("Enter");
  await expectState(1000, 100);
  await expectVisible(timeoutLine(100));
  await shot("search");

  await click(button("Next"));
  await expectState(1000, 200);
  await expectVisible(timeoutLine(200));
  await press("Tab", "Tab"); // Next → Clear → Log entries.
  const firstBeforeWheel = (await page.evaluate(visibleRows, rowSelectors))?.[0];
  assert(firstBeforeWheel, "list has no visible rows before scrolling");
  const point = await canvasPoint(page, list);
  await page.mouse.move(point.x, point.y);
  await page.mouse.wheel(0, 420);
  await page.waitForFunction(visibleRows, { ...rowSelectors, afterFirst: firstBeforeWheel });
  await settled(page);
  await expectState(1000, 200);

  await press("ArrowDown");
  await expectState(1000, 300);
  await expectVisible(timeoutLine(300));
  await press("ArrowUp");
  await expectState(1000, 200);
  await expectVisible(timeoutLine(200));
  await expectCopy(() => press("Tab", "Enter"), timeoutLine(200), true);
  await expectCopy(() => click(button("Copy line")), timeoutLine(200), false);
  await shot("denied");

  await click(button("Dark theme"));
  await button("Light theme").waitFor({ state: "attached" });
  assert((await canvasBrightness(canvas)) < light, "theme switch did not darken the canvas");
  for (const target of [otherViewport, viewport]) {
    await page.setViewportSize(target);
    await page.waitForFunction(({ width, height }) => {
      const canvas = document.querySelector("#app");
      return canvas.width === width * devicePixelRatio && canvas.height === height * devicePixelRatio;
    }, target);
    await settled(page);
    await expectState(1000, 200);
    await expectVisible(timeoutLine(200));
    await button("Light theme").waitFor({ state: "attached" });
  }
  await shot("dark");

  await click(button("Append 100"));
  await expectState(1001, 200);
  await expectVisible(timeoutLine(200));
  await click(list.getByRole("option", { name: timeoutLine(200), exact: true }));
  await press("End");
  await expectState(1001, 100100);
  await expectVisible(timeoutLine(100100));
  await click(button("Clear"));
  await expectState(100100, 100100);
  await expectVisible(timeoutLine(100100));
  assert.equal(await field.textContent(), "");

  await click(field);
  await page.keyboard.insertText("no-such-entry");
  await settled(page);
  assert.equal(await field.textContent(), "no-such-entry");
  await expectState(100100, 100100);
  await click(button("Search"));
  await expectState(0, null);
  assert.equal(await rows.count(), 0, "empty results still exposed log rows");
  assert.deepEqual(await writes(), [timeoutLine(200), timeoutLine(200)]);
  await shot("empty");
  await click(button("Clear"));
  await expectState(100100, 100100);
  await expectVisible(timeoutLine(100100));

  await click(field);
  await page.keyboard.insertText("#37 ");
  await settled(page);
  await click(button("Search"));
  await waitText("Line 37");
  // NBAX labels are capped at 256 UTF-16 code units. Copy must preserve the full source.
  await expectVisible(longLine.slice(0, 256));
  await expectCopy(() => click(button("Copy line")), longLine, true);
  const final = await stats();
  // Two sessions in one Wasm instance both start their command IDs at one. A Signal entry
  // requires the NBAX v2–v6 chain (2048 | 4096 | 8192 | 16384 | 32768) the page grants it.
  for (let i = 0; i < 2; i++) {
    assert.equal(await page.evaluate(({ width, height }) =>
      window.__nbWebHost.exports.nb_wb_init(
        width, height, devicePixelRatio, 2, 16 | 2048 | 4096 | 8192 | 16384 | 32768), viewport), 0);
    await expectState(100000, 1);
    await click(button("Copy line"));
    await waitText("Copying…");
  }
  await page.evaluate(() => window.__logviewerClipboard.replies.shift()(true));
  await settled(page);
  assert.equal(await exactText("Copying…").count(), 1, "previous session confirmed a new copy");
  await page.evaluate(() => window.__logviewerClipboard.replies.shift()(false));
  await waitText("Copy denied");
  assert.deepEqual(errors, []);
  console.log("WEB_LOGVIEWER_PASS", engine, size, JSON.stringify({ imeRoute, initial, final }));
}

for (const engine of [chromium, webkit]) {
  const browser = await engine.launch();
  try {
    for (const [index, viewport] of viewports.entries()) {
      const page = await browser.newPage({ viewport });
      page.setDefaultTimeout(12000);
      try {
        await verify(page, engine.name(), viewport, viewports[1 - index]);
      } catch (error) {
        console.error("WEB_LOGVIEWER_FAIL", engine.name(), `${viewport.width}x${viewport.height}`);
        throw error;
      } finally {
        await page.close();
      }
    }
  } finally {
    await browser.close();
  }
}
