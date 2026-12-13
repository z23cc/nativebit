import assert from "node:assert/strict";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import { chromium, webkit } from "playwright";

const url = process.argv[2];
assert(url, "usage: node bench/web/verify_explorer.mjs <url>");
const screenshots = process.env.EXPLORER_SCREENSHOTS;
const wide = { width: 1060, height: 720 };
const narrow = { width: 390, height: 600 };
const deviceScaleFactor = 2;
const longLine = "zeta needle 完整行 🚀 " + "segment / ".repeat(60) + "end-of-record";
const otherMatch = "alpha needle 搜索结果";
const droppedLine = "drop-only payload 读取成功 🧪";

async function canvasPoint(page, target, fraction = 0.5) {
  const box = await target.boundingBox();
  assert(box?.width > 0 && box.height > 0, `missing canvas hit target for ${target}`);
  const point = { x: box.x + box.width * fraction, y: box.y + box.height / 2 };
  const onCanvas = await page.evaluate(({ x, y }) =>
    document.elementFromPoint(x, y) === document.querySelector("#app"), point);
  assert(onCanvas, `pointer must hit the canvas for ${target}`);
  return point;
}

async function canvasBrightness(canvas) {
  return canvas.evaluate(node => {
    const { width, height } = node;
    const { data } = node.getContext("2d").getImageData(0, 0, width, height);
    let total = 0;
    let samples = 0;
    for (let y = 8; y < height; y += 16) {
      for (let x = 8; x < width; x += 16) {
        const offset = (y * width + x) * 4;
        if (data[offset + 3] !== 255) throw new Error("Explorer canvas is not opaque");
        total += data[offset] + data[offset + 1] + data[offset + 2];
        samples++;
      }
    }
    return total / (3 * samples);
  });
}

async function dropFile(target, path) {
  // The event is synthetic. The browser still reads a File containing the fixture's bytes.
  await target.evaluate((node, { name, bytes }) => {
    const dataTransfer = new DataTransfer();
    const file = new File([Uint8Array.from(bytes)], name, { type: "text/plain" });
    dataTransfer.items.add(file);
    const dispatch = type => node.dispatchEvent(new DragEvent(type, {
      dataTransfer, bubbles: true, cancelable: true,
    }));
    if (dispatch("dragover") || !node.closest("main").classList.contains("dropping")) {
      throw new Error("Explorer did not accept the file drag");
    }
    if (dispatch("drop") || node.closest("main").classList.contains("dropping")) {
      throw new Error("Explorer did not handle the file drop");
    }
  }, { name: basename(path), bytes: [...await readFile(path)] });
}

async function verify(page, engine, pickerPaths, droppedPath) {
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.addInitScript(() => {
    const clipboard = { writes: [] };
    Object.defineProperty(navigator, "clipboard", {
      value: Object.freeze({
        writeText(text) {
          clipboard.writes.push(text);
          return new Promise(resolve => { clipboard.finish = resolve; });
        },
      }),
    });
    window.__explorerClipboard = clipboard;
  });

  assert((await page.goto(url))?.ok(), "Explorer page did not load");
  await page.waitForFunction(() =>
    window.__nbWebHost?.acceptedFrames > 0 || !document.querySelector("#failure")?.hidden);
  assert.equal(await page.locator("#failure").textContent(), "");

  const canvas = page.locator("#app");
  const mirror = page.locator("#mirror");
  const button = name => mirror.getByRole("button", { name, exact: true });
  const tab = name => mirror.getByRole("tab", { name, exact: true });
  const group = name => mirror.getByRole("group", { name, exact: true });
  const field = mirror.getByRole("textbox", { name: "Search files", exact: true });
  const tree = mirror.getByRole("listbox", { name: "Files", exact: true });
  const treeItem = name => tree.getByRole("option", { name, exact: true });
  const rows = mirror.locator('[role="listbox"] [role="option"][aria-posinset]');
  const rowAt = (position, label) =>
    rows.and(mirror.getByRole("option", { name: label }))
      .and(mirror.locator(`[aria-posinset="${position}"]`));
  const attached = target => target.waitFor({ state: "attached" }).catch(async error => {
    console.error(engine, "Mounted rows", await rows.evaluateAll(ns => ns.map(n => [n.getAttribute("aria-posinset"),n.getAttribute("aria-label")?.slice(0,55)]).slice(0,5)));
    throw error;
  });
  const detached = target => target.waitFor({ state: "detached" });
  const waitText = value => attached(mirror.getByText(value, { exact: true }));
  const settled = () => page.waitForFunction(() => window.__nbWebHost && !window.__nbWebHost.pendingFrame);
  const click = async (target, fraction) => {
    const { x, y } = await canvasPoint(page, target, fraction);
    await page.mouse.click(x, y);
    await settled();
  };
  const shot = async (name, viewport = wide) => {
    if (!screenshots) return;
    await settled();
    await page.screenshot({
      path: join(screenshots, `${engine}-${viewport.width}x${viewport.height}-${name}.png`),
    });
  };
  const checkSelectedTab = async name => {
    await attached(tab(name).and(mirror.locator('[aria-selected="true"]')));
  };
  const checkCanvasSize = async viewport => {
    await page.waitForFunction(({ width, height, scale }) => {
      const node = document.querySelector("#app");
      const box = node.getBoundingClientRect();
      // The external template reserves space above the canvas for its file picker.
      return innerWidth === width && innerHeight === height && devicePixelRatio === scale &&
        box.width === width && box.bottom === height &&
        node.width === Math.round(box.width * scale) &&
        node.height === Math.round(box.height * scale);
    }, { ...viewport, scale: deviceScaleFactor });
  };
  const resize = async viewport => {
    const before = await page.evaluate(() => window.__nbWebHost.acceptedFrames);
    await page.setViewportSize(viewport);
    await checkCanvasSize(viewport);
    await page.waitForFunction(frames => window.__nbWebHost.acceptedFrames > frames, before);
    await settled();
  };

  await checkCanvasSize(wide);
  await checkSelectedTab("File");
  for (const name of ["Workspace", "session.log", "build.log", "notes.txt"]) {
    await attached(treeItem(name));
  }
  await waitText("100000 lines");
  await attached(button("Line"));
  await attached(button("Text"));
  await detached(button("Next file"));
  await shot("initial");

  const runSampleSearch = (cancelAfter = null) => button("Search").evaluate(async (start, cancelAfter) => {
    const mirror = start.closest("#mirror");
    const host = window.__nbWebHost;
    const before = host.rafCount;
    const deadline = performance.now() + 10000;
    start.click();
    // Observe and press Cancel in the same rAF callback, without a Playwright round trip.
    while (performance.now() < deadline) {
      await new Promise(resolve => requestAnimationFrame(resolve));
      const frames = host.rafCount - before;
      const cancel = mirror.querySelector('[role="button"][aria-label="Cancel search"]');
      if (!cancel) {
        if (cancelAfter !== null) throw new Error(`Cancel search disappeared after ${frames} frames`);
        return frames;
      }
      if (!mirror.querySelector('[aria-label^="Searching"]')) {
        throw new Error("Explorer did not show the Searching status");
      }
      if (!mirror.querySelector('[role="tab"][aria-label="File"][aria-selected="true"]')) {
        throw new Error("Explorer left File while search was in progress");
      }
      if (cancelAfter !== null && frames >= cancelAfter) {
        cancel.click();
        return frames;
      }
      if (!host.pendingFrame) throw new Error("Explorer stopped scheduling frames during search");
    }
    throw new Error("Explorer sample search did not finish within 10 seconds");
  }, cancelAfter);

  await click(field);
  await page.keyboard.insertText("retry scheduled");
  await settled();
  await runSampleSearch(12);
  await waitText("Search cancelled");
  await settled();
  await checkSelectedTab("File");
  await waitText("100000 lines");
  await detached(button("Cancel search"));

  const searchFrames = await runSampleSearch();
  assert(searchFrames >= 25, `Explorer scanned the sample in ${searchFrames} frames, expected at least 25`);
  await checkSelectedTab("Matches");
  await waitText("16666 matches");
  await attached(rowAt(1, /session\.log · 5 · ERROR\s+Sync timed out · retry scheduled/u));
  await click(button("Clear"));
  await checkSelectedTab("File");
  await waitText("100000 lines");
  assert.equal(await field.textContent(), "");

  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"),
    page.getByRole("button", { name: "Open files", exact: true }).click(),
  ]);
  assert(chooser.isMultiple(), "Explorer picker must accept multiple files");
  await chooser.setFiles(pickerPaths);
  await attached(treeItem("zeta.log"));
  await attached(treeItem("alpha.txt"));
  await detached(treeItem("session.log"));
  await waitText("2 lines");
  const longRow = /zeta\.log · 2 · zeta needle 完整行 🚀/u;
  const alphaRow = /alpha\.txt · 1 · alpha needle 搜索结果/u;
  await attached(rowAt(1, /zeta\.log · 1 · picker-only control/u));
  await attached(rowAt(2, longRow));

  await click(field);
  await page.keyboard.insertText("needle");
  await settled();
  assert.equal(await field.textContent(), "needle");
  await click(button("Search"));
  await checkSelectedTab("Matches");
  await waitText("2 matches");
  await attached(rowAt(1, longRow));
  await attached(rowAt(2, alphaRow));
  assert.equal(await rowAt(1, longRow).getAttribute("aria-setsize"), "2",
    "search must exclude the control line");

  await click(button("File"));
  await attached(button("File, sorted ascending"));
  await attached(rowAt(1, alphaRow));
  await attached(rowAt(2, longRow));
  await click(button("File, sorted ascending"));
  await attached(button("File, sorted descending"));
  await attached(rowAt(1, longRow));
  await attached(rowAt(2, alphaRow));
  await click(rowAt(2, alphaRow));
  await waitText("alpha.txt · Line 1");
  const sourceRow = rowAt(1, longRow);
  await click(sourceRow);
  await waitText("zeta.log · Line 2");
  assert(!(await sourceRow.getAttribute("aria-label")).includes("end-of-record"),
    "the clipboard fixture must extend beyond the mirrored row label");
  await shot("matches");

  await click(button("Copy line"));
  await waitText("Copying…");
  await page.waitForFunction(() => window.__explorerClipboard.writes.length > 0);
  const writes = () => page.evaluate(() => window.__explorerClipboard.writes);
  assert.deepEqual(await writes(), [longLine], "clipboard must receive the full UTF-8 source line");
  await page.evaluate(() => window.__explorerClipboard.finish());
  await waitText("Copied");
  await settled();
  assert.deepEqual(await writes(), [longLine], "copy was replayed after acknowledgement");

  const divider = group("Resize sidebar, 232 pt");
  const start = await canvasPoint(page, divider);
  await page.mouse.move(start.x, start.y);
  await page.mouse.down();
  await page.mouse.move(start.x + 56, start.y, { steps: 6 });
  await page.mouse.up();
  const movedDivider = group("Resize sidebar, 288 pt");
  await attached(movedDivider);
  assert(Math.abs((await canvasPoint(page, movedDivider)).x - start.x - 56) <= 1,
    "split handle did not move with the drag");

  await click(tab("Settings"));
  await checkSelectedTab("Settings");
  const darkMode = mirror.getByRole("switch", { name: "Dark mode", exact: true });
  await attached(darkMode.and(mirror.locator('[aria-checked="false"]')));
  const light = await canvasBrightness(canvas);
  await click(darkMode);
  await attached(darkMode.and(mirror.locator('[aria-checked="true"]')));
  assert((await canvasBrightness(canvas)) < light, "theme switch did not darken the canvas");
  await attached(group("Text size, 14"));
  await click(group("Text size, 14"), 0.95);
  await attached(group("Text size, 18"));
  await waitText("Text size · 18 pt");
  await shot("settings");

  await resize(narrow);
  await checkSelectedTab("Settings");
  await attached(darkMode.and(mirror.locator('[aria-checked="true"]')));
  await attached(group("Text size, 18"));
  await detached(tree);
  await detached(movedDivider);
  await click(button("Clear"));
  await checkSelectedTab("File");
  await waitText("zeta.log");
  assert.equal(await field.textContent(), "");
  await click(button("Next file"));
  await waitText("alpha.txt");
  await attached(rowAt(1, alphaRow));
  await shot("compact", narrow);

  await resize(wide);
  await attached(movedDivider);
  await attached(treeItem("alpha.txt").and(mirror.locator('[aria-selected="true"]')));
  await attached(rowAt(1, alphaRow));
  await detached(button("Next file"));

  await dropFile(canvas, droppedPath);
  await checkSelectedTab("File");
  await attached(treeItem("drop.txt"));
  await detached(treeItem("zeta.log"));
  await detached(treeItem("alpha.txt"));
  const droppedRow = rowAt(1, /drop\.txt · 1 · drop-only payload 读取成功 🧪/u);
  await attached(droppedRow);
  assert.equal(await droppedRow.getAttribute("aria-setsize"), "1");
  assert.deepEqual(errors, []);
  await shot("dropped");

  // Hold one actual picker read open until the user cancels it.
  await page.evaluate(() => {
    const read = FileReader.prototype.readAsArrayBuffer;
    FileReader.prototype.readAsArrayBuffer = function (file) {
      FileReader.prototype.readAsArrayBuffer = read;
      this.abort = () => {
        window.__explorerAborted = file.name;
        this.onabort();
      };
    };
  });
  await page.locator("#files").setInputFiles(pickerPaths);
  const cancel = page.getByRole("button", { name: "Cancel import" });
  await cancel.click();
  await cancel.waitFor({ state: "hidden" });
  await waitText("Import cancelled.");
  assert.equal(await page.evaluate(() => window.__explorerAborted), "zeta.log");
  await attached(droppedRow);

  const copyPoint = await canvasPoint(page, button("Copy line"));
  const replacement = { name: "replacement.txt", content: "replacement-only payload" };
  const nextFrameWrites = await page.evaluate(async ({ point, replacement }) => {
    const canvas = document.querySelector("#app");
    const { exports: wasm } = window.__nbWebHost;
    const pointer = {
      clientX: point.x, clientY: point.y, pointerId: 100,
      pointerType: "mouse", isPrimary: true, button: 0, bubbles: true, cancelable: true,
    };
    canvas.dispatchEvent(new PointerEvent("pointerdown", { ...pointer, buttons: 1 }));
    canvas.dispatchEvent(new PointerEvent("pointerup", { ...pointer, buttons: 0 }));
    // Deliver the next import after the picker, drop and cancellation, before rAF.
    const ticket = 4;
    if (wasm.nb_explorer_begin_import(ticket, 1) !== 1 ||
        wasm.nb_explorer_import_file(ticket, replacement.name, replacement.content) !== 1) {
      throw new Error("Explorer did not accept the replacement import");
    }
    await new Promise(resolve => requestAnimationFrame(resolve));
    return window.__explorerClipboard.writes.slice();
  }, { point: copyPoint, replacement });
  assert.deepEqual(nextFrameWrites, [longLine, droppedLine],
    "copy queued before import must write the old row on the next frame");
  await attached(treeItem(replacement.name));
  await detached(treeItem("drop.txt"));
  await attached(rowAt(1, /replacement\.txt · 1 · replacement-only payload/u));
  await page.evaluate(() => window.__explorerClipboard.finish());
  await settled();
  assert.deepEqual(await writes(), [longLine, droppedLine]);
  assert.deepEqual(errors, []);
  console.log("WEB_EXPLORER_PASS", engine, "1060x720 → 390x600 → 1060x720", `DPR ${deviceScaleFactor}`);
}

if (screenshots) await mkdir(screenshots, { recursive: true });
const fixtures = await mkdtemp(join(tmpdir(), "nativebit-explorer-"));
try {
  const pickerPaths = [join(fixtures, "zeta.log"), join(fixtures, "alpha.txt")];
  const droppedPath = join(fixtures, "drop.txt");
  await Promise.all([
    writeFile(pickerPaths[0], `picker-only control\r\n${longLine}`),
    writeFile(pickerPaths[1], otherMatch),
    writeFile(droppedPath, droppedLine),
  ]);

  for (const engine of [chromium, webkit]) {
    const browser = await engine.launch();
    try {
      const page = await browser.newPage({ viewport: wide, deviceScaleFactor });
      page.setDefaultTimeout(12000);
      await verify(page, engine.name(), pickerPaths, droppedPath);
    } catch (error) {
      console.error("WEB_EXPLORER_FAIL", engine.name());
      throw error;
    } finally {
      await browser.close();
    }
  }
} finally {
  await rm(fixtures, { recursive: true, force: true });
}
