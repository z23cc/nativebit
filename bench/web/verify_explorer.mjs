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
const batchLineCount = 120000;
const batchFiles = [
  { name: "batch-a.log", first: "batch-A0", body: "batch-A1" },
  { name: "batch-b.log", first: "batch-B0", body: "batch-B1" },
];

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

async function verify(page, engine, pickerPaths, droppedPath, batchPaths, invalidPath) {
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  const isImportWorker = worker => new URL(worker.url(), url).pathname.endsWith("/files-worker.mjs");
  const importWorkers = new Map();
  page.on("worker", worker => {
    if (!isImportWorker(worker)) return;
    importWorkers.set(worker, false);
    worker.once("close", () => importWorkers.set(worker, true));
  });
  const withImportWorker = async start => {
    const [worker] = await Promise.all([page.waitForEvent("worker", isImportWorker), start()]);
    return worker;
  };
  const released = async worker => {
    if (!importWorkers.get(worker)) await worker.waitForEvent("close");
    assert(!page.workers().includes(worker), "Explorer must release its import worker");
  };
  const importState = () => page.evaluate(() => window.__explorerImports);
  await page.addInitScript(names => {
    if (window !== window.top) return;
    const reads = {}, workerTypes = [];
    window.__explorerImports = { reads, workerTypes };
    // Count reads of the picked/dropped fixtures in the page, excluding other resources.
    const watchRead = (prototype, method, usesReceiver = false) => {
      const read = prototype[method];
      if (typeof read !== "function") return;
      prototype[method] = function (...args) {
        const file = usesReceiver ? this : args[0];
        if (file instanceof File && names.includes(file.name)) {
          reads[file.name] = (reads[file.name] ?? 0) + 1;
        }
        return read.apply(this, args);
      };
    };
    for (const method of ["readAsArrayBuffer", "readAsText", "readAsDataURL", "readAsBinaryString"]) {
      watchRead(FileReader.prototype, method);
    }
    for (const method of ["arrayBuffer", "bytes", "text", "stream"]) {
      watchRead(Blob.prototype, method, true);
    }

    const workerMode = new URL(location.href).searchParams.get("explorer-worker");
    if (workerMode === "missing") {
      window.Worker = undefined;
    } else {
      window.Worker = new Proxy(window.Worker, {
        construct(Worker, args, newTarget) {
          if (new URL(args[0], location.href).pathname.endsWith("/files-worker.mjs")) {
            workerTypes.push(args[1]?.type);
            if (workerMode === "throwing" || window.__explorerRejectWorker) {
              throw new Error("Explorer test worker construction failure");
            }
          }
          return Reflect.construct(Worker, args, newTarget);
        },
      });
    }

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
  }, [...pickerPaths, droppedPath, ...batchPaths, invalidPath].map(path => basename(path)));

  assert((await page.goto(url))?.ok(), "Explorer page did not load");
  await page.waitForFunction(() =>
    window.__nbWebHost?.acceptedFrames > 0 || !document.querySelector("#failure")?.hidden);
  assert.equal(await page.locator("#failure").textContent(), "");

  const canvas = page.locator("#app");
  const mirror = page.locator("#mirror");
  const button = name => mirror.getByRole("button", { name, exact: true });
  const tab = name => mirror.getByRole("tab", { name, exact: true });
  const group = name => mirror.getByRole("group", { name, exact: true });
  const slider = (name, value) => mirror.getByRole("slider", { name, exact: true })
    .and(mirror.locator('[aria-valuetext="' + value + '"]'));
  const field = mirror.getByRole("textbox", { name: "Search files", exact: true });
  const tree = mirror.getByRole("tree", { name: "Files", exact: true });
  const treeItem = name => tree.getByRole("treeitem", { name, exact: true });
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
  const openPicker = async paths => {
    const [chooser] = await Promise.all([
      page.waitForEvent("filechooser"),
      page.getByRole("button", { name: "Open files", exact: true }).click(),
    ]);
    assert(chooser.isMultiple(), "Explorer picker must accept multiple files");
    await chooser.setFiles(paths);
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
  const firstSampleRow = rowAt(1, /session\.log · 1 · INFO\s+Connected to the local workspace/u);
  await attached(firstSampleRow);
  await detached(button("Next file"));
  await shot("initial");

  const lineHandle = group("Resize Line, 74 pt");
  const textX = async () => (await button("Text").boundingBox()).x;
  const initialTextX = await textX();
  // A sort would rename a header or, while it runs, offer Cancel sort.
  const checkUnsorted = async () => {
    await settled();
    await attached(button("Line"));
    await attached(button("Text"));
    await detached(button("Cancel sort"));
    await attached(firstSampleRow);
  };
  const lineEdge = await canvasPoint(page, lineHandle);
  await page.mouse.move(lineEdge.x, lineEdge.y);
  await page.mouse.down();
  await page.mouse.move(lineEdge.x + 40, lineEdge.y, { steps: 4 });
  await page.mouse.up();
  await attached(group("Resize Line, 114 pt"));
  await checkUnsorted();
  assert(Math.abs(await textX() - initialTextX - 40) <= 1,
    "the Text header did not move with the Line column");
  await page.keyboard.press("Home");
  await attached(lineHandle);
  await checkUnsorted();
  assert(Math.abs(await textX() - initialTextX) <= 1,
    "Home did not restore the Line column width");

  const copyItem = mirror.getByRole("menuitem", { name: "Copy line", exact: true });
  await click(firstSampleRow);
  await detached(copyItem);
  await page.keyboard.press("Shift+F10");
  await attached(copyItem);
  await settled();
  await page.keyboard.press("Escape");
  await detached(copyItem);
  await settled();

  await click(lineHandle);
  await page.keyboard.press("ArrowRight");
  await attached(group("Resize Line, 82 pt"));
  const firstPoint = await canvasPoint(page, firstSampleRow);
  await page.mouse.click(firstPoint.x, firstPoint.y, { button: "right" });
  const resetWidths = mirror.getByRole("menuitem", { name: "Reset column widths", exact: true });
  await attached(resetWidths);
  await click(resetWidths);
  await detached(resetWidths);
  await attached(lineHandle);
  await checkUnsorted();

  const runSampleJob = (start, kind, cancel = false) => start.evaluate(async (start, { kind, cancel }) => {
    const mirror = start.closest("#mirror");
    const host = window.__nbWebHost;
    const firstRow = '[role="option"][aria-posinset="1"][aria-setsize="100000"]';
    const committedFirst = mirror.querySelector(firstRow)?.getAttribute("aria-label");
    if (!committedFirst) throw new Error(`Explorer had no committed File table before ${kind}`);
    const activeLabel = kind === "search" ? "Searching" : "Sorting";
    const cancelSelector = `[role="button"][aria-label="Cancel ${kind}"][aria-disabled="false"]`;
    const deadline = performance.now() + 10000;
    let seen = false;
    let lastPercent = -1;
    start.click();
    // Press Cancel in the first frame that offers it, within this browser evaluation.
    while (performance.now() < deadline) {
      await new Promise(resolve => requestAnimationFrame(resolve));
      const cancelButton = mirror.querySelector(cancelSelector);
      if (!cancelButton) {
        if (!seen && host.pendingFrame) continue;
        if (!seen) throw new Error(`Explorer never showed Cancel ${kind}`);
        return;
      }
      seen = true;
      if (!mirror.querySelector(`[aria-label^="${activeLabel}"]`)) {
        throw new Error(`Explorer did not show the ${activeLabel} status`);
      }
      if (kind === "search") {
        const progress = mirror.querySelector('[role="progressbar"][aria-label="Searching"]')?.getAttribute("aria-valuetext");
        const match = /^(\d+)%$/.exec(progress ?? "");
        const percent = match ? Number(match[1]) : -1;
        if (percent < 0 || percent > 100 || percent < lastPercent) {
          throw new Error(`Invalid search progress: ${progress}`);
        }
        lastPercent = percent;
      }
      if (!mirror.querySelector('[role="tab"][aria-label="File"][aria-selected="true"]') ||
          mirror.querySelector(firstRow)?.getAttribute("aria-label") !== committedFirst) {
        throw new Error(`Explorer replaced the committed File table during ${kind}`);
      }
      if (!host.pendingFrame) throw new Error(`Explorer stopped scheduling frames during ${kind}`);
      if (cancel) {
        cancelButton.click();
        return;
      }
    }
    throw new Error(`Explorer sample ${kind} did not finish within 10 seconds`);
  }, { kind, cancel });

  await click(field);
  await page.keyboard.insertText("retry scheduled");
  await settled();
  await runSampleJob(button("Search"), "search", true);
  await waitText("Search cancelled");
  await settled();
  await checkSelectedTab("File");
  await waitText("100000 lines");
  await attached(firstSampleRow);
  await detached(button("Cancel search"));

  await runSampleJob(button("Search"), "search");
  await checkSelectedTab("Matches");
  await waitText("16666 matches");
  const firstMatch = /session\.log · 5 · ERROR\s+Sync timed out · retry scheduled/u;
  const secondMatch = /session\.log · 11 · ERROR\s+Sync timed out · retry scheduled/u;
  await attached(rowAt(1, firstMatch));
  await attached(rowAt(2, secondMatch));
  assert.equal(await rowAt(1, firstMatch).getAttribute("aria-setsize"), "16666");
  await click(button("Clear"));
  await checkSelectedTab("File");
  await waitText("100000 lines");
  assert.equal(await field.textContent(), "");

  // Sorting reveals the selected row, so select the first ascending result before sorting.
  await click(rowAt(5, firstMatch));
  await runSampleJob(button("Text"), "sort", true);
  await waitText("Sort cancelled");
  await settled();
  await checkSelectedTab("File");
  await waitText("100000 lines");
  await attached(firstSampleRow);
  await attached(button("Text"));
  await detached(button("Cancel sort"));

  await runSampleJob(button("Text"), "sort");
  await checkSelectedTab("File");
  await attached(button("Text, sorted ascending"));
  await attached(rowAt(1, firstMatch));
  await attached(rowAt(2, secondMatch));
  assert.equal(await rowAt(1, firstMatch).getAttribute("aria-setsize"), "100000");
  await detached(button("Cancel sort"));
  await settled();

  await openPicker(pickerPaths);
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

  const divider = slider("Resize sidebar", "232 pt");
  const sidebarNodes = await Promise.all([tree, treeItem("alpha.txt")].map(async target => {
    const id = await target.getAttribute("data-nb-id");
    const box = await target.boundingBox();
    assert(id && box?.width > 0, `missing sidebar node or width for ${target}`);
    return { target, id, width: box.width };
  }));
  const start = await canvasPoint(page, divider);
  await page.mouse.move(start.x, start.y);
  await page.mouse.down();
  await page.mouse.move(start.x + 56, start.y, { steps: 6 });
  await page.mouse.up();
  const movedDivider = slider("Resize sidebar", "288 pt");
  await attached(movedDivider);
  assert(Math.abs((await canvasPoint(page, movedDivider)).x - start.x - 56) <= 1,
    "split handle did not move with the drag");
  for (const { target, id, width } of sidebarNodes) {
    assert.equal(await target.getAttribute("data-nb-id"), id, `${target} remounted during resize`);
    const box = await target.boundingBox();
    assert(box && Math.abs(box.width - width - 56) <= 1,
      `${target} should widen by 56 CSS pixels, got ${width} → ${box?.width}`);
  }

  await click(tab("Settings"));
  await checkSelectedTab("Settings");
  const darkMode = mirror.getByRole("switch", { name: "Dark mode", exact: true });
  await attached(darkMode.and(mirror.locator('[aria-checked="false"]')));
  const light = await canvasBrightness(canvas);
  await click(darkMode);
  await attached(darkMode.and(mirror.locator('[aria-checked="true"]')));
  assert((await canvasBrightness(canvas)) < light, "theme switch did not darken the canvas");
  await attached(slider("Text size", "14"));
  await click(slider("Text size", "14"), 0.95);
  await attached(slider("Text size", "18"));
  await waitText("Text size · 18 pt");
  await shot("settings");

  await resize(narrow);
  await checkSelectedTab("Settings");
  await attached(darkMode.and(mirror.locator('[aria-checked="true"]')));
  await attached(slider("Text size", "18"));
  await detached(tree);
  await detached(movedDivider);
  await click(button("Clear"));
  await checkSelectedTab("File");
  await attached(mirror.getByRole("heading", { name: "zeta.log", level: 1, exact: true }));
  assert.equal(await field.textContent(), "");
  await click(button("Next file"));
  await attached(mirror.getByRole("heading", { name: "alpha.txt", level: 1, exact: true }));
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

  // Exercise the fallback reader's abort while retaining ticket 3 for this cancellation.
  await page.evaluate(() => {
    window.__explorerRejectWorker = true;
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
  const pickerCancel = page.locator("#cancel-import");
  await pickerCancel.click();
  await pickerCancel.waitFor({ state: "hidden" });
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

  // The direct Wasm import used ticket 4. Reload to start the picker and app at the same ticket.
  assert((await page.reload())?.ok(), "Explorer page did not reload for the large import");
  await checkSelectedTab("File");
  await attached(firstSampleRow);
  await settled();

  const appCancel = button("Cancel import");
  await mirror.evaluate(node => {
    // Observe the first cancellable snapshot even if the picker call is still returning.
    const observer = new MutationObserver(() => {
      const cancel = node.querySelector('[role="button"][aria-label="Cancel import"][aria-disabled="false"]');
      if (!cancel) return;
      observer.disconnect();
      const opening = Boolean(node.querySelector('[aria-label^="Opening files"]'));
      const readsFinished = document.querySelector("#cancel-import").hidden;
      cancel.click();
      window.__explorerBatchCancel = { opening, readsFinished };
    });
    observer.observe(node, { subtree: true, childList: true, attributes: true });
  });
  const clickCancelWorker = await withImportWorker(() => openPicker(batchPaths));
  const phase = await page.waitForFunction(() => window.__explorerBatchCancel);
  assert.deepEqual(await phase.jsonValue(), { opening: true, readsFinished: true },
    "Explorer must offer app cancellation during splitting after picker reads finish");
  await waitText("Import cancelled.");
  await detached(appCancel);
  await settled();
  await checkSelectedTab("File");
  await waitText("100000 lines");
  for (const name of ["session.log", "build.log", "notes.txt"]) await attached(treeItem(name));
  await attached(firstSampleRow);
  for (const { name } of batchFiles) await detached(treeItem(name));
  await released(clickCancelWorker);

  await mirror.evaluate(node => {
    const observer = new MutationObserver(() => {
      const cancel = node.querySelector('[role="button"][aria-label="Cancel import"][aria-disabled="false"]');
      if (!cancel) return;
      observer.disconnect();
      const opening = Boolean(node.querySelector('[aria-label^="Opening files"]'));
      const readsFinished = document.querySelector("#cancel-import").hidden;
      const target = document.activeElement;
      const escape = { key: "Escape", code: "Escape", bubbles: true, cancelable: true };
      target?.dispatchEvent(new KeyboardEvent("keydown", escape));
      target?.dispatchEvent(new KeyboardEvent("keyup", escape));
      window.__explorerBatchEscape = { opening, readsFinished, focused: target?.id };
    });
    observer.observe(node, { subtree: true, childList: true, attributes: true });
  });
  const openWithEnter = async () => {
    const openFiles = page.getByRole("button", { name: "Open files", exact: true });
    await openFiles.focus();
    assert(await openFiles.evaluate(node => node === document.activeElement),
      "Open files must have focus before Enter");
    await page.keyboard.press("Enter");
  };
  // Playwright enables interception asynchronously. Subscribe before the focus round trips.
  const [keyboardChooser] = await Promise.all([
    page.waitForEvent("filechooser"),
    openWithEnter(),
  ]);
  assert(keyboardChooser.isMultiple(), "Explorer picker must accept multiple files");
  const escapeCancelWorker = await withImportWorker(() => keyboardChooser.setFiles(batchPaths));
  const escapePhase = await page.waitForFunction(() => window.__explorerBatchEscape);
  assert.deepEqual(await escapePhase.jsonValue(), { opening: true, readsFinished: true, focused: "app" },
    "Explorer must restore canvas focus for Escape during splitting");
  await waitText("Import cancelled.");
  await detached(appCancel);
  await settled();
  await checkSelectedTab("File");
  await waitText("100000 lines");
  for (const name of ["session.log", "build.log", "notes.txt"]) await attached(treeItem(name));
  await attached(firstSampleRow);
  for (const { name } of batchFiles) await detached(treeItem(name));
  await released(escapeCancelWorker);

  const batchWorker = await withImportWorker(() => openPicker(batchPaths));
  await checkSelectedTab("File");
  for (const { name } of batchFiles) await attached(treeItem(name));
  await detached(treeItem("session.log"));
  await detached(appCancel);
  await detached(mirror.locator('[aria-label^="Opening files"]'));
  await pickerCancel.waitFor({ state: "hidden" });
  await settled();
  const checkBatchFile = async ({ name, first, body }) => {
    await attached(treeItem(name).and(mirror.locator('[aria-selected="true"]')));
    await waitText(`${batchLineCount} lines`);
    const firstRow = rowAt(1, `${name} · 1 · ${first}`);
    await attached(firstRow);
    await attached(rowAt(2, `${name} · 2 · ${body}`));
    assert.equal(await firstRow.getAttribute("aria-setsize"), String(batchLineCount));
  };
  await checkBatchFile(batchFiles[0]);
  await click(treeItem(batchFiles[1].name));
  await checkBatchFile(batchFiles[1]);
  await released(batchWorker);
  assert.deepEqual(await importState(), { reads: {}, workerTypes: ["module", "module", "module"] },
    "large imports must use a fresh module worker and leave file reads off the page");

  const invalidWorker = await withImportWorker(() => openPicker([pickerPaths[0], invalidPath]));
  await waitText('"invalid-utf8.txt" is not valid UTF-8 text.');
  await pickerCancel.waitFor({ state: "hidden" });
  await checkSelectedTab("File");
  await checkBatchFile(batchFiles[1]);
  await attached(treeItem(batchFiles[0].name));
  await detached(treeItem("zeta.log"));
  await detached(treeItem("invalid-utf8.txt"));
  await released(invalidWorker);
  assert.deepEqual(await importState(), {
    reads: {}, workerTypes: ["module", "module", "module", "module"],
  }, "the invalid UTF-8 batch must also be read by its worker");

  const workerCount = importWorkers.size;
  for (const mode of ["missing", "throwing"]) {
    const fallbackUrl = new URL(url);
    fallbackUrl.searchParams.set("explorer-worker", mode);
    assert((await page.goto(fallbackUrl.href))?.ok(), `Explorer fallback did not load (${mode})`);
    await attached(firstSampleRow);
    await openPicker(pickerPaths);
    await attached(treeItem("zeta.log"));
    await attached(treeItem("alpha.txt"));
    await detached(treeItem("session.log"));
    await attached(rowAt(2, longRow));
    await pickerCancel.waitFor({ state: "hidden" });
    assert.deepEqual(await importState(), {
      reads: { "zeta.log": 1, "alpha.txt": 1 },
      workerTypes: mode === "throwing" ? ["module"] : [],
    }, `Explorer must read both files on the page when Worker is ${mode}`);
    assert.equal(importWorkers.size, workerCount);
  }

  assert.deepEqual(errors, []);
  console.log("WEB_EXPLORER_PASS", engine, "1060x720 → 390x600 → 1060x720", `DPR ${deviceScaleFactor}`);
}

if (screenshots) await mkdir(screenshots, { recursive: true });
const fixtures = await mkdtemp(join(tmpdir(), "nativebit-explorer-"));
try {
  const pickerPaths = [join(fixtures, "zeta.log"), join(fixtures, "alpha.txt")];
  const droppedPath = join(fixtures, "drop.txt");
  const batchPaths = batchFiles.map(({ name }) => join(fixtures, name));
  const invalidPath = join(fixtures, "invalid-utf8.txt");
  await Promise.all([
    writeFile(pickerPaths[0], `picker-only control\r\n${longLine}`),
    writeFile(pickerPaths[1], otherMatch),
    writeFile(droppedPath, droppedLine),
    writeFile(invalidPath, Uint8Array.of(0xc3, 0x28)),
    ...batchFiles.map(({ first, body }, index) =>
      writeFile(batchPaths[index], first + `\n${body}`.repeat(batchLineCount - 1))),
  ]);

  for (const engine of [chromium, webkit]) {
    const browser = await engine.launch();
    try {
      const page = await browser.newPage({ viewport: wide, deviceScaleFactor });
      page.setDefaultTimeout(12000);
      await verify(page, engine.name(), pickerPaths, droppedPath, batchPaths, invalidPath);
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
