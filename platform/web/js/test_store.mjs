import {strict as assert} from "node:assert";
import {connectStore} from "../store.mjs";
const entries = new Map();
let storage, quota = false, updates = [], wakes = 0;
const view = {
  localStorage:{
    getItem(k) { return entries.get(k) ?? null; },
    setItem(k,v) { if (quota) throw new DOMException("", "QuotaExceededError"); entries.set(k,v); },
    removeItem(k) { entries.delete(k); }
  },
  addEventListener(_,f) { storage = f; },
  removeEventListener(_,f) { assert.equal(f,storage); storage = null; },
};
const port = connectStore({canvas:{ownerDocument:{defaultView:view}}, wake(){wakes++;}},"notes");
const io = port.imports;
assert.equal(io.store_load(s=>updates.push(s)), "{}");
assert.equal(io.store_save('{"a":"b"}'),0);
quota = true;
assert.equal(io.store_save("{}"),1);
assert.equal(entries.get("nb:store:notes"),'{"a":"b"}');
quota = false;
entries.set("nb:store:notes","{");
assert.equal(io.store_save(""),0);
assert.equal([...entries.values()][0],"{");
entries.set("nb:store:notes",'{"theme":"dark"}');
storage({key:"nb:store:other"});
storage({key:"nb:store:notes"});
assert.equal(wakes,1);
assert.deepEqual(updates,[]);
port.beforeStep();
assert.deepEqual(updates,['{"theme":"dark"}']);
port.dispose();
assert.equal(storage,null);
console.log("STORE_WEB_PASS");
