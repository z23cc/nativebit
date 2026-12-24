import {strict as assert} from "node:assert";
import {connectPanels} from "../panels.mjs";
const sent = [], nav = {userActivation:{isActive:false},async share(d){sent.push(d);}};
const view = {navigator:nav};
const ctx = {canvas:{ownerDocument:{defaultView:view}},wake(){}};
const api = connectPanels(ctx,key=>({key}));
const {panel_supported, panel_send} = api.imports;
const call = (op, data) => new Promise(resolve=>panel_send(op,1,data,(_,n)=>resolve(n)));
assert.equal(panel_supported(0),0);
assert.equal(panel_supported(1),1);
assert.equal(await call(1,""),-4);
nav.userActivation.isActive=true;
view.EyeDropper = class {async open(){return {sRGBHex:"#abcdef"}}};
assert.equal(await call(0,""),0xabcdef);
view.EyeDropper = class {async open(){throw new DOMException("", "AbortError")}};
assert.equal(await call(0,""),-1);
for (const item of [["t","hello"],["u","https://example.org"],["f","key"]]) {
  assert.equal(await call(1,["1","2","3","4",...item].join("\0")),0);
}
assert.deepEqual(sent,[{text:"hello"},{url:"https://example.org"},{files:[{key:"key"}]}]);
nav.canShare = ()=>false;
assert.equal(await call(1,"0\0x\0x\0x\0t\0foo"),-2);
let frame, calls = 0, removed = 0;
ctx.canvas.ownerDocument.createElement = () => ({
  style:{}, contentWindow:{print(){calls++;}},
  remove(){removed++}
});
ctx.canvas.ownerDocument.body = {append(f) {frame=f;queueMicrotask(f.onload);}};
const print = () => new Promise(resolve=>api.imports.panel_print(1,"\u5025\u4644\u002d",5,(_,n)=>resolve(n)));
nav.userActivation.isActive=false;
assert.equal(await print(),-4);
nav.userActivation.isActive=true;
assert.equal(await print(),0);
assert.ok(!frame.hidden);
assert.equal(await (await fetch(frame.src)).text(),"%PDF-");
const first = frame;
frame.contentWindow.onafterprint?.();
await Promise.resolve();
assert.equal(removed,0);
assert.equal(await (await fetch(first.src)).text(),"%PDF-");
const pending = print();
assert.equal(await print(),-3);
assert.equal(await pending,0);
assert.equal(removed,1);
await assert.rejects(fetch(first.src));
assert.equal(calls,2);
api.dispose();
assert.equal(removed,2);
console.log("PANELS_WEB_PASS");
