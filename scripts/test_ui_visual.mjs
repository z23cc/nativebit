import assert from "node:assert/strict";
import { test } from "node:test";
import { auditLayout } from "./ui_visual.mjs";

const viewport = { width: 100, height: 80 };

function audit(...nodes) {
  return auditLayout({ nodes }, viewport);
}

test("accepts actionable bounds inside or flush with the viewport", () => {
  assert.deepEqual(audit(
    { id: "inside", role: "link", bounds: { x: 10, y: 12, width: 20, height: 16 } },
    { id: "flush", role: "button", bounds: { x: 0, y: 0, ...viewport } },
  ), []);
});

test("reports missing, nonfinite, and nonpositive bounds as invalid", () => {
  const nodes = [
    { id: "missing", role: "button" },
    { id: "nonfinite", role: "link", bounds: { x: NaN, y: 10, width: 20, height: 10 } },
    { id: "zero-width", role: "button", bounds: { x: 10, y: 10, width: 0, height: 10 } },
    { id: "negative-height", role: "textbox", bounds: { x: 10, y: 90, width: 20, height: -1 } },
  ];

  assert.deepEqual(audit(...nodes), nodes.map(({ id, role, bounds }) => ({
    id, role, bounds, kind: "invalid",
  })));
});

test("distinguishes partial overlap from bounds outside or touching the viewport", () => {
  const left = { id: "left", role: "link", bounds: { x: -5, y: 10, width: 10, height: 10 } };
  const bottom = { id: "bottom", role: "button", bounds: { x: 10, y: 75, width: 10, height: 10 } };
  const touching = { id: "touching", role: "textbox", bounds: { x: 100, y: 10, width: 10, height: 10 } };
  const above = { id: "above", role: "button", bounds: { x: 10, y: -20, width: 10, height: 10 } };

  assert.deepEqual(audit(left, bottom, touching, above), [
    { ...left, kind: "clipped" },
    { ...bottom, kind: "clipped" },
    { ...touching, kind: "offscreen" },
    { ...above, kind: "offscreen" },
  ]);
});

test("uses the visible viewport's offset in canvas-relative coordinates", () => {
  const inside = { id: "inside", role: "button", bounds: { x: 10, y: 100, width: 10, height: 10 } };
  const partial = { id: "partial", role: "button", bounds: { x: 10, y: 25, width: 10, height: 10 } };
  const above = { id: "above", role: "button", bounds: { x: 10, y: 20, width: 10, height: 10 } };

  assert.deepEqual(auditLayout({ nodes: [inside, partial, above] }, { x: 0, y: 30, ...viewport }), [
    { ...partial, kind: "clipped" },
    { ...above, kind: "offscreen" },
  ]);
});

test("skips disabled controls and passive roles even when their bounds warrant warnings", () => {
  const offscreen = { x: 110, y: 10, width: 10, height: 10 };
  assert.deepEqual(audit(
    { id: "disabled", role: "button", disabled: true, bounds: offscreen },
    { id: "status", role: "status", bounds: offscreen },
  ), []);
});
