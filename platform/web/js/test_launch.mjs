import { strict as assert } from "node:assert";
import { connectLaunch } from "../launch.mjs";

const url = "https://example.test/app/index.html?nb-url=web%2Bnotes%3A%2F%2Fa";
let consume, wakes = 0;
function mock(href = url) {
  const view = { location: new URL(href), launchQueue: { setConsumer(f) { consume = f; } } };
  return connectLaunch({ canvas: { ownerDocument: { defaultView: view,
    querySelector: () => ({ content: JSON.stringify(["Notes","0.1.0","9","com.notes"]) }) } }, wake() { wakes++; } });
}
const api = mock();
assert.deepEqual(api.imports.app_info().split("\0"), ["https://example.test/app/", "Notes","0.1.0","9","com.notes"]);
const { launch_take: take, launch_register: register } = api.imports;
consume({ targetURL: url });
assert.equal(take(), "uweb+notes://a");
assert.equal(take(), "");
const file = { name: "data.note" };
consume({ files: [file] });
let payload;
register(() => { payload = take(); });
api.beforeStep();
assert.equal(payload, "flaunch:1");
assert.equal(api.debug.takeLaunchFile(payload.slice(1)), file);
assert.equal(api.debug.takeLaunchFile(payload.slice(1)), undefined);
consume({ targetURL: url });
assert.equal(take(), "uweb+notes://a");
for (let i = 0; i < 100; i++) consume({ targetURL: url });
for (let i = 0; i < 64; i++) assert.equal(take(), "uweb+notes://a");
assert.equal(take(), "!");
assert.equal(take(), "");
consume({ targetURL: url + "x".repeat(524288) });
assert.equal(take(), "!");
assert.ok(wakes > 0);
const previous = consume;
api.dispose();
previous({ targetURL: url });
assert.equal(take(), "");
for (const wrong of [url.replace("nb-url", "url"), url.replace("index.html", "other.html"), url + "&x=1"])
  assert.equal(mock(wrong).imports.launch_take(), "");
console.log("LAUNCH_WEB_PASS");
