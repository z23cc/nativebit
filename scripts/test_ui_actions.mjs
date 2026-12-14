import assert from "node:assert/strict";
import test from "node:test";
import { runSteps } from "./ui_actions.mjs";

const bounds = { x: 10, y: 10, width: 40, height: 20 };

function mockRunner({ readTree = () => ({ nodes: [] }), onClick, invokeAction } = {}) {
  const calls = [];
  let elapsed = 0;
  const page = {
    locator(selector) {
      assert.equal(selector, "canvas");
      return { boundingBox: async () => ({ x: 100, y: 50, width: 120, height: 160 }) };
    },
    viewportSize: () => ({ width: 180, height: 130 }),
    evaluate: async () => "Meta",
    mouse: {
      click: async (x, y) => {
        calls.push(["click", x, y]);
        onClick?.();
      },
      move: async (x, y) => calls.push(["move", x, y]),
      wheel: async (x, y) => calls.push(["wheel", x, y]),
    },
    keyboard: {
      press: async key => calls.push(["press", key]),
      insertText: async text => calls.push(["insertText", text]),
    },
  };
  const run = (steps, onStep) => runSteps(steps, {
    page,
    readTree: async () => readTree(elapsed),
    advance: async ms => {
      elapsed += ms;
      calls.push(["advance", ms]);
    },
    snapshot: async name => calls.push(["snapshot", name]),
    invokeAction,
    onStep,
  });
  return { calls, run };
}

test("validates the whole script before running steps or callbacks", async () => {
  const { calls, run } = mockRunner();
  for (const [invalid, message] of [
    [{ action: "click", target: "save", x: 1 }, /unexpected x/],
    [{ action: "click", target: {} }, /invalid target/],
    [{ action: "fill", target: "editor", text: "x", value: "y" }, /exactly one/],
    [{ action: "assert", focused: true }, /requires a target/],
    [{ action: "waitFor", text: "ready", timeoutMs: 10_001 }, /invalid timeoutMs/],
    [{ action: "invoke" }, /invoke requires id/],
    [{ action: "invoke", id: " " }, /invalid id for invoke/],
    [{ action: "invoke", id: "save", target: "Save" }, /unexpected target for invoke/],
  ]) {
    await assert.rejects(
      run([{ action: "snapshot", name: "first" }, invalid], () => calls.push(["before"])),
      error => error instanceof TypeError && /^Step 2:/.test(error.message) && message.test(error.message),
    );
  }
  assert.deepEqual(calls, []);
});

test("invoke awaits action delivery before advancing the scene", async () => {
  const { calls, run } = mockRunner({
    async invokeAction(id) {
      await Promise.resolve();
      calls.push(["invoke", id]);
    },
  });
  await run([{ action: "invoke", id: "app.save" }, { action: "snapshot", name: "saved" }]);
  assert.deepEqual(calls, [["invoke", "app.save"], ["advance", 32], ["snapshot", "saved"]]);
});

test("reports ambiguous and missing semantic targets before clicking", async () => {
  const { calls, run } = mockRunner({ readTree: () => ({ nodes: [
    { id: "toolbar-save", role: "button", label: "Save", bounds },
    { id: "dialog-save", role: "button", label: "Save", bounds },
  ] }) });
  await assert.rejects(run([{ action: "click", target: { role: "button", label: "Save" } }]),
    /Step 1 \(click\): ambiguous target .*toolbar-save, dialog-save/);
  await assert.rejects(run([{ action: "click", target: "missing" }]), /target "missing" not found/);
  assert.deepEqual(calls, []);
});

test("clicks the center after translating and clipping to the canvas and viewport", async () => {
  const { calls, run } = mockRunner({ readTree: () => ({ nodes: [
    { id: "inside", bounds },
    { id: "partial", bounds: { x: -10, y: 60, width: 50, height: 40 } },
    { id: "outside", bounds: { x: 80, y: 60, width: 20, height: 40 } },
  ] }) });
  await run([
    { action: "click", target: "inside" },
    { action: "assert", target: "partial", inViewport: true },
    { action: "click", target: "partial" },
    { action: "assert", target: "outside", inViewport: false },
  ]);
  await assert.rejects(run([{ action: "click", target: "outside" }]), /outside the visible canvas/);
  assert.deepEqual(calls.filter(([action]) => action !== "advance"), [
    ["click", 130, 70], ["click", 120, 120],
  ]);
});

test("fill can focus an editor, and targetless type and fill edit at focus", async () => {
  const editor = { id: "editor", role: "textbox", bounds };
  let focused = null;
  const { calls, run } = mockRunner({
    readTree: () => ({ nodes: [editor], focused }),
    onClick: () => { focused = editor.id; },
  });
  await run([
    { action: "fill", target: "editor", value: "replacement" },
    { action: "type", text: "追加" },
    { action: "fill", text: "" },
  ]);
  assert.deepEqual(calls.filter(([action]) => action !== "advance"), [
    ["click", 130, 70],
    ["press", "Meta+a"], ["insertText", "replacement"],
    ["insertText", "追加"],
    ["press", "Meta+a"], ["press", "Backspace"],
  ]);
});

test("scroll moves the mouse to the semantic target before sending wheel deltas", async () => {
  const { calls, run } = mockRunner({ readTree: () => ({ nodes: [{ id: "list", bounds }] }) });
  await run([{ action: "scroll", target: "list", deltaY: -75 }]);
  assert.deepEqual(calls.filter(([action]) => action !== "advance"), [
    ["move", 130, 70], ["wheel", 0, -75],
  ]);
});

test("awaits each zero-based step callback before performing the step", async () => {
  const { calls, run } = mockRunner();
  const steps = [{ action: "wait", ms: 5 }, { action: "snapshot", name: "after" }];
  await run(steps, async (index, step) => {
    await Promise.resolve();
    calls.push(["before", index, step]);
  });
  assert.deepEqual(calls, [
    ["before", 0, steps[0]], ["advance", 5],
    ["before", 1, steps[1]], ["snapshot", "after"],
  ]);
});

test("waitFor checks tree-wide text at the virtual deadline", async () => {
  const { calls, run } = mockRunner({ readTree: elapsed => ({ nodes: [
    { id: "status", text: elapsed >= 70 ? "Ready" : "Loading" },
  ] }) });
  await run([{ action: "waitFor", text: "Ready", timeoutMs: 70 }]);
  assert.deepEqual(calls, [["advance", 32], ["advance", 32], ["advance", 6]]);
});

test("waitFor reports the predicate mismatch without exceeding its virtual budget", async () => {
  const { calls, run } = mockRunner({ readTree: () => ({ nodes: [{ id: "toggle", checked: false }] }) });
  await assert.rejects(run([{ action: "waitFor", target: "toggle", checked: true, timeoutMs: 35 }]),
    /Step 1 \(waitFor\): timed out after 35 ms: target "toggle" expected checked true, got false/);
  assert.deepEqual(calls, [["advance", 32], ["advance", 3]]);
});
