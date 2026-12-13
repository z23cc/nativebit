import assert from "node:assert/strict";
import { chromium, webkit } from "playwright";

const url = process.argv[2];
const expectRejection = process.argv[3] === "--expect-rejection";

async function verifyRejection(page) {
  const failure = page.locator("#failure");
  await failure.waitFor({ state: "visible" });
  assert.match(await failure.textContent(), /NBAX v2 roles used without nbax_v2 opt-in/);
  assert.equal(await page.evaluate(() => Object.hasOwn(window, "__nbWebHost")), false);
  assert.equal(await page.locator("#mirror").evaluate(node => node.childNodes.length), 0);
}

async function verify(page) {
  const control = (role, label) => page.locator(`#mirror [role="${role}"][aria-label="${label}"]`);
  const group = control("radiogroup", "Mode");
  const first = control("radio", "First");
  const second = control("radio", "Second");
  const checkbox = control("checkbox", "Checkbox");
  const toggle = control("switch", "Switch");

  const settle = async () => {
    const idle = await page.waitForFunction(() => window.__nbWebHost?.pendingFrame === false);
    await idle.dispose();
  };
  const click = async target => {
    await target.evaluate(node => node.click());
    await settle();
  };
  const checked = async (target, expected) => {
    assert.equal(await target.getAttribute("aria-checked"), String(expected), String(target));
  };
  const selected = async secondSelected => {
    await checked(first, !secondSelected);
    await checked(second, secondSelected);
  };

  await group.waitFor({ state: "attached" });
  await settle();
  const versions = await page.evaluate(() => Array.from({ length: 6 }, (_, index) =>
    window.__nbWebHost.exports.nb_wb_protocol_version(index)));
  assert.deepEqual(versions, [1, 1, 1, 1, 2, 1]);
  const children = await group.evaluate(node => Array.from(node.children, child =>
    [child.getAttribute("role"), child.getAttribute("aria-label")]));
  assert.deepEqual(children, [["radio", "First"], ["radio", "Second"]]);
  assert.equal(await group.getAttribute("aria-checked"), null);
  await selected(false);
  await checked(checkbox, false);
  await checked(toggle, false);
  assert.equal(await checkbox.getAttribute("aria-disabled"), "false");

  await page.locator("#app").focus();
  await page.keyboard.press("Tab");
  await page.keyboard.press("Space");
  await settle();
  await checked(checkbox, true);
  await click(checkbox);
  await checked(checkbox, false);
  await click(checkbox);
  await checked(checkbox, true);

  await click(second);
  await selected(true);
  await click(second);
  await selected(true);

  await click(toggle);
  await checked(toggle, true);
  assert.equal(await checkbox.getAttribute("aria-disabled"), "true");
  const before = await page.evaluate(() => window.__nbWebHost.axActionCount);
  await click(checkbox);
  assert.equal(await page.evaluate(() => window.__nbWebHost.axActionCount), before);
  await checked(checkbox, true);
  await click(toggle);
  await checked(toggle, false);
  assert.equal(await checkbox.getAttribute("aria-disabled"), "false");

  const rejected = await page.evaluate(() => {
    const host = window.__nbWebHost;
    const result = host.exports.nb_wb_init(800, 600, 1, 2, 0);
    return { result, sameHandle: window.__nbWebHost === host };
  });
  assert.deepEqual(rejected, { result: 4, sameHandle: true });
  await checked(checkbox, true);
  await click(checkbox);
  await checked(checkbox, false);
  await selected(true);
  await click(first);
  await selected(false);
}

for (const engine of [chromium, webkit]) {
  const browser = await engine.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 800, height: 600 } });
    page.setDefaultTimeout(12000);
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    const response = await page.goto(url);
    assert(response?.ok(), "NBAX page did not load");
    if (expectRejection) {
      await verifyRejection(page);
      console.log("WEB_NBAX_REJECTION_PASS", engine.name());
      continue;
    }
    await verify(page);
    assert.deepEqual(errors, []);
    console.log("WEB_NBAX_PASS", engine.name());
  } finally {
    await browser.close();
  }
}
