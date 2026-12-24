
// A large ArrayBuffer makes the FontFace constructor sanitize on the calling thread.
// Transfer it to one worker. Only a checked blob reaches the page's asynchronous URL loader.
function verify() {
  self.onmessage = async ({ data }) => {
    try {
      const { buffer, weight, high } = data;
      // WOFF directories do not expose fvar. The browser applies its axis limits.
      if (weight !== high && new Uint8Array(buffer)[0] !== 0x77) {
        const view = new DataView(buffer);
        const word = i => view.getUint16(i), long = i => view.getUint32(i);
        let covers = false;
        for (let i = 12; i < 12 + word(4) * 16; i += 16) {
          if (long(i) !== 0x66766172) continue; // fvar
          const table = long(i + 8), stride = word(table + 10);
          let axis = table + word(table + 4);
          if (stride < 20 || axis + stride * word(table + 8) > table + long(i + 12)) break;
          for (let n = word(table + 8); n; n--, axis += stride) {
            if (long(axis) === 0x77676874 && view.getInt32(axis + 4) <= weight * 65536 &&
                view.getInt32(axis + 12) >= high * 65536) covers = true;
          }
        }
        if (!covers) return self.postMessage([data.id, null]);
      }
      await new FontFace("check", buffer).load();
      self.postMessage([data.id, new Blob([buffer])]);
    } catch { self.postMessage([data.id, null]); }
  };
}

let serial = 0;
export function connectFonts({ shaper, wake, canvas }) {
  const fonts = canvas.ownerDocument.fonts, batches = new Map(), active = new Map();
  let bytes, worker, next = 0, base = 0;
  const pending = new Map(), queries = new Map();
  function reset() {
    worker?.terminate();
    worker = null;
    bytes = null;
    queries.clear();
    pending.clear();
    batches.clear();
    for (const faces of active.values()) for (const { face } of faces) if (face) fonts.delete(face);
    active.clear();
    base = 0;
  }
  function check(bytes, weight, high) {
    return new Promise((resolve, reject) => {
      if (!worker) {
        const source = URL.createObjectURL(new Blob(["(", verify.toString(), ")()"], {type:"text/javascript"}));
        try { worker = new Worker(source); } finally { URL.revokeObjectURL(source); }
        worker.onmessage = ({ data: [id, blob] }) => {
          pending.get(id)?.(blob);
          pending.delete(id);
        };
        worker.onerror = () => {
          worker.terminate();
          worker = null;
          for (const done of pending.values()) done(null);
          pending.clear();
        };
      }
      const buffer = bytes.buffer, id = ++next;
      worker.postMessage({ id, buffer, weight, high }, [buffer]);
      pending.set(id, blob => blob ? resolve(blob) : reject());
    });
  }
  async function load(bytes, name, weight, high, italic, settings) {
    if (name.startsWith("\x1f")) {
      return { list: name.slice(1).split("\x1f").map(n => JSON.stringify(n)).join(", ") + ", system-ui, sans-serif" };
    }
    const alias = "nb-app-face-" + ++serial;
    const url = name ? null : URL.createObjectURL(await check(bytes, weight, high));
    try {
      const src = name ? 'local("' + name.replace(/["\\\p{Cc}]/gu, "\\$&") + '")' : "url(" + url + ")";
      const features = [], axes = [], descriptors = {
        weight: weight === high ? String(weight) : weight + " " + high,
        style: italic ? "italic" : "normal",
      };
      const words = new Uint32Array(settings ? settings.split(",").map(Number) : []);
      const values = new Float32Array(words.buffer);
      for (let i = 0; i < words.length; i += 2) {
        const k = words[i], axis = k >>> 31;
        const tag = String.fromCharCode(k >>> 24 & 127, k >>> 16 & 255, k >>> 8 & 255, k & 255);
        // WebKit exposes the three CSS axes but no general variationSettings descriptor.
        if (axis && !("variationSettings" in FontFace.prototype)) {
          const value = values[i + 1];
          if (tag === "wdth") descriptors.stretch = Math.max(0.01, value) + "%";
          if (tag === "wght") descriptors.weight = String(Math.max(1, Math.min(1000, value)));
          if (tag === "slnt") descriptors.style = "oblique " + Math.max(-90, Math.min(90, -value)) + "deg";
        }
        (axis ? axes : features).push(JSON.stringify(tag) + " " + (axis ? values[i + 1] : words[i + 1]));
      }
      const face = new FontFace(alias, src, {
        featureSettings: features.join(",") || "normal", variationSettings: axes.join(",") || "normal",
        ...descriptors,
      });
      await face.load();
      return { face, weight, high, italic };
    } finally { if (url) URL.revokeObjectURL(url); }
  }
  shaper.appFamily = (slot, weight = 400, italic = 0) => {
    const faces = active.get(slot || base);
    if (!faces) return;
    if (faces[0].list) return faces[0].list;
    const distance = f => (f.italic === italic ? 0 : 1000) + Math.max(f.weight - weight, weight - f.high, 0);
    return faces.reduce((a, b) => distance(a) <= distance(b) ? a : b).face.family;
  };
  return { dispose: reset, imports: {
    font_clear: reset,
    font_query() {
      const id = ++next, win = canvas.ownerDocument.defaultView;
      queries.set(id, "?");
      const finish = data => { if (queries.has(id)) { queries.set(id, data); wake(); } };
      if (!win?.queryLocalFonts) finish("-");
      else (async () => {
        try {
          const fonts = await win.queryLocalFonts();
          const names = new Set(fonts.map(f => f.family).filter(s => s && !/[\t\r\n]/.test(s)));
          finish([...names].map(s => s + "\t" + s).join("\n") + "\n");
        } catch (e) { finish(["NotAllowedError","SecurityError"].includes(e.name) ? "!" : ""); }
      })();
      return id;
    },
    font_result(id, cancel) {
      const data = queries.get(id) ?? "";
      if (cancel || data !== "?") queries.delete(id);
      return data;
    },
    font_default(slot) { base = slot; },
    font_bytes(packed, length, at, total) {
      if (!at) bytes = new Uint8Array(total);
      for (let i = 0; i < length; i += 2) {
        const code = packed.charCodeAt(i >> 1);
        bytes[at + i] = code;
        bytes[at + i + 1] = code >> 8;
      }
    },
    font_stage(slot, name, weight, high, italic, last, settings) {
      const batch = batches.get(slot) ?? { faces: [], remaining: 0, state: 0 };
      batches.set(slot, batch);
      batch.remaining++;
      const request = load(bytes, name, weight, high, italic, settings);
      bytes = null;
      batch.last = last;
      request.then(face => batch.faces.push(face), () => batch.error = name ? -2 : -1).then(() => {
        if (!--batch.remaining && batch.last && batches.get(slot) === batch) {
          batch.state = batch.error || 1;
          wake();
        }
      });
    },
    font_state(slot) {
      const batch = batches.get(slot);
      if (batch.state < 0) batches.delete(slot);
      if (batch.state === 1) batch.accepted = true;
      return batch.state;
    },
    font_publish() {
      for (const [slot, batch] of batches) if (batch.accepted) {
        for (const { face } of batch.faces) if (face) fonts.add(face);
        active.set(slot, batch.faces.sort((a, b) => a.weight - b.weight));
        batches.delete(slot);
      }
    },
  } };
}
