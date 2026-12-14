const FRAME_MS = 32;
const MAX_WAIT_MS = 10_000;
const DEFAULT_WAIT_MS = 2_000;
const CANVAS_TIMEOUT_MS = 1_000;

const isRecord = value => value !== null && typeof value === "object" &&
  [Object.prototype, null].includes(Object.getPrototypeOf(value));
const isString = value => typeof value === "string";
const nonempty = value => isString(value) && value.trim().length > 0;
const isBoolean = value => typeof value === "boolean";
const isOffset = value => Number.isSafeInteger(value) && value >= 0;
const isDuration = value => isOffset(value) && value <= MAX_WAIT_MS;
const isSelection = value => value === null ||
  (Array.isArray(value) && value.length === 2 && isOffset(value[0]) && isOffset(value[1]));
const isSelector = value => nonempty(value) ||
  (isRecord(value) && Object.keys(value).length > 0 &&
    Object.entries(value).every(([key, part]) => ["role", "label"].includes(key) && nonempty(part)));

const predicates = {
  text: isString, focused: isBoolean, value: isString, selection: isSelection,
  disabled: isBoolean, checked: isBoolean, selected: isBoolean,
  visible: isBoolean, inViewport: isBoolean,
};
const fields = {
  click: { target: isSelector },
  fill: { target: isSelector, text: isString, value: isString },
  type: { target: isSelector, text: isString },
  key: { key: nonempty },
  invoke: { id: nonempty },
  scroll: { target: isSelector, deltaX: Number.isFinite, deltaY: Number.isFinite },
  drag: { from: isSelector, to: isSelector },
  waitFor: { target: isSelector, ...predicates, timeoutMs: isDuration },
  assert: { target: isSelector, ...predicates },
  snapshot: { name: value => isString(value) && /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/.test(value) },
  wait: { ms: isDuration },
};
const required = {
  click: ["target"], fill: [], type: ["text"], key: ["key"], scroll: ["target"],
  drag: ["from", "to"], waitFor: [], assert: [], snapshot: ["name"], wait: ["ms"], invoke: ["id"],
};

export function validateSteps(steps) {
  if (!Array.isArray(steps)) throw new TypeError("Expected an array of UI steps");
  for (const [index, step] of steps.entries()) {
    const fail = detail => { throw new TypeError(`Step ${index + 1}: ${detail}`); };
    if (!isRecord(step) || !isString(step.action) || !Object.hasOwn(fields, step.action)) {
      fail("unknown or missing action");
    }
    const schema = fields[step.action];
    for (const [key, value] of Object.entries(step)) {
      if (key === "action") continue;
      if (!Object.hasOwn(schema, key)) fail(`unexpected ${key} for ${step.action}`);
      if (!schema[key](value)) {
        const hint = key === "ms" || key === "timeoutMs" ? ` (expected 0–${MAX_WAIT_MS} ms)` : "";
        fail(`invalid ${key} for ${step.action}${hint}`);
      }
    }
    for (const key of required[step.action]) {
      if (!Object.hasOwn(step, key)) fail(`${step.action} requires ${key}`);
    }
    if (step.action === "fill" && (step.text === undefined) === (step.value === undefined)) {
      fail("fill requires exactly one of text or value");
    }
    if (step.action === "scroll" && step.deltaX === undefined && step.deltaY === undefined) {
      fail("scroll requires deltaX or deltaY");
    }
    if (["waitFor", "assert"].includes(step.action) && step.target === undefined &&
        (step.text === undefined || Object.keys(predicates).some(key => key !== "text" && key in step))) {
      fail(`${step.action} requires a target or a tree-wide text match`);
    }
  }
}

function findNode(tree, target, optional = false) {
  const matches = tree.nodes.filter(node => isString(target)
    ? [node.id, node.nbId, node.label].includes(target)
    : Object.entries(target).every(([key, value]) => node[key] === value));
  const selector = JSON.stringify(target);
  if (matches.length > 1) {
    throw new Error(`ambiguous target ${selector} matched ${matches.map(node => node.id).join(", ")}`);
  }
  if (!matches.length && !optional) throw new Error(`target ${selector} not found`);
  return matches[0];
}

function visible(node) {
  return node.visible !== false && !node.hidden && node.bounds?.width > 0 && node.bounds.height > 0;
}

export async function canvasViewport(page) {
  const box = await page.locator("canvas").boundingBox({ timeout: CANVAS_TIMEOUT_MS });
  if (!box) return null;
  const viewport = page.viewportSize() ?? await page.evaluate(() => ({
    width: window.innerWidth, height: window.innerHeight,
  }));
  const x = Math.max(0, -box.x);
  const y = Math.max(0, -box.y);
  return {
    box, x, y,
    width: Math.max(0, Math.min(box.width, viewport.width - box.x) - x),
    height: Math.max(0, Math.min(box.height, viewport.height - box.y) - y),
  };
}

function hitPoint(node, surface) {
  if (!surface || !visible(node)) return null;
  const { box, x, y, width, height } = surface;
  const bounds = node.bounds;
  const left = Math.max(x, bounds.x);
  const top = Math.max(y, bounds.y);
  const right = Math.min(x + width, bounds.x + bounds.width);
  const bottom = Math.min(y + height, bounds.y + bounds.height);
  return right > left && bottom > top ? [box.x + (left + right) / 2, box.y + (top + bottom) / 2] : null;
}

async function pointFor(page, node) {
  const point = hitPoint(node, await canvasViewport(page));
  if (!point) throw new Error(`target ${JSON.stringify(node.id)} is outside the visible canvas`);
  return point;
}

function isFocused(tree, node) {
  return tree.focused === undefined ? node.focused === true : tree.focused === node.id;
}

function hasText(node, text) {
  return [node.text, node.label, node.value].includes(text);
}

async function mismatch(step, page, tree) {
  if (step.target === undefined) {
    return tree.nodes.some(node => hasText(node, step.text))
      ? null : `text ${JSON.stringify(step.text)} not found in tree`;
  }
  const node = findNode(tree, step.target, true);
  const target = JSON.stringify(step.target);
  if (!node) return `target ${target} not found`;
  for (const key of Object.keys(predicates)) {
    if (!Object.hasOwn(step, key)) continue;
    const expected = step[key];
    let actual = node[key];
    let matches;
    switch (key) {
      case "text":
        matches = hasText(node, expected);
        actual = node.text ?? node.label;
        break;
      case "focused":
        actual = isFocused(tree, node);
        break;
      case "visible":
        actual = visible(node);
        break;
      case "inViewport":
        actual = Boolean(hitPoint(node, await canvasViewport(page)));
        break;
      case "selection":
        matches = expected === null ? actual === null
          : actual?.[0] === expected[0] && actual?.[1] === expected[1];
        break;
    }
    if (!(matches ?? (actual === expected))) {
      return `target ${target} expected ${key} ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`;
    }
  }
  return null;
}

async function check(step, { page, readTree, advance }) {
  const timeout = step.action === "waitFor" ? step.timeoutMs ?? DEFAULT_WAIT_MS : 0;
  let elapsed = 0;
  for (;;) {
    const problem = await mismatch(step, page, await readTree());
    if (!problem) return;
    if (elapsed >= timeout) {
      throw new Error(step.action === "waitFor" ? `timed out after ${timeout} ms: ${problem}` : problem);
    }
    const tick = Math.min(FRAME_MS, timeout - elapsed);
    await advance(tick);
    elapsed += tick;
  }
}

function requireEditor(node) {
  if (!node || !["textbox", "searchbox"].includes(node.role) || node.disabled || node.readOnly) {
    throw new Error("expected an enabled editable textbox");
  }
}

async function edit(step, { page, readTree, advance }) {
  const tree = await readTree();
  const node = step.target === undefined ? tree.nodes.find(n => isFocused(tree, n))
    : findNode(tree, step.target);
  requireEditor(node);
  if (!isFocused(tree, node)) {
    await page.mouse.click(...await pointFor(page, node));
    await advance(FRAME_MS);
    const focused = await readTree();
    const editor = focused.nodes.find(n => n.id === node.id && isFocused(focused, n));
    if (!editor) throw new Error(`target ${JSON.stringify(node.id)} did not receive editor focus`);
    requireEditor(editor);
  }
  const text = step.text ?? step.value;
  if (step.action === "fill") {
    const modifier = await page.evaluate(() =>
      /Mac|iPhone|iPad|iPod/i.test(navigator.userAgentData?.platform || navigator.platform)
        ? "Meta" : "Control");
    await page.keyboard.press(`${modifier}+a`);
    await advance(FRAME_MS);
    if (text === "") await page.keyboard.press("Backspace");
  }
  if (text !== "") await page.keyboard.insertText(text);
}

async function drag(step, { page, readTree, advance }) {
  const tree = await readTree();
  const from = findNode(tree, step.from);
  const to = findNode(tree, step.to);
  const start = await pointFor(page, from);
  const end = await pointFor(page, to);
  await page.mouse.move(...start);
  await page.mouse.down();
  try {
    await advance(FRAME_MS);
    await page.mouse.move(...end, { steps: 8 });
    await advance(FRAME_MS);
  } finally {
    await page.mouse.up();
  }
}

async function execute(step, context) {
  const { page, readTree, advance, snapshot, invokeAction } = context;
  switch (step.action) {
    case "assert":
    case "waitFor":
      return check(step, context);
    case "wait":
      return advance(step.ms);
    case "snapshot":
      return snapshot(step.name);
    case "invoke":
      if (!invokeAction) throw new Error("Action invocation is unavailable");
      await invokeAction(step.id);
      break;
    case "click": {
      const node = findNode(await readTree(), step.target);
      if (node.disabled) throw new Error(`target ${JSON.stringify(step.target)} is disabled`);
      await page.mouse.click(...await pointFor(page, node));
      break;
    }
    case "scroll": {
      const node = findNode(await readTree(), step.target);
      await page.mouse.move(...await pointFor(page, node));
      await page.mouse.wheel(step.deltaX ?? 0, step.deltaY ?? 0);
      break;
    }
    case "drag":
      await drag(step, context);
      break;
    case "key":
      await page.locator("canvas").evaluate(canvas => {
        const { ownerDocument } = canvas;
        if (!ownerDocument.activeElement || ownerDocument.activeElement === ownerDocument.body) {
          canvas.focus({ preventScroll: true });
        }
      }, undefined, { timeout: CANVAS_TIMEOUT_MS });
      await page.keyboard.press(step.key);
      break;
    case "fill":
    case "type":
      await edit(step, context);
      break;
  }
  await advance(FRAME_MS);
}

export async function runSteps(steps, { page, readTree, advance, snapshot, invokeAction, onStep }) {
  validateSteps(steps);
  const context = { page, readTree, advance, snapshot, invokeAction };
  for (const [index, step] of steps.entries()) {
    try {
      await onStep?.(index, step);
      await execute(step, context);
    } catch (error) {
      throw new Error(`Step ${index + 1} (${step.action}): ${error.message}`, { cause: error });
    }
  }
}
