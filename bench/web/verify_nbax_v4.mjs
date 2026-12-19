import assert from "node:assert/strict";
import { chromium, webkit } from "playwright";

// The Elm Web host's NBAX v3 and v4 opt-in contract, formerly checked on the Elm Gallery.
const url = process.argv[2];
assert(url, "usage: node bench/web/verify_nbax_v4.mjs <url> [--expect-rejection | --expect-v4-rejection]");
const mode = process.argv[3];

const versions = page => page.evaluate(() => Array.from({ length: 6 }, (_, index) =>
  window.__nbWebHost.exports.nb_wb_protocol_version(index)));

async function settle(page) {
  await page.waitForFunction(() => window.__nbWebHost?.pendingFrame === false);
}

async function pointerClick(page, target) {
  const box = await target.boundingBox();
  assert(box?.width > 0 && box.height > 0, `missing canvas hit target ${target}`);
  const point = { x: box.x + box.width / 2, y: box.y + box.height / 2 };
  const onCanvas = await page.evaluate(({ x, y }) =>
    document.elementFromPoint(x, y) === document.querySelector("#app"), point);
  assert(onCanvas, "pointer must hit the canvas");
  await page.mouse.click(point.x, point.y);
}

async function assertTorndown(page) {
  assert.equal(await page.evaluate(() => Object.hasOwn(window, "__nbWebHost")), false);
  assert.equal(await page.locator("#mirror").evaluate(node => node.childNodes.length), 0);
}

// nbax_v2 opt-in: the first frame already has v3 tab roles, so startup fails.
async function verifyRejection(page) {
  const failure = page.locator("#failure");
  await failure.waitFor({ state: "visible" });
  assert.equal(await failure.textContent(),
    "NativeBit failed to start. NBAX v3 roles used without nbax_v3 opt-in");
  await assertTorndown(page);
}

// nbax_v3 opt-in: tabs publish, and opening the modal dialog fails the session.
async function verifyV4Rejection(page, mirror) {
  await page.waitForFunction(() => window.__nbWebHost?.acceptedFrames > 0);
  assert.equal(await page.evaluate(() => window.__nbWebHost.exports.nb_wb_protocol_version(4)), 3);
  await mirror.getByRole("tab", { name: "Basics", exact: true }).waitFor({ state: "attached" });
  await pointerClick(page, mirror.getByRole("tab", { name: "Layers", exact: true }));
  await settle(page);
  assert.equal(await mirror.getByRole("tab", { name: "Layers", exact: true })
    .getAttribute("aria-selected"), "true");
  const review = mirror.getByRole("button", { name: "Review changes", exact: true });
  const [error] = await Promise.all([page.waitForEvent("pageerror"), pointerClick(page, review)]);
  assert.equal(error.message, "NBAX v4 roles used without nbax_v4 opt-in");
  await assertTorndown(page);
}

// nbax_v4 opt-in: the modal publishes, and an init without the v4 shell capabilities is
// refused while the running session keeps its state.
async function verifyAccepted(page, mirror) {
  await page.waitForFunction(() => window.__nbWebHost?.acceptedFrames > 0);
  await settle(page);
  assert.deepEqual(await versions(page), [1, 1, 1, 1, 4, 1]);
  const tabs = mirror.getByRole("tablist", { name: "Sections", exact: true });
  assert.deepEqual(await tabs.locator(":scope > [role=tab]").evaluateAll(nodes =>
    nodes.map(node => [node.getAttribute("aria-label"), node.getAttribute("aria-selected")])),
  [["Basics", "true"], ["Layers", "false"]]);
  const review = mirror.getByRole("button", { name: "Review changes", exact: true });
  const dialog = mirror.getByRole("dialog", { name: "Save changes?", exact: true });
  await pointerClick(page, review);
  await settle(page);
  assert.equal(await dialog.getAttribute("aria-modal"), "true");

  for (const caps of [1 << 11, (1 << 11) | (1 << 12)]) {
    const rejected = await page.evaluate(caps => {
      const host = window.__nbWebHost;
      const result = host.exports.nb_wb_init(800, 600, 1, 2, caps);
      return { result, sameHandle: window.__nbWebHost === host };
    }, caps);
    assert.deepEqual(rejected, { result: 4, sameHandle: true });
    assert.equal(await dialog.getAttribute("aria-modal"), "true");
  }
  await pointerClick(page, dialog.getByRole("button", { name: "Cancel", exact: true }));
  await settle(page);
  assert.equal(await dialog.count(), 0);
  await pointerClick(page, mirror.getByRole("tab", { name: "Layers", exact: true }));
  await settle(page);
  assert.equal(await mirror.getByRole("tab", { name: "Layers", exact: true })
    .getAttribute("aria-selected"), "true");
}

for (const engine of [webkit, chromium]) {
  const browser = await engine.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 800, height: 600 } });
    page.setDefaultTimeout(12000);
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    assert((await page.goto(url))?.ok(), "NBAX v4 page did not load");
    const mirror = page.locator("#mirror");
    if (mode === "--expect-rejection") {
      await verifyRejection(page);
      console.log("WEB_NBAX_V4_REJECTION_PASS", engine.name());
    } else if (mode === "--expect-v4-rejection") {
      await verifyV4Rejection(page, mirror);
      console.log("WEB_NBAX_V4_V3_REJECTION_PASS", engine.name());
    } else {
      await verifyAccepted(page, mirror);
      assert.deepEqual(errors, []);
      console.log("WEB_NBAX_V4_PASS", engine.name());
    }
  } finally {
    await browser.close();
  }
}
