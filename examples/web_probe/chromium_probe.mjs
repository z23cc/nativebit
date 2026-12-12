import assert from "node:assert/strict";
import { setTimeout as delay } from "node:timers/promises";
import { withChromePage } from "../../scripts/chrome_page.mjs";

const [binary, url] = process.argv.slice(2);

async function eventually(read, name) {
  const deadline = Date.now() + 15_000;
  while (Date.now() < deadline) {
    const result = await read();
    if (result) return result;
    await delay(50);
  }
  throw new Error(`Timed out waiting for ${name}`);
}

await withChromePage(binary, async call => {
  const version = await call("Browser.getVersion");

  async function evaluate(expression) {
    const result = await call("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
    if (result.exceptionDetails) {
      throw new Error(result.exceptionDetails.exception?.description ?? result.exceptionDetails.text);
    }
    return result.result.value;
  }

  await call("Page.navigate", { url });
  await eventually(() => evaluate("Boolean(globalThis.probe)"), "probe module");
  await evaluate("probe.ready");
  assert.equal(await evaluate('typeof EditContext === "function"'), true, "EditContext unavailable");

  async function compose(path, between, after) {
    await evaluate(`probe.focus(${JSON.stringify(path)})`);
    await call("Input.imeSetComposition", { text: "ni", selectionStart: 2, selectionEnd: 2 });
    if (between) await evaluate(between);
    await call("Input.insertText", { text: "ni" });
    if (after) await evaluate(after);
  }
  await compose("EditContext", "probe.duringComposition()", "probe.afterComposition()");
  await compose("textarea");
  console.log(`P-WEB-2 ${version.product} / CDP ${version.protocolVersion}`);
  const result = await evaluate("probe.finish()");
  const { nodes } = await call("Accessibility.getFullAXTree");
  const textbox = nodes.find(node => node.role?.value === "textbox" && node.name?.value === "Probe editor");
  assert(textbox && !textbox.ignored, "Chrome AX tree does not expose the Accepted ARIA mirror");
  console.log(JSON.stringify({ ...result, chromeAx: { role: textbox.role.value, name: textbox.name.value } }, null, 2));
  console.log("WEB_PROBE_PASS");
}, 12_000);
