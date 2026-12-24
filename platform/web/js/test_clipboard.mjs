import assert from "node:assert/strict";
import {connectClipboard} from "../clipboard.mjs";

class Fake extends EventTarget {
  onclipboardchange = null;
  async write(items) { this.items = items; }
  async read() { return this.items; }
}
class Item {
  constructor(parts) { this.parts = parts; this.types = Object.keys(parts); }
  async getType(t) { return this.parts[t]; }
}
const clipboard = new Fake();
const view = {navigator:{clipboard}, ClipboardItem:Item};
const {imports,dispose} = connectClipboard({canvas:{ownerDocument:{defaultView:view}}, wake(){}});
const key = "application/x-example.editor";
const write = () => new Promise(resolve => imports.nb_clip_write(key,"hello","<b>hello</b>","\u00ff\u0001",3,resolve));
const read = name => new Promise(resolve => imports.nb_clip_read(name,(n,b)=>resolve([n,b])));
assert.equal(await write(),1);
const [item] = await clipboard.read();
assert.equal(await (await item.getType("text/plain")).text(),"hello");
assert.equal(await (await item.getType("text/html")).text(),"<b>hello</b>");
assert.deepEqual(await read(key),[3,"\u00ff\u0001"]);
assert.deepEqual(await read(key+"2"),[-1,""]);
let stale = false;
const old = imports.nb_clip_read(key,()=>{stale=true;});
imports.nb_clip_cancel();
await old;
assert.equal(stale,false);
let count = 0;
clipboard.read = () => { throw Error("watch read the contents"); };
assert.equal(imports.nb_clip_watch(1,()=>count++),1);
clipboard.dispatchEvent(new Event("clipboardchange"));
assert.equal(count,1);
dispose();
clipboard.dispatchEvent(new Event("clipboardchange"));
assert.equal(count,1);
console.log("CLIP_FORMATS_PASS");
