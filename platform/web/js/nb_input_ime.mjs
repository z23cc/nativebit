import { keyCode, modifiers } from "./nb_wire.mjs";

const copyFailure = error => error?.name === "NotAllowedError" ? 1 : 2;

// Invoke writeText in the caller's gesture. Only its result is asynchronous.
export function startClipboardWrite(navigator, text, finish) {
  let written;
  try {
    const clipboard = navigator.clipboard;
    if (!clipboard?.writeText) return 2;
    written = Promise.resolve(clipboard.writeText(text));
  } catch (error) {
    return copyFailure(error);
  }
  written.then(() => 0, copyFailure).then(finish);
  return -1;
}

// By `CursorKind::code`.
const CURSORS = ["default", "text", "pointer", "crosshair", "grab", "grabbing", "ew-resize",
  "ns-resize", "nwse-resize", "nesw-resize", "col-resize", "row-resize", "not-allowed", "copy",
  "alias", "context-menu"];
const POINTER = "nb_wb_push_pointer";
const SCROLL = "nb_wb_push_scroll";
const KEY = "nb_wb_push_key";
const MARKED = "nb_wb_push_ime_marked";
const COMMIT = "nb_wb_push_ime_commit";
const UNMARK = "nb_wb_push_ime_unmark";
const PASTE = "nb_wb_push_paste";
const CLIP = "nb_wb_push_clip";
// `@signal.max_clip_html`: a longer one is not worth its copy into Wasm.
const MAX_HTML = 2000000;
const UNKNOWN_KEY = 0x100;
// What a push that returns its key tier reports for a keymap hit, and for a
// chord queued behind a frame in flight that the accepted keymap matches.
const KEYMAP_TIER = 5;
// The field with the focus took it as one of the clipboard.
const FIELD_TIER = 3;
const QUEUED_TIER = 8;
const QUEUED_KEYMAP_TIER = 9;
// Nothing took the key.
const UNHANDLED_TIER = 7;
const TOUCH_SLOP_PT = 8;
const INPUT_KEY_CODES = {
  deleteContentBackward: "Backspace",
  deleteContentForward: "Delete",
  deleteWordBackward: "Backspace",
  deleteWordForward: "Delete",
  insertLineBreak: "Enter",
  insertParagraph: "Enter",
  historyUndo: "KeyZ",
  historyRedo: "KeyZ",
};

function clamp(value, max) {
  return Math.max(0, Math.min(value, max));
}

export function createInput(canvas, send, {
  mirror = null, forceTextarea = false, pasteWhileImeInactive = false, scriptKeymap = false,
  takesClip = () => false, pasteImage,
} = {}) {
  const document = canvas.ownerDocument;
  const view = document.defaultView ?? globalThis;
  const nav = view.navigator;
  const EditContext = view.EditContext;
  const mobile = nav?.userAgentData?.mobile || /Android|iPhone|iPad|iPod/.test(nav?.userAgent ?? "") ||
    (nav?.platform === "MacIntel" && nav.maxTouchPoints > 1);
  const oldTabIndex = canvas.tabIndex;
  const oldTouchAction = canvas.style.touchAction;
  const oldCursor = canvas.style.cursor;
  const listeners = [];
  const contextListeners = [];
  let editContext = null;
  let textarea = null;
  // The mirrored node of the field with the focus. It has the DOM focus and takes the text. Without
  // one, as before the first frame, that is the canvas, or `textarea` where there is no EditContext.
  let field = null, mirrored = null, fieldStyle = "", placed = "";
  const fieldListeners = [];
  // The field a reader has left, until the mirror moves the DOM focus on.
  let left = null;
  // Whether the DOM focus came to the mirror by itself, and did not follow from the canvas.
  let reading = false, moving = false;
  let model = { text: "", start: 0, end: 0, lo: 0, hi: 0 };
  // The browser has edited its copy of the text since the runtime last wrote it.
  let edited = false;
  let active = false;
  let session = 0;
  let disposed = false;
  let zoomWheel = false;
  let resetting = false;
  let geometry = null;
  let composition = null;
  let textareaCommit = null;
  // The text and the selection the browser's next edit starts from.
  let baseline = { text: "", start: 0, end: 0 };
  let pointer = null, thumb, plane, nativeFocused, fingers;
  let nextSeq = 0;
  // Whether the last key asked for a paste without formatting.
  let barePaste = false;
  let syncInput, pendingFocus = false;

  function settleFocus() {
    if (!syncInput || composition) return;
    const rc = syncInput();
    if (rc < 0) throw new Error("Web input sync refused (" + rc + ")");
    pendingFocus = rc === 1;
  }

  function push(name, ...args) {
    const result = send(name, ...args);
    if ((name === "nb_wb_push_window_focus" && args[0] === 1) ||
        (name === POINTER && args[2] === 0) || name === "nb_wb_view_input" ||
        (name === KEY && args[0] === keyCode("Tab") && args[2] !== 1) ||
        (name === "nb_wb_push_ax_action" && (args[0] === 1 || args[0] === 2))) {
      pendingFocus = true;
      settleFocus();
    }
    return result;
  }

  function on(target, type, handler, options, registered = listeners) {
    target.addEventListener(type, handler, options);
    registered.push(() => target.removeEventListener(type, handler, options));
  }

  function point(event, rect = canvas.getBoundingClientRect()) {
    return [event.clientX - rect.left, event.clientY - rect.top];
  }

  const focusTarget = () => field ?? (active && textarea ? textarea : canvas);
  function focus() {
    moving = true;
    try { focusTarget().focus({ preventScroll: true }); }
    finally { moving = false; }
  }

  // Makes the mirrored node of the focused field the element that takes text. `moved` when the
  // runtime's focus did: then the DOM focus follows from any node of the mirror.
  function takeField(moved) {
    if (composition) return;
    const next = (session && mirrored?.find(model.lo, model.hi)) || null;
    const old = field, focused = document.activeElement;
    if (next !== old) {
      for (const remove of fieldListeners.splice(0)) remove();
      if (old && !editContext) {
        old.style.cssText = fieldStyle;
        old.readOnly = old.getAttribute("aria-readonly") === "true";
      }
      field = next;
      placed = fieldStyle = field?.style.cssText ?? "";
      // Native form inputs cannot host an EditContext. Other fields keep it.
      if (field?.nodeName === "INPUT") {
        if (editContext) detachEditContext();
      } else if (editContext) hostContext();
      else if (!textarea) attachEditContext();
      if (field) listenText(field, fieldListeners);
    }
    if (field && !editContext) field.readOnly = !active && !secret();
    if (field) left = null;
    else if (reading && old && focused === old) left = old;
    if (left) return;
    if (focused === canvas || (textarea && focused === textarea) || (old && focused === old) ||
        (moved && field && mirrored.owns(focused))) {
      if (focused !== focusTarget()) focus();
    }
  }

  // A secret is a password input. The browser takes the keys of a phone for it, and never edits it.
  const secret = () => session !== 0 && !active && field?.type === "password";
  function typeSecret(text) {
    if (text) push(KEY, UNKNOWN_KEY, 0, 0, 0, "", text);
    mirrorModel();
  }

  function sendMarked(text, first, selectionStart, selectionEnd) {
    const edit = composition;
    const start = clamp(selectionStart - first, text.length);
    const end = clamp(selectionEnd - first, text.length);
    const selected = edit.format;
    const clauseStart = selected ? clamp(selected.rangeStart - first, text.length) : 0;
    const clauseEnd = selected ? clamp(selected.rangeEnd - first, text.length) : text.length;
    const clauseLength = Math.max(0, clauseEnd - clauseStart);
    const mark = [text, start, Math.max(0, end - start), clauseStart, clauseLength,
      selected && clauseLength > 0 ? 1 : 0];
    if (!edit.mark?.every((value, i) => value === mark[i]) && (text || edit.mark)) {
      edit.mark = mark;
      push(MARKED, ...mark);
    }
  }

  function startComposition() {
    if (active && !resetting) {
      textareaCommit = null;
      composition = { session, range: null, format: null, mark: null };
    }
  }

  function finishComposition(text) {
    if (!composition || resetting) return;
    const owner = composition.session;
    const marked = composition.mark?.[0];
    composition = null;
    edited = true;
    if (session === owner) {
      if (text || marked) push(COMMIT, text);
      else push(UNMARK);
    }
    if (pendingFocus) settleFocus();
  }

  function rect(x, y, width, height) {
    return new view.DOMRect(x, y, width, height);
  }

  function caretBounds() {
    const bounds = canvas.getBoundingClientRect();
    if (!geometry) return rect(bounds.left, bounds.top, 0, 0);
    const { x, y, w, h } = geometry;
    return rect(bounds.left + x, bounds.top + y, w, h);
  }

  function positionIme() {
    if (editContext) {
      const bounds = (field ?? canvas).getBoundingClientRect();
      editContext.updateControlBounds(rect(bounds.left, bounds.top, bounds.width, bounds.height));
      editContext.updateSelectionBounds(caretBounds());
    } else if (field) {
      if (field.style.cssText !== placed) placed = fieldStyle = field.style.cssText;
      if (!geometry) return;
      // Its text has no width and no height, so the padding alone places the caret.
      const caret = caretBounds(), box = field.getBoundingClientRect();
      const left = clamp(caret.x - box.left, box.width);
      field.style.paddingLeft = `${left}px`;
      if (mobile) field.style.paddingRight = `${box.width - left}px`;
      field.style.paddingTop = `${clamp(caret.y + caret.height - box.top, box.height)}px`;
      placed = field.style.cssText;
    } else {
      const caret = caretBounds();
      textarea.style.left = `${caret.x}px`;
      textarea.style.top = `${caret.y + caret.height}px`;
    }
  }

  function updateContextMark() {
    const range = composition.range;
    if (range) sendMarked(range.text, range.start, range.selectionStart, range.selectionEnd);
  }

  let contextHost = null;
  function hostContext() {
    const next = field ?? canvas;
    if (contextHost && contextHost !== next) contextHost.editContext = null;
    contextHost = next;
    next.editContext = editContext;
  }

  function attachEditContext() {
    const context = new EditContext();
    editContext = context;
    hostContext();
    const listen = (type, handler) => on(context, type, handler, undefined, contextListeners);
    listen("compositionstart", startComposition);
    listen("compositionend", () => finishComposition(composition?.range?.text ?? ""));
    listen("textupdate", event => {
      edited = true;
      if (!active || resetting) return;
      const start = event.updateRangeStart;
      const end = event.updateRangeEnd;
      if (!composition) {
        if (event.text || end > start) push(COMMIT, event.text);
        return;
      }
      const previous = composition.range;
      // A textupdate can replace only part of the composition.
      const prefix = previous?.text.slice(0, Math.max(0, start - previous.start)) ?? "";
      const suffix = previous?.text.slice(Math.max(0, end - previous.start)) ?? "";
      composition.range = {
        start: previous ? Math.min(start, previous.start) : start,
        text: prefix + event.text + suffix,
        selectionStart: event.selectionStart,
        selectionEnd: event.selectionEnd,
      };
      updateContextMark();
    });
    listen("textformatupdate", event => {
      if (!composition || resetting) return;
      composition.format = event.getTextFormats().find(format => format.underlineThickness === "thick");
      updateContextMark();
    });
    listen("characterboundsupdate", event => {
      // The ABI publishes a caret rectangle only, so use it for the requested characters.
      const bounds = caretBounds();
      const count = event.rangeEnd - event.rangeStart;
      if (count > 0) context.updateCharacterBounds(event.rangeStart, Array(count).fill(bounds));
    });
  }

  function detachEditContext() {
    for (const remove of contextListeners.splice(0)) remove();
    contextHost.editContext = contextHost = null;
    editContext = null;
  }

  function resetComposition() {
    textareaCommit = null;
    if (!composition) return;
    resetting = true;
    composition = null;
    if (editContext) {
      detachEditContext();
      attachEditContext();
    } else {
      const el = field ?? textarea;
      if (document.activeElement === el) {
        el.blur();
        moving = true;
        el.focus({ preventScroll: true });
        moving = false;
      }
    }
    resetting = false;
  }

  function mirrorModel() {
    edited = false;
    const { text, start, end } = active || field ? model : { text: "", start: 0, end: 0 };
    if (editContext) {
      if (editContext.text !== text) editContext.updateText(0, editContext.text.length, text);
      if (editContext.selectionStart !== start || editContext.selectionEnd !== end) {
        editContext.updateSelection(start, end);
      }
      // An EditContext tells a reader nothing, and the browser edits no text of its element. So the
      // text and the selection of the node are written here too.
      if (!field) return;
      const node = field.firstChild, selection = view.getSelection?.();
      if (node.data !== text) node.data = text;
      if (document.activeElement === field && selection && (selection.anchorNode !== node ||
          selection.anchorOffset !== start || selection.focusOffset !== end)) {
        selection.setBaseAndExtent(node, start, node, end);
      }
    } else {
      const el = field ?? textarea;
      if (el.value !== text) el.value = text;
      if (el.selectionStart !== start || el.selectionEnd !== end) el.setSelectionRange(start, end);
      baseline = { text: el.value, start, end };
    }
  }

  const imports = {
    sync_ime_model(enabled, sessionId, _confirmedSeq, text, start, length, lo = 0, hi = 0) {
      const changed = session !== (sessionId >>> 0) || active !== Boolean(enabled);
      session = sessionId >>> 0;
      active = Boolean(enabled);
      model = { text, start, end: start + length, lo, hi };
      if (changed) {
        geometry = null;
        resetComposition();
      }
      takeField(changed);
      if (!composition) mirrorModel();
      if (changed) positionIme();
    },
    sync_ime_geometry(sessionId, caret, x, y, w, h, visible) {
      if (!active || session !== (sessionId >>> 0)) return;
      geometry = visible && caret >= 0 ? { x, y, w, h } : null;
      positionIme();
    },
    discard_ime(sessionId) {
      if (session !== (sessionId >>> 0)) return;
      resetComposition();
      geometry = null;
      positionIme();
    },
    set_cursor(kind) {
      canvas.style.cursor = CURSORS[kind] ?? "default";
      if (plane) plane.style.cursor = canvas.style.cursor;
    },
    clipboard_write(text, html) {
      if (html && copyRich(text, html)) return;
      nav?.clipboard?.writeText?.(text)?.catch(() => {});
    },
  };

  // A `ClipboardItem` is written anew by the browser on its way, which loses what is for our own
  // reader. The data of a copy event stays as it is. WebKit says `false` also when it took it, so
  // what counts is whether the event came.
  function copyRich(text, html) {
    let done = false;
    const fill = event => {
      event.stopImmediatePropagation();
      event.clipboardData.setData("text/plain", text);
      event.clipboardData.setData("text/html", html);
      event.preventDefault();
      done = true;
    };
    document.addEventListener("copy", fill, { capture: true });
    try { document.execCommand?.("copy"); } catch {}
    document.removeEventListener("copy", fill, { capture: true });
    return done;
  }

  // `target` is the node ({ lo, hi }) a key is for; without one it goes to the runtime's focus.
  function sendKey(event, phase, target) {
    let mods = modifiers(event);
    const { key } = event;
    const composing = !!(composition || event.isComposing || event.keyCode === 229 || key === "Process");
    // Synthetic key events, as an assistive technology sends them, can lack `code`.
    const code = event.code || (key === " " ? "Space" : key);
    const vk = keyCode(code);
    let unmodified = key && [...key].length === 1 ? key : "";
    // With scriptKeymap, AltGraph (Ctrl+Alt on Windows layouts) typing a
    // character is text, never a chord: it goes in as the character, without
    // Ctrl or Alt, and the browser types it.
    const altGraph = event.getModifierState?.("AltGraph");
    if (scriptKeymap && unmodified && !event.metaKey && altGraph) mods &= ~6;
    else if (mods & 10) {
      unmodified = scriptKeymap && event.shiftKey && code.startsWith("Digit")
        ? code.slice(-1) : unmodified.toLowerCase();
    }
    // Older entries and a Signal Retry cannot publish focus synchronously.
    // Keep a plain character in the ordered key queue, exactly once. IME,
    // dead keys, AltGr and shortcuts must retain their browser text path.
    const inline = pendingFocus && phase !== 1 && !composing && event.cancelable &&
      !(mods & 14) && !altGraph &&
      key?.length === 1;
    const tier = push(KEY, vk >= 0 ? vk : UNKNOWN_KEY, mods, phase, Number(composing),
      unmodified, inline ? key : "", ...(target ? [target.lo, target.hi] : []));
    if (inline && tier !== UNHANDLED_TIER) event.preventDefault();
    const shortcut = unmodified > "\x7f" && code.startsWith("Key")
      ? code.slice(-1).toLowerCase() : unmodified;
    barePaste = !!(mods & 10) && !!(mods & 1) && phase !== 1 && shortcut === "v";

    if (phase === 1 || composing) return;
    // The app's keymap took the key, or will once the frame in flight
    // settles: the browser must not act on it too.
    if (tier === KEYMAP_TIER || tier === QUEUED_KEYMAP_TIER || code === "Tab") {
      if (tier !== UNHANDLED_TIER) event.preventDefault();
      return;
    }
    // A field took it as a paste without formatting, or will, for which WebKit has no event.
    if (barePaste && (tier === FIELD_TIER || (tier === QUEUED_TIER && takesClip())) &&
      nav?.vendor?.startsWith("Apple")) {
      event.preventDefault();
      pasteText(true);
      return;
    }
    // A key nobody took is the browser's: it reloads the page or goes back in history. In a field
    // being edited here that is only a function key; any other would edit the browser's copy.
    const editing = active && !target;
    if (tier === UNHANDLED_TIER && (!editing || /^F\d+$/.test(code))) return;
    if (code === "Space" ? !editing : unmodified
      ? secret() || ((mods & 10) && !altGraph && /^[ackxyz]$/.test(shortcut))
      : vk >= 0 && key !== "Dead") event.preventDefault();
  }

  // A key can take the focus from its field, and then comes past the mirror as a key of any node.
  let lastKey = null;
  function keyDown(event, target) {
    if (event === lastKey) return;
    lastKey = event;
    textareaCommit = null;
    sendKey(event, event.repeat ? 2 : 0, target);
  }

  // Signal reserves a nonzero inactive session for a focused secret field.
  const canPaste = () => active || (pasteWhileImeInactive && session !== 0);

  function paste(event) {
    if (!canPaste()) return;
    event.preventDefault();
    textareaCommit = null;
    const clipboard = event.clipboardData;
    const at = session;
    if (active && !barePaste && pasteImage?.(clipboard, () => !disposed && active && session === at,
      () => pasteText(false))) return;
    const text = clipboard?.getData("text/plain");
    let html = takesClip() && clipboard?.getData("text/html") || "";
    if (html.length > MAX_HTML) html = "";
    if (text || html || clipboard?.types?.includes("text/plain")) {
      if (text || html) sendPaste(text ?? "", html, barePaste);
      return;
    }
    pasteText(barePaste);
  }

  function pasteText(bare) {
    const pasteSession = session;
    nav?.clipboard?.readText?.()?.then(value => {
      if (!disposed && session === pasteSession && canPaste() && value) sendPaste(value, "", bare);
    }).catch(() => {});
  }

  function sendPaste(text, html, bare) {
    if ((html || bare) && takesClip()) push(CLIP, text, html, Number(bare));
    else push(PASTE, text);
  }

  function inputCommand(event) {
    const code = INPUT_KEY_CODES[event.inputType];
    if (!code) return false;
    const word = event.inputType.startsWith("deleteWord");
    const history = event.inputType.startsWith("history");
    const mac = /Mac|iPhone|iPad|iPod/.test(nav?.platform ?? "");
    const mods = (word ? (mac ? 4 : 2) : 0) |
      (history ? (mac ? 8 : 2) : 0) | (event.inputType === "historyRedo" ? 1 : 0);
    push(KEY, keyCode(code), mods, 0, 0, history ? "z" : "", "");
    return true;
  }

  function duplicateTextareaCommit(event) {
    return event.inputType === "insertFromComposition" ||
      (textareaCommit !== null && event.data === textareaCommit.text);
  }

  // `stray` for one on a mirrored text that is not the field with the focus. The browser edits no
  // such text, but its undo names the element it edited last, whichever that was.
  function beforeInput(event, stray = false) {
    if (resetting || composition || event.isComposing || !event.cancelable) return;
    if (!active || (stray && !event.inputType?.startsWith("history"))) {
      event.preventDefault();
      if (!stray && secret() && !inputCommand(event) && event.inputType === "insertText") typeSecret(event.data);
      return;
    }
    if (duplicateTextareaCommit(event) || event.inputType === "insertFromPaste" || inputCommand(event)) {
      event.preventDefault();
    }
  }

  let commitTimer;
  function finishTextareaComposition(text) {
    if (!composition || resetting) return;
    const commit = { text };
    textareaCommit = commit;
    readBaseline();
    clearTimeout(commitTimer);
    commitTimer = setTimeout(() => {
      if (textareaCommit === commit) textareaCommit = null;
    }, 0);
    finishComposition(text);
  }

  function readBaseline() {
    const { value: text, selectionStart: start, selectionEnd: end } = field ?? textarea;
    baseline = { text, start, end };
  }

  // An element for text that the mirror shows. Where the browser edits an element of its own, the
  // text has no size, so that the caret is where `positionIme` puts it. A phone zooms in on small
  // text, so there each character has a line without height, and the caret is off by one at most.
  const useContext = !forceTextarea && !mobile && typeof EditContext === "function";
  const fieldCss = useContext ? "white-space:pre-wrap" :
    "box-sizing:border-box;margin:0;border:0;padding:0;outline:0;resize:none;overflow:hidden;" +
    (mobile ? "font-size:16px;line-height:0;white-space:pre-wrap;word-break:break-all" : "font-size:0;white-space:pre");
  function createField(password = false) {
    const el = document.createElement(useContext ? "div" : password ? "input" : "textarea");
    if (!useContext) Object.assign(el, { autocomplete: "off", spellcheck: false });
    if (!useContext && password) el.type = "password";
    return el;
  }

  function attachTextarea() {
    textarea = createField();
    textarea.tabIndex = -1;
    textarea.setAttribute("data-nb-ime", "");
    textarea.setAttribute("aria-hidden", "true");
    Object.assign(textarea.style, {
      position: "fixed", width: "0", height: "0", padding: "0", border: "0",
      opacity: "0", pointerEvents: "none", fontSize: "16px",
    });
    (canvas.parentNode ?? document.body).appendChild(textarea);
    listenText(textarea, listeners);
  }

  function listenText(el, registered) {
    const listen = (type, handler) => on(el, type, handler, undefined, registered);
    listen("keydown", event => keyDown(event));
    listen("keyup", event => sendKey(event, 1));
    listen("beforeinput", event => beforeInput(event));
    if (el === canvas || editContext) return;
    listen("compositionstart", startComposition);
    listen("compositionupdate", event => {
      if (!composition) return;
      const text = event.data ?? "";
      sendMarked(text, 0, text.length, text.length);
    });
    listen("compositionend", event => {
      if (secret()) return typeSecret(event.data);
      finishTextareaComposition(event.data ?? composition?.mark?.[0] ?? "");
    });
    listen("input", event => {
      edited = true;
      if (secret() && !event.isComposing && event.inputType !== "insertFromComposition") {
        // The browser filled it, or did not ask.
        const text = inserted(baseline, field.value);
        if (text === null && !inputCommand(event)) mirrored.setValue(model.lo, model.hi, field.value);
        typeSecret(text);
      }
      if (!active || resetting) return;
      const before = baseline;
      readBaseline();
      if (composition) {
        const text = event.data ?? composition.mark?.[0] ?? "";
        // Chromium can deliver a committed insertText without compositionend.
        if (event.inputType === "insertFromComposition" ||
            (event.inputType === "insertText" && event.isComposing === false)) {
          finishTextareaComposition(text);
        } else {
          sendMarked(text, 0, text.length, text.length);
        }
        return;
      }
      if (event.isComposing || duplicateTextareaCommit(event) ||
          event.inputType === "insertFromPaste" || inputCommand(event)) return;
      const text = inserted(before, baseline.text);
      if (text === null && field) mirrored.setValue(model.lo, model.hi, baseline.text);
      else if (text || event.data) push(COMMIT, text || event.data);
      else if (text === "" && before.end > before.start) push(COMMIT, "");
    });
  }

  // What took the place of the selection, or null for any other edit: one of an assistive
  // technology, a password manager or a correction.
  function inserted({ text, start, end }, after) {
    const tail = text.slice(end);
    return after.length >= start + tail.length && after.startsWith(text.slice(0, start)) &&
      after.endsWith(tail) ? after.slice(start, after.length - tail.length) : null;
  }

  if (useContext) attachEditContext();
  else attachTextarea();
  if (canvas.tabIndex < 0) canvas.tabIndex = 0;
  canvas.style.touchAction = "none";
  positionIme();

  listenText(canvas, listeners);
  // Chromium sends the paste of a canvas with an EditContext to where the selection of the page is,
  // mostly the body. On its way through the document it is seen once, wherever it goes.
  on(document, "paste", event => {
    const focused = document.activeElement;
    if (focused === canvas || (textarea && focused === textarea) || (field && focused === field)) paste(event);
  }, true);

  let hovered = false, outside = false;
  function leave() {
    outside = true;
    if (!pointer && hovered) {
      hovered = false;
      push(POINTER, -1, -1, 1, 0, 0, 0);
    }
  }

  if (view.addEventListener && document.addEventListener) {
    on(view, "resize", positionIme);
    on(view, "scroll", positionIme, true);
    const owns = el => el === canvas || (textarea && el === textarea) || mirror?.contains(el);
    let focused = Boolean(owns(document.activeElement)), blurred = false;
    function updateFocus(next) {
      next = Boolean(next && !blurred && !document.hidden);
      if (focused === next) return;
      focused = next;
      push("nb_wb_push_window_focus", Number(next));
    }
    // The browser chooses the next canvas. Enter its first or last stop
    // without synthesizing a key on pointer or programmatic focus.
    let tab;
    on(document, "keydown", e => {
      tab = e.key === "Tab" && !owns(e.target) ? Number(e.shiftKey) : undefined;
    }, true);
    on(document, "keyup", () => { tab = undefined; }, true);
    on(document, "focusin", e => {
      if (!moving && (e.target === canvas || mirrored?.owns(e.target))) reading = e.target !== canvas;
      const enter = tab;
      tab = undefined;
      updateFocus(owns(e.target));
      if (enter !== undefined && e.target === canvas && !moving)
        push(KEY, keyCode("Tab"), enter, 3, 0, "", "");
    }, { capture: true });
    on(document, "focusout", e => {
      if (!resetting && owns(e.target)) updateFocus(owns(e.relatedTarget));
    });
    on(view, "blur", () => { blurred = true; leave(); updateFocus(false); });
    on(view, "focus", () => { blurred = false; updateFocus(owns(document.activeElement)); });
    on(document, "visibilitychange", () => {
      if (document.hidden) leave();
      updateFocus(owns(document.activeElement));
    });
  }

  function pointerDown(event) {
    const button = event.button ?? 0;
    if (pointer || event.isPrimary === false || button < 0 || button > 4) return;
    thumb = null;
    const touch = event.pointerType === "touch";
    // A browser link needs its own mouse capture for native link drag.
    if (touch || !event.target?.href) {
      if (button < 3) event.preventDefault();
      try { (plane ?? canvas).setPointerCapture?.(event.pointerId); } catch {}
    }
    reading = false;
    const [x, y] = point(event);
    const seq = nextSeq = ((nextSeq + 1) >>> 0) || 1;
    // Down can transfer editor focus before a later Cancel. While editing, only
    // a confirmed tap may move the caret or end the current IME session.
    pointer = {
      id: event.pointerId, touch, button, initialX: x, initialY: y, x, y,
      deferDown: touch && (active || fingers?.axes),
      send: (x, y, phase, mods) => push(POINTER, x, y, phase, button, mods, seq),
      scroll: (dx, dy, phase, mods) => push(SCROLL, x, y, dx, dy, 1, phase, 0, mods),
    };
    if (!touch && button < 3) { hovered = true; outside = false; if (!nativeFocused?.()) focus(); }
    if (!pointer.deferDown && pointer.send(x, y, 0, modifiers(event)) === 1 && button >= 3) {
      thumb = button;
      event.preventDefault();
    }
  }

  function pointerMove(event) {
    const [x, y] = point(event);
    const mods = modifiers(event);
    if (event.pointerType !== "touch") {
      hovered = true;
      if (!pointer) push(POINTER, x, y, 1, 0, mods, 0);
    }
    if (!pointer || pointer.id !== event.pointerId) return;
    // Undecided until slop, then true for a scroll or false for a reserved drag.
    if (pointer.touch && pointer.scrolling == null &&
        Math.hypot(x - pointer.initialX, y - pointer.initialY) >= TOUCH_SLOP_PT) {
      pointer.scrolling = true;
      if (!pointer.deferDown) pointer.send(x, y, 3, mods);
      pointer.scroll(0, 0, 2, mods);
    }
    if (pointer.scrolling) {
      pointer.scroll(pointer.x - x, pointer.y - y, 3, mods);
    } else if (!pointer.deferDown) {
      pointer.send(x, y, 1, mods);
    }
    pointer.x = x;
    pointer.y = y;
  }

  function finishPointer(event, cancelled) {
    if (!pointer || pointer.id !== event.pointerId) return;
    const ended = pointer;
    if (ended.button === thumb) event.preventDefault();
    pointer = null;
    const rect = canvas.getBoundingClientRect();
    const [x, y] = point(event, rect);
    const mods = modifiers(event);
    if (ended.scrolling) {
      ended.scroll(0, 0, cancelled ? 5 : 4, mods);
    } else if (!ended.deferDown || !cancelled) {
      if (ended.touch && !cancelled && !nativeFocused?.()) focus();
      if (ended.deferDown) ended.send(ended.initialX, ended.initialY, 0, mods);
      ended.send(x, y, cancelled ? 3 : 2, mods);
    }
    if (ended.touch) ended.send(-1, -1, 1, mods);
    else if (outside || x < 0 || y < 0 || x >= rect.width || y >= rect.height) leave();
  }

  function bindPointers(target, handler) {
    if (handler) fingers = handler;
    on(target, "pointerenter", () => { outside = false; });
    for (const name of ["mouseup", "auxclick"]) on(target, name, event => {
      if (thumb === event.button) event.preventDefault();
    });
    for (const type of ["pointerdown", "pointermove", "pointerup", "pointercancel", "lostpointercapture"]) {
      on(target, type, e => {
        if (fingers?.(e, pointer, finishPointer, TOUCH_SLOP_PT)) return;
        if (type === "pointerdown") pointerDown(e);
        else if (type === "pointermove") pointerMove(e);
        else finishPointer(e, type !== "pointerup");
      });
    }
    on(target, "pointerleave", event => {
      if (event.pointerType !== "touch") leave();
    });
    on(target, "wheel", wheel, { passive: false });
    // Safari reports cumulative scale. Precise wheel zoom uses exp(-dy / 100).
    let last = 0;
    for (const type of ["gesturestart", "gesturechange", "gestureend"]) {
      on(target, type, event => {
        if (!zoomWheel) { last = 0; return; }
        event.preventDefault();
        if (type === "gestureend") { last = 0; return; }
        const scale = event.scale;
        if (!Number.isFinite(scale) || scale <= 0) return;
        if (type === "gesturechange" && last && scale !== last) {
          const [x, y] = point(event);
          push(SCROLL, x, y, 0, -100 * Math.log(scale / last), 1, 0, 0, 2);
        }
        last = scale;
      }, { passive: false });
    }
  }
  bindPointers(canvas);

  function wheel(event) {
    if (event.ctrlKey && !zoomWheel) return;
    const rect = canvas.getBoundingClientRect();
    const [x, y] = point(event, rect);
    const mode = event.deltaMode;
    const scale = size => mode === 1 ? 32 : mode === 2 ? size : 1;
    if (push(SCROLL, x, y, event.deltaX * scale(rect.width), event.deltaY * scale(rect.height), mode === 0 ? 1 : 0,
      0, 0, modifiers(event)) !== 0) event.preventDefault();
  }

  return {
    imports, push, keyDown, wheel, bindPointers, createField, fieldCss, beforeInput,
    /** `find(lo, hi)` is the element of a mirrored text, `owns(el)` tells a node of the mirror and
     *  `setValue(lo, hi, text)` sends a text that nobody typed. */
    bindMirror(port) { mirrored = port; this.replace = port.setValue; },
    /** Whether `el` is the field with the focus, whose text, selection and keys are handled here. */
    holds: el => field !== null && el === field,
    leaveBackward() { canvas.focus({preventScroll: true}); },
    get reading() { return reading; },
    get left() { return left; },
    /** After the mirror's nodes changed. `lost` when the field had the DOM focus before. */
    mirrorChanged(lost) {
      const old = field;
      left = null;
      takeField(false);
      if (!field) return;
      if (lost && document.activeElement !== field) focus();
      if (field !== old || field.style.cssText !== placed) positionIme();
      if (field !== old && !composition) mirrorModel();
    },
    historyCommand: event => active && event.inputType?.startsWith("history") && inputCommand(event),
    bindPlane(target, ownsFocus) { plane = target; nativeFocused = ownsFocus; bindPointers(target); },
    setFocusSync(fn) { syncInput = fn; },
    frameSettled() {
      pendingFocus = false;
      // A field can refuse what was typed. Its model is then what it was, and no one sends it.
      if (edited && !composition) mirrorModel();
    },
    // Ctrl+wheel, which is also how a trackpad pinch arrives, goes to the app and not to page zoom.
    captureZoom(on = true) { zoomWheel = on; },
    get editContext() { return editContext; },
    textarea,
    focus,
    dispose() {
      if (disposed) return;
      disposed = true;
      clearTimeout(commitTimer);
      composition = null;
      textareaCommit = null;
      for (const remove of [...listeners.splice(0), ...fieldListeners.splice(0)]) remove();
      if (editContext) detachEditContext();
      if (textarea) textarea.remove();
      canvas.tabIndex = oldTabIndex;
      canvas.style.touchAction = oldTouchAction;
      canvas.style.cursor = oldCursor;
    },
  };
}
