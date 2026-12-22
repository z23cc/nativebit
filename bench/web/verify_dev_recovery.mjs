import assert from "node:assert/strict";
import { readFileSync, writeFileSync } from "node:fs";
import { chromium, webkit } from "playwright";

const [url, edit] = process.argv.slice(2);
const broken = readFileSync(edit, "utf8");
assert.equal(broken, "fn invalid_edit(\n");

async function expectError(page) {
  const panel = page.locator("#nativebit-dev-error");
  const error = panel.locator("pre").filter({ hasText: /app\/preview_edit\.mbt:1:/ });
  await error.waitFor();
  assert.ok(!(await error.textContent()).includes("fn invalid_edit("));
  return panel;
}

async function expectCounter(page) {
  await page.locator("#nativebit-dev-error").waitFor({ state: "detached" });
  await page.locator('#mirror [role="button"]').waitFor({ state: "attached" });
  assert.equal(page.url(), url);
}

const browsers = [];
const pages = [];
const errors = [];
try {
  for (const engine of [chromium, webkit]) {
    const browser = await engine.launch();
    browsers.push(browser);
    const page = await browser.newPage();
    pages.push(page);
    page.on("pageerror", error => errors.push(error.message));
    await page.goto(url);
    await expectError(page);
  }
  writeFileSync(edit, "// recovered\n");
  for (const page of pages) {
    await expectCounter(page);
    await page.evaluate(() => { document.body.dataset.retained = "yes"; });
  }
  writeFileSync(edit, broken);
  for (const page of pages) {
    const panel = await expectError(page);
    assert.equal(await page.locator("body").getAttribute("data-retained"), "yes");
    await panel.locator("summary").click();
    assert.equal(await panel.locator("pre").isVisible(), false);
    await panel.locator("summary").press("Enter");
    assert.equal(await panel.locator("pre").isVisible(), true);
  }
  writeFileSync(edit, "// fixed again\n");
  for (const page of pages) {
    await expectCounter(page);
    assert.equal(await page.locator("body").getAttribute("data-retained"), null);
  }
  assert.deepEqual(errors, []);
} finally {
  await Promise.all(browsers.map(browser => browser.close()));
}
