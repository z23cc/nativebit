import assert from "node:assert/strict";
import { connectWindow } from "../window.mjs";

const doc = new EventTarget();
let ticks = 0;
const port = connectWindow({ canvas: { ownerDocument: doc }, wake: () => ++ticks });
const { window_op: op } = port.imports;
assert.equal(op(2, "档案 *"), 1);
assert.equal(doc.title, "档案 *");
assert.equal(op(1), -1);
doc.fullscreenEnabled = true;
doc.defaultView = { navigator: { userActivation: { isActive: false } } };
doc.documentElement = { requestFullscreen: async () => { throw Error("denied"); } };
assert.equal(op(1), -1);
doc.defaultView.navigator.userActivation.isActive = true;
assert.equal(op(1), 1);
await Promise.resolve();
assert.equal(op(3), -1);
assert.equal(ticks, 1);
doc.documentElement.requestFullscreen = async () => {
  doc.fullscreenElement = doc.documentElement;
  doc.dispatchEvent(new Event("fullscreenchange"));
};
doc.exitFullscreen = async () => {
  doc.fullscreenElement = null;
  doc.dispatchEvent(new Event("fullscreenchange"));
};
assert.equal(op(1), 1);
assert.equal(op(3), 1);
assert.equal(op(0), 1);
assert.equal(op(3), 0);
port.dispose();
doc.dispatchEvent(new Event("fullscreenchange"));
assert.equal(ticks, 3);
assert.equal(op(1), -1);

const view = new EventTarget();
const parent = Object.assign(new EventTarget(), { defaultView: view });
const keys = connectWindow({ canvas: { ownerDocument: parent }, wake: () => ++ticks });
const read = () => keys.imports.window_op(32);
assert.equal(read(), -1);
for (const on of [true, false]) {
  view.dispatchEvent(Object.assign(new Event("keydown"), { getModifierState: key => key === "CapsLock" && on }));
  assert.equal(read(), Number(on));
}
view.dispatchEvent(new Event("blur"));
assert.equal(read(), -1);
keys.dispose();
const before = ticks;
view.dispatchEvent(Object.assign(new Event("keyup"), { getModifierState: () => true }));
assert.equal(ticks, before);
