import assert from "node:assert/strict";
import {connectGamepad} from "../gamepad.mjs";
const view = new EventTarget();
let reads=0,wakes=0;
const p={index:0,mapping:"standard",id:"fake",buttons:[{value:0}],axes:[1]};
view.navigator={getGamepads(){reads++;return [p];}};
const {imports:b,dispose}=connectGamepad({canvas:{ownerDocument:{defaultView:view}},wake(){wakes++;}});
b.pad_poll();
assert.equal(reads,0);
b.pad_active(true);
view.dispatchEvent(new Event("gamepadconnected"));
assert.equal(wakes,1);
for (const v of [1,1,0]) {
  p.buttons[0].value=v;
  view.dispatchEvent(Object.assign(new Event("gamepadrawinputchanged"),{gamepad:p}));
}
b.pad_poll();
assert.equal(reads,1);
assert.equal(b.pad_name(0),"fake");
assert.deepEqual([17,21,22,85].map(i=>b.pad_value(0,i)),[1,1,-1,2]);
b.pad_poll();
assert.equal(b.pad_value(0,85),0);
dispose();
view.dispatchEvent(new Event("gamepadconnected"));
assert.equal(wakes,1);
