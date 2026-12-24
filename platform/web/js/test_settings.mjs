import { strict as assert } from "node:assert";
import { connectSettings } from "../settings.mjs";

const doc = new EventTarget(), view = new EventTarget(), queries = [];
doc.defaultView = view;
let removed = false, resized, disconnected = false;
doc.createElement = () => ({ style: {}, remove() { removed = true; } });
doc.body = { appendChild() {} };
view.ResizeObserver = class {
  constructor(f) { resized = f; }
  observe() {}
  disconnect() { disconnected = true; }
};
view.matchMedia = () => {
  const list = new EventTarget();
  queries.push(list);
  list.matches = false;
  return list;
};
let wall = 100, mono = 50, timeZone = "Europe/Vienna";
view.Date = { now: () => wall };
view.performance = { now: () => mono };
let size = 20, hour12 = false;
view.navigator = { languages: ["de-AT", "ja"] };
view.getComputedStyle = () => ({ fontSize: size + "px" });
view.Intl = {
  DateTimeFormat: class { resolvedOptions() { return { locale: "de-AT", hour12, timeZone }; } },
  Locale: class { region = "AT"; getWeekInfo() { return { firstDay: 1 }; } },
};
let wakes = 0, snapshot;
const hook = connectSettings({ canvas: { ownerDocument: doc }, wake: () => wakes++ });
assert.equal(hook.imports.settings_read(), "de-AT,ja\nAT\n1\n1\n125\n0\n0");
hook.imports.settings_register(() => { snapshot = hook.imports.settings_read(); });
queries[0].matches = queries[2].matches = true;
size = 24; hour12 = true; view.navigator.languages = ["ja"];
resized();
queries[0].dispatchEvent(new Event("change"));
view.dispatchEvent(new Event("languagechange"));
assert.equal(wakes, 1);
assert.equal(snapshot, undefined);
hook.beforeStep();
assert.equal(snapshot, "ja\nAT\n1\n0\n150\n1\n1");
view.Intl.Locale = class { region = "US"; };
view.dispatchEvent(new Event("focus"));
hook.beforeStep();
assert.equal(snapshot, "ja\nUS\n7\n0\n150\n1\n1");
assert.equal(hook.imports.settings_clock(), "0Europe/Vienna\n");
wall += 3000;
mono += 3000;
assert.equal(hook.imports.settings_clock(), "0Europe/Vienna\n");
timeZone = "America/Lima";
wall -= 1000;
doc.dispatchEvent(new Event("visibilitychange"));
hook.beforeStep();
assert.equal(hook.imports.settings_clock(), "1America/Lima\n");
assert.equal(hook.imports.settings_clock(), "0America/Lima\n");
hook.dispose();
resized();
view.dispatchEvent(new Event("languagechange"));
assert.equal(wakes, 3);
assert.ok(removed && disconnected);
console.log("WEB_SETTINGS_PASS");
