import assert from "node:assert/strict";
import {connectMachine} from "../machine.mjs";

const view = new EventTarget(), doc = new EventTarget();
const keyboard = new EventTarget(), requests = [], seen = [];
let label = "a", releases = 0, wakes = 0;
keyboard.getLayoutMap = async () => new Map([["KeyA", label]]);
view.navigator = {onLine: true, keyboard, wakeLock: {
  request(type) {
    assert.equal(type, "screen");
    return new Promise((resolve, reject) => requests.push({
      grant() {
        const handle = new EventTarget();
        handle.release = async () => { releases++; handle.dispatchEvent(new Event("release")); };
        resolve(handle);
        return handle;
      },
      reject,
    }));
  },
}};
doc.defaultView = view;
const hook = connectMachine({canvas:{ownerDocument:doc}, wake(){ wakes++; }});
const api = hook.imports;
assert.equal(wakes,0);
api.machine_register((code,text) => seen.push([code,text]));
async function step() { await Promise.resolve(); hook.beforeStep(); return seen.at(-1)?.[0]; }
await step();
assert.deepEqual(seen.map(a=>a[0]),[17,9]);
assert.equal(seen.at(-1)[1].split("\n")[2],"a");
label = "q";
keyboard.dispatchEvent(new Event("layoutchange"));
await step();
assert.equal(seen.at(-1)[1].split("\n")[2],"q");
view.navigator.onLine = false;
view.dispatchEvent(new Event("offline"));
assert.equal(await step(),16);
const hide = hidden => { doc.hidden = hidden; doc.dispatchEvent(new Event("visibilitychange")); };
assert.equal(api.machine_toggle(1),1);
api.machine_toggle(1);
assert.equal(requests.length,1);
requests.shift().grant();
assert.equal(await step(),-1);
api.machine_toggle(0);
assert.equal(releases,0);
hide(true);
assert.equal(await step(),-2);
assert.equal(releases,1);
hide(false);
assert.equal(await step(),-4);
hide(true);
requests.shift().grant();
assert.equal(await step(),-2);
assert.equal(releases,2);
hide(false);
requests.shift().reject(new Error());
assert.equal(await step(),-3);
hide(true); hide(false);
const late = requests.shift();
hook.dispose();
late.grant();
const count = wakes;
hide(true); hide(false);
view.dispatchEvent(new Event("online"));
await step();
assert.equal(wakes,count);
assert.equal(releases,3);
assert.equal(requests.length,0);
assert.equal(seen.some(([n])=>n>0 && n<=6),false);
delete view.navigator.wakeLock;
const absent = connectMachine({canvas:{ownerDocument:doc}, wake(){}});
absent.imports.machine_register(()=>{});
assert.equal(absent.imports.machine_toggle(1),0);
absent.dispose();
console.log("MACHINE_WEB_PASS");
