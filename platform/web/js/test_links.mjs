import assert from "node:assert/strict";
import { connectLinks } from "../links.mjs";

let wakes = 0, calls = 0, destination;
const view = {
  navigator: { userActivation: { isActive: false } },
  open() { ++calls; return null; },
};
const { imports } = connectLinks({
  canvas: { ownerDocument: { defaultView: view } },
  wake() { ++wakes; },
});
const url = "https://example.org";
assert.equal(imports.link_open(url), 1);
assert.equal(calls, 0);
view.navigator.userActivation.isActive = true;
assert.equal(imports.link_open(url), 1);
assert.equal(calls, 1);
const tab = {
  opener: view,
  location: { replace(value) { assert.equal(tab.opener, null); destination = value; } },
};
view.open = () => tab;
assert.equal(imports.link_open(url), 0);
assert.equal(destination, url);
assert.equal(wakes, 3);
