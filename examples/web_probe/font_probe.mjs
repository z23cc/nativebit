const canvas = document.querySelector("canvas");
const ctx = canvas.getContext("2d");
const surface = document.querySelector("#surface");
const mirror = document.querySelector("#mirror");
const textarea = document.querySelector("#fallback");

function check(condition, reason) {
  if (!condition) throw new Error(reason);
}

function same(actual, expected, reason) {
  check(JSON.stringify(actual) === JSON.stringify(expected),
    `${reason}: ${JSON.stringify(actual)} != ${JSON.stringify(expected)}`);
}

const families = ["monospace", "ProbeArial", "ProbeTimes"];
const shapes = new Map();
const candidates = [];
const published = [];
const fonts = [];
const epochBumps = [];
const pendingInput = [];
const events = { EditContext: [], textarea: [] };
let accepted = null;
let wasm;
let insideSubmit;
let hitPoint = [20, 24];
let composing = false;

const editContext = typeof EditContext === "function" ? new EditContext() : null;
const eventTypes = [
  "textupdate", "textformatupdate", "compositionstart", "compositionupdate",
  "compositionend", "beforeinput", "input",
];

function logEvents(path, target) {
  for (const type of eventTypes) {
    target.addEventListener(type, event => {
      events[path].push({
        type,
        trusted: event.isTrusted,
        text: event.text ?? event.data,
        inputType: event.inputType,
        composing: event.isComposing,
      });
    });
  }
}

if (editContext) {
  surface.editContext = editContext;
  logEvents("EditContext", surface);
  logEvents("EditContext", editContext);
  editContext.addEventListener("compositionstart", () => { composing = true; });
  editContext.addEventListener("textupdate", event => {
    if (composing) pendingInput.push([1, event.text, event.updateRangeStart]);
  });
  editContext.addEventListener("compositionend", () => {
    pendingInput.push([2, ""]);
    composing = false;
  });
}
logEvents("textarea", textarea);

let nextShapeId = 1;
function shape(text, size, epoch) {
  ctx.font = `${size}px ${families[epoch]}`;
  const m = ctx.measureText(text);
  const stops = [0];
  let offset = 0;
  for (const character of text) {
    offset += character.length;
    stops[offset] = ctx.measureText(text.slice(0, offset)).width;
  }
  const id = nextShapeId++;
  shapes.set(id, Object.freeze({
    epoch, text, font: ctx.font,
    metrics: Object.freeze([
      m.width, m.fontBoundingBoxAscent, m.fontBoundingBoxDescent, m.actualBoundingBoxLeft,
      m.actualBoundingBoxAscent, m.actualBoundingBoxRight, m.actualBoundingBoxDescent,
    ]),
    stops: Object.freeze(stops),
  }));
  return id;
}

function caret(id, offset) {
  return shapes.get(id)?.stops[offset] ?? NaN;
}

function hit(id, x) {
  const entry = shapes.get(id);
  if (!entry) return -1;
  let closest = 0;
  entry.stops.forEach((stop, offset) => {
    if (Math.abs(stop - x) < Math.abs(entry.stops[closest] - x)) closest = offset;
  });
  return closest;
}

function query() {
  return {
    accepted,
    hit: wasm.accepted_hit(...hitPoint) === 1,
    axFrame: wasm.accepted_ax_frame(),
    mirror: mirror.hidden ? null : {
      role: mirror.getAttribute("role"),
      label: mirror.getAttribute("aria-label"),
      value: mirror.textContent,
      generation: Number(mirror.dataset.generation),
      bounds: [mirror.offsetLeft, mirror.offsetTop, mirror.offsetWidth, mirror.offsetHeight],
    },
  };
}

function candidate(frame, id, epoch, width) {
  const previous = query();
  same(previous, insideSubmit, "candidate leaked geometry, accepted hit, ARIA or IME");
  same(wasm.font_step(0, "", false), -1, "reentrant step");
  check(shapes.get(id).epoch === epoch, "candidate did not use Canvas TextLayoutPort");
  candidates.push({ frame, id, epoch, width, previous: previous.accepted?.generation ?? -1 });
}

function publish(generation, frame, id, epoch, x, y, w, h, label, value,
                 caretOffset, imeX, imeY, imeW, imeH, marked, session, discard) {
  check(candidates.at(-1).id === id && candidates.at(-1).frame === frame,
    "Accepted snapshot differs from submitted candidate");
  check(wasm.accepted_ax_frame() === frame, "AX and geometry use different frames");
  if (accepted && epoch !== accepted.epoch) epochBumps.push(epoch);
  const box = [x, y, w, h];
  const ime = [imeX, imeY, imeW, imeH];
  const bounds = new DOMRect(...ime);
  const record = shapes.get(id);
  check(record?.epoch === epoch && record.text === value, "missing browser shape for Accepted");
  check(wasm.accepted_hit(x + 1, y + 1) === 1 && wasm.accepted_hit(x + w + 1, y + 1) === 0,
    "accepted engine hit map does not match AX bounds");
  check(imeW > 0 && imeH > 0 && discard === 0, "invalid IME bounds or discard");

  ctx.clearRect(0, 0, canvas.width, canvas.height);
  ctx.font = record.font;
  ctx.fillText(value, x + 4, y + 4 + record.metrics[1]);
  mirror.hidden = false;
  mirror.textContent = value;
  mirror.setAttribute("aria-label", label);
  mirror.dataset.generation = generation;
  Object.assign(mirror.style, { left: `${x}px`, top: `${y}px`, width: `${w}px`, height: `${h}px` });
  if (generation === 0 && editContext) {
    editContext.updateText(0, 0, value);
    editContext.updateSelection(caretOffset, caretOffset);
  }
  editContext?.updateControlBounds(new DOMRect(...box));
  editContext?.updateSelectionBounds(bounds);
  Object.assign(textarea.style, { left: `${imeX}px`, top: `${imeY}px` });
  accepted = { generation, frame, id, epoch, box, label, value, caretOffset, ime,
    marked: Boolean(marked), session, discard };
  published.push(accepted);
}

function step(kind = 0, text = "", retry = false) {
  insideSubmit = query();
  const result = wasm.font_step(kind, text, retry);
  if (result !== 1) same(query(), insideSubmit, "unaccepted step published state");
  return result;
}

function requestFont(epoch, names) {
  const src = names.map(name => `local("${name}")`).join(", ");
  const face = new FontFace(families[epoch], src);
  const loadingDone = new Promise(resolve => {
    function loadingDoneForFace(event) {
      if (!event.fontfaces.includes(face)) return;
      document.fonts.removeEventListener("loadingdone", loadingDoneForFace);
      check(face.status === "loaded", "FontFaceSet reported an unloaded face");
      fonts.push({ epoch, name: names[0], event: event.type });
      wasm.font_ready();
      resolve();
    }
    document.fonts.addEventListener("loadingdone", loadingDoneForFace);
  });
  document.fonts.add(face);
  return Promise.all([document.fonts.load(`24px "${families[epoch]}"`), loadingDone]);
}

async function boot() {
  await document.fonts.ready;
  check(document.fonts.check("24px monospace"), "system fallback is unavailable");
  const bytes = await (await fetch("./browser.wasm")).arrayBuffer();
  const module = await WebAssembly.compile(bytes, {
    builtins: ["js-string"], importedStringConstants: "_",
  });
  const { exports } = await WebAssembly.instantiate(module, { host: {
    shape, caret, hit, candidate, publish,
    metric: (id, index) => shapes.get(id).metrics[index],
    release: id => { if (id !== accepted?.id) shapes.delete(id); },
  } });
  wasm = exports;
  wasm.font_init();
  check(!accepted && mirror.hidden, "editable geometry before first Accepted");
  same(step(), 1, "first step must synchronously accept a fallback frame");
  const first = accepted;
  same([first.generation, first.epoch, first.value, first.caretOffset], [0, 0, "WWWWi", 5],
    "fallback Accepted");
  check(shapes.get(first.id).font.endsWith("monospace") && fonts.length === 0,
    "first shape must use ready system fallback");

  const oldShape = JSON.stringify(shapes.get(first.id));
  await requestFont(1, ["Arial", "Liberation Sans", "DejaVu Sans", "Noto Sans"]);
  same(query().accepted, first, "loadingdone published before step");
  hitPoint = [first.box[0] + first.box[2] + 1, first.box[1] + 4];
  const before = query();
  same(step(0, "", true), 2, "exercise Retry after NeedReshape");
  same(query(), before, "retry published an epoch");
  same(JSON.stringify(shapes.get(first.id)), oldShape, "old shape mutated during reshape");
  check(candidates.at(-1).id !== first.id && candidates.at(-1).epoch === 1, "no new shape");
  same(step(), 1, "first Accepted after font load");
  same([accepted.generation, accepted.epoch, epochBumps.length], [1, 1, 1], "single epoch bump");
  check(accepted.id !== first.id && accepted.ime[0] !== first.ime[0] &&
    accepted.box[2] !== first.box[2] && query().hit !== before.hit,
    "font transition must change geometry, engine hit and IME bounds");
  same(query().mirror.generation, 1, "ARIA mirror generation");
  same(JSON.stringify(shapes.get(first.id)), oldShape, "first shape changed after Accepted");
}

function focus(path) {
  if (path === "EditContext") surface.focus();
  else textarea.focus();
}

async function duringComposition() {
  const [kind, text, start] = pendingInput.shift() ?? [];
  same([kind, text, start], [1, "ni", accepted.caretOffset], "CDP marked text and range");
  same(step(kind, text), 1, "MarkedText acceptance");
  check(accepted.marked && accepted.epoch === 1 && accepted.value === "WWWWini",
    "runtime did not retain active MarkedText");
  const before = query();
  await requestFont(2, ["Times New Roman", "Liberation Serif", "DejaVu Serif", "Noto Serif"]);
  same(step(), 0, "active MarkedText must defer a font-only frame");
  same(query(), before, "font change leaked during active composition");
  same(epochBumps, [1], "epoch changed during active composition");
}

function afterComposition() {
  // Blink delivers the committed textupdate before compositionend. This fixture commits the same text.
  same(pendingInput.map(([kind, text]) => [kind, text]), [[1, "ni"], [2, ""]],
    "CDP commit and UnmarkText");
  pendingInput.length = 0;
  same(step(2), 1, "UnmarkText acceptance");
  same([accepted.epoch, accepted.marked], [1, false], "UnmarkText step must finish on old epoch");
  same(step(), 1, "first non-reentrant step after UnmarkText");
  same([accepted.epoch, accepted.marked, accepted.discard, accepted.value],
    [2, false, 0, "WWWWini"], "deferred epoch settlement");
  check(published.every(snapshot => snapshot.session === accepted.session), "IME session changed");
  same(epochBumps, [1, 2], "expected one bump per distinct font load");
}

function finish() {
  for (const [path, trace] of Object.entries(events)) {
    check(trace.some(event => event.trusted), `${path} did not produce trusted CDP input`);
    const types = trace.map(event => event.type);
    check(types.includes("compositionstart") && types.includes("compositionend"), `${path} composition boundary`);
    check(types.includes(path === "EditContext" ? "textupdate" : "input"), `${path} text delivery`);
  }
  check(textarea.value === "ni", "textarea did not retain the CDP commit");
  return { editContext: Boolean(editContext), fonts, epochBumps, candidates, published, events };
}

globalThis.probe = { ready: boot(), focus, duringComposition, afterComposition, finish };
