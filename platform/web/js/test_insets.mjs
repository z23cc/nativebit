import { strict as assert } from "node:assert";
import { connectInsets } from "../insets.mjs";

const doc = new EventTarget(), view = new EventTarget();
doc.defaultView = view;
let removed = false;
const probeStyle = {
  paddingTop: "47px", paddingRight: "0px", paddingBottom: "34px", paddingLeft: "0px",
};
doc.createElement = () => ({ style: {}, remove() { removed = true; } });
doc.body = { appendChild() {} };
view.getComputedStyle = () => probeStyle;
view.innerWidth = 390;
view.innerHeight = 844;
const vv = new EventTarget();
vv.height = 844;
vv.offsetTop = 0;
vv.scale = 1;
view.visualViewport = vv;
const canvas = {
  ownerDocument: doc,
  getBoundingClientRect: () => ({ top: 0, left: 0, right: 390, bottom: 844 }),
};
let wakes = 0, snapshot;
const hook = connectInsets({ canvas, wake: () => wakes++ });
hook.imports.insets_register(() => { snapshot = hook.imports.insets_read(); });
assert.equal(hook.imports.insets_read(), "4700\n0\n3400\n0\n0");

// The keyboard opens: two viewport events wake the host once, one read follows.
vv.height = 544;
vv.dispatchEvent(new Event("resize"));
vv.dispatchEvent(new Event("scroll"));
assert.equal(wakes, 1);
assert.equal(snapshot, undefined);
hook.beforeStep();
assert.equal(snapshot, "4700\n0\n3400\n0\n30000");

// Pinch zoom is not a keyboard.
snapshot = undefined;
vv.scale = 1.6;
vv.height = 400;
vv.dispatchEvent(new Event("resize"));
hook.beforeStep();
assert.equal(snapshot, "4700\n0\n3400\n0\n0");

// Rotation swaps the window; the keyboard is closed and insets follow.
snapshot = undefined;
vv.scale = 1;
vv.height = 390;
view.innerWidth = 844;
view.innerHeight = 390;
canvas.getBoundingClientRect = () => ({ top: 0, left: 0, right: 844, bottom: 390 });
probeStyle.paddingLeft = "47px";
probeStyle.paddingRight = "47px";
probeStyle.paddingTop = "0px";
view.dispatchEvent(new Event("resize"));
hook.beforeStep();
assert.equal(snapshot, "0\n4700\n3400\n4700\n0");

// Disposal removes every listener and the probe.
const before = wakes;
hook.dispose();
vv.dispatchEvent(new Event("resize"));
view.dispatchEvent(new Event("resize"));
assert.equal(wakes, before);
assert.ok(removed);
console.log("WEB_INSETS_PASS");
