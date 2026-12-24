// The browser side of `WebImagePort` (docs/images.md). Pass `startApp` a `setup` that returns
// `connectImages(context)`, or spreads its hooks into those it returns.

// `image_state` answers, as in platform/common/nb_image.h.
const pending = 0, ready = 1, corrupt = 2, unsupported = 3, tooComplex = 4;

const svgSpace = "http://www.w3.org/2000/svg";
// What one SVG may ask of the browser: elements, each counted as often as it is drawn. A step of a
// filter works on all the pixels.
const maxElements = 200_000, filterStep = 200;
// And elements to compare with the rules of the style sheets.
const maxMatches = 20_000_000;
const pixels = { "": 1, px: 1, pt: 4 / 3, pc: 16, mm: 96 / 25.4, cm: 96 / 2.54, in: 96, em: 16, ex: 8 };

// The browser runs no script in a picture and loads nothing for it. This takes out what else could
// hide work from `countDrawn`: HTML, animations and imported style sheets. SVG files inside of the
// file are read the same way.
function readSvg(bytes, depth = 0) {
  const doc = new DOMParser().parseFromString(new TextDecoder().decode(bytes), "image/svg+xml");
  const root = doc.documentElement;
  if (root.localName !== "svg" || root.namespaceURI !== svgSpace || doc.querySelector("parsererror")) return null;
  for (const node of [...doc.childNodes]) if (node !== root) node.remove();
  const nested = text => /data:[^,]*svg/i.test(text);
  const rules = [], inner = new Map();
  const collect = list => [...list].map(rule => {
    if (rule.cssRules?.length && !rule.selectorText) collect(rule.cssRules);
    else rules.push(rule);
    return nested(rule.cssText) ? "" : rule.cssText;
  }).join("\n");
  for (const node of [...root.querySelectorAll("*")]) {
    // Chromium draws a sign for a picture that it cannot load.
    const link = node.getAttribute("href") ?? node.getAttributeNS("http://www.w3.org/1999/xlink", "href") ?? "";
    if (node.namespaceURI !== svgSpace || node.localName === "image" && !/^\s*data:/i.test(link) ||
      /^(script|foreignObject|set|discard|animate.*)$/.test(node.localName)) {
      node.remove();
    } else if (node.localName === "image" && nested(link)) {
      const file = depth < 8 ? readSvg(dataBytes(link), depth + 1) : null;
      if (file) {
        inner.set(node, countDrawn(file));
        node.setAttribute("href", "data:image/svg+xml," +
          encodeURIComponent(new XMLSerializer().serializeToString(file.root)));
      } else {
        node.remove();
      }
    } else if (node.localName === "style") {
      const sheet = new CSSStyleSheet();
      sheet.replaceSync(node.textContent);
      node.textContent = collect(sheet.cssRules);
    }
  }
  for (const node of [root, ...root.querySelectorAll("*")]) {
    for (const { name, value } of [...node.attributes]) {
      if (!(inner.has(node) && name === "href") && nested(name === "style" ? node.style.cssText : value)) node.removeAttribute(name);
    }
  }
  return { root, rules, inner };
}

function dataBytes(link) {
  const comma = link.indexOf(",");
  const body = decodeURIComponent(link.slice(comma + 1));
  return /;\s*base64\s*$/i.test(link.slice(0, comma))
    ? Uint8Array.from(atob(body), c => c.charCodeAt(0)) : new TextEncoder().encode(body);
}

// How many elements are drawn when every reference is followed, up to `maxElements` and one more.
function countDrawn({ root, rules, inner }) {
  const names = text => [...text.matchAll(/#([^\s"')]+)/g)].map(match => match[1]);
  const ids = new Map(), styled = new Map(), counts = new Map();
  for (const node of root.querySelectorAll("[id]")) if (!ids.has(node.id)) ids.set(node.id, node);
  const all = root.querySelectorAll("*").length;
  let matches = 0;
  for (const rule of rules) {
    const linked = rule.selectorText ? names(rule.cssText.slice(rule.selectorText.length)) : [];
    if (!linked.length) continue;
    matches += all * linked.length;
    if (matches > maxMatches) return maxElements + 1;
    // Rules inside of a rule count for everything.
    for (const node of root.ownerDocument.querySelectorAll(rule.cssRules?.length ? "*" : rule.selectorText)) {
      if (!styled.has(node)) styled.set(node, []);
      styled.get(node).push(...linked);
    }
  }
  const count = node => {
    if (counts.has(node)) return counts.get(node);
    // A reference to itself draws nothing.
    counts.set(node, 0);
    let sum = node.localName.startsWith("fe") ? filterStep : 1 + (inner.get(node) ?? 0);
    for (const child of node.children) sum += count(child);
    for (const name of [...node.attributes].flatMap(a => names(a.value)).concat(styled.get(node) ?? [])) {
      if (ids.has(name)) sum += count(ids.get(name));
    }
    counts.set(node, Math.min(sum, maxElements + 1));
    return counts.get(node);
  };
  return count(root);
}

// The size as `@vector.parse_svg` reads it.
function svgSize(root) {
  const box = root.getAttribute("viewBox")?.trim().split(/[\s,]+/).map(Number);
  const boxed = box?.length === 4 && box[2] > 0 && box[3] > 0;
  const [, , bw, bh] = boxed ? box : [0, 0, 300, 150];
  const read = (name, whole) => {
    const [, number, unit] = /^\s*(\+?[\d.]+(?:e[-+]?\d+)?)\s*(%|[a-z]*)\s*$/i.exec(root.getAttribute(name) ?? "") ?? [];
    const length = number * (unit === "%" ? whole / 100 : pixels[unit?.toLowerCase()]);
    return length >= 0 ? length : null;
  };
  const w = read("width", bw), h = read("height", bh);
  const size = !boxed ? [w ?? 300, h ?? 150]
    : [w ?? (h === null ? bw : bw * h / bh), h ?? (w === null ? bh : bh * w / bw)];
  return { size, boxed };
}

async function decodeSvg(job, maxSide) {
  const svg = job.svg ??= readSvg(job.bytes);
  if (!svg) return corrupt;
  job.drawn ??= countDrawn(svg);
  if (job.drawn > maxElements) return tooComplex;
  const { root } = svg;
  job.size ??= svgSize(root);
  const { size: [w, h], boxed } = job.size;
  job.full = [w, h].map(side => Math.min(1e9, Math.max(1, Math.round(side))));
  if (!maxSide) return null;
  // An `img` is drawn sharp at the size its file names, in every browser.
  const longest = Math.max(w, h) || 1;
  const sides = [w, h].map(side => Math.max(1, Math.round(side * maxSide / longest)));
  if (!boxed) {
    root.setAttribute("viewBox", `0 0 ${w} ${h}`);
    root.setAttribute("preserveAspectRatio", "none");
  }
  root.setAttribute("width", sides[0]);
  root.setAttribute("height", sides[1]);
  const text = new XMLSerializer().serializeToString(root);
  const url = URL.createObjectURL(new Blob([text], { type: job.mime }));
  try {
    const image = new Image();
    image.src = url;
    await image.decode();
    return await createImageBitmap(image);
  } finally {
    URL.revokeObjectURL(url);
  }
}

async function decodeFrame(job, frame) {
  if (job.mime === "image/gif" && globalThis.ImageDecoder) {
    job.decoder ??= new ImageDecoder({ data: job.bytes, type: job.mime, preferAnimation: true });
    const { image } = await job.decoder.decode({ frameIndex: frame });
    try {
      return await createImageBitmap(image);
    } finally {
      image.close();
    }
  }
  if (frame > 0) return null;
  return createImageBitmap(new Blob([job.bytes], { type: job.mime }), { imageOrientation: "from-image" });
}

// createImageBitmap may resize before or after it turns the picture, so the size is read upright.
async function fit(bitmap, maxSide) {
  const longest = Math.max(bitmap.width, bitmap.height);
  if (longest <= maxSide) return bitmap;
  const side = length => Math.max(1, Math.round(length * maxSide / longest));
  try {
    return await createImageBitmap(bitmap, {
      resizeWidth: side(bitmap.width), resizeHeight: side(bitmap.height), resizeQuality: "high",
    });
  } finally {
    bitmap.close();
  }
}

export function connectImages(context) {
  const jobs = new Map();
  let last = 0, disposed = false;

  function settle(job, asked, state, bitmap) {
    if (disposed || job.asked !== asked) {
      bitmap?.close();
      return;
    }
    job.state = state;
    job.bitmap = bitmap;
    context.wake();
  }

  function ask(job) {
    job.asked++;
    job.bitmap?.close();
    job.bitmap = null;
    job.state = pending;
    return job.asked;
  }

  function close(job) {
    ask(job);
    job.decoder?.close();
  }

  return {
    imports: {
      image_open(packed, length, mime) {
        const bytes = new Uint8Array(length);
        for (let i = 0; i < length; i++) bytes[i] = packed.charCodeAt(i >> 1) >>> (i & 1) * 8;
        jobs.set(++last, { bytes, mime, asked: 0, state: pending, bitmap: null, full: [0, 0], decoder: null });
        return last;
      },
      image_decode(ticket, frame, maxSide) {
        const job = jobs.get(ticket);
        if (!job) return;
        const asked = ask(job);
        if (job.mime === "image/svg+xml") {
          decodeSvg(job, maxSide).then(
            result => typeof result === "number" ? settle(job, asked, result, null)
              : settle(job, asked, ready, result),
            // Elements nested deeper than the stack of the page.
            error => settle(job, asked, error instanceof RangeError ? tooComplex : corrupt, null));
          return;
        }
        decodeFrame(job, frame)
          .then(bitmap => {
            if (!bitmap) return null;
            // Every frame of a file has one size, so a decode given up may write it too.
            job.full = [bitmap.width, bitmap.height];
            return fit(bitmap, maxSide);
          })
          .then(bitmap => settle(job, asked, bitmap ? ready : unsupported, bitmap),
            () => settle(job, asked, corrupt, null));
      },
      image_state: ticket => jobs.get(ticket)?.state ?? corrupt,
      image_w: ticket => jobs.get(ticket)?.bitmap?.width ?? 0,
      image_h: ticket => jobs.get(ticket)?.bitmap?.height ?? 0,
      image_full_w: ticket => jobs.get(ticket)?.full[0] ?? 0,
      image_full_h: ticket => jobs.get(ticket)?.full[1] ?? 0,
      image_place(ticket, id, gen) {
        const bitmap = jobs.get(ticket)?.bitmap;
        if (!bitmap) return 0;
        return context.renderer.writeSurface(id, gen, target => {
          target.globalCompositeOperation = "copy";
          target.drawImage(bitmap, 0, 0);
          target.globalCompositeOperation = "source-over";
        });
      },
      image_close(ticket) {
        const job = jobs.get(ticket);
        if (!job) return;
        jobs.delete(ticket);
        close(job);
      },
    },
    dispose() {
      disposed = true;
      for (const job of jobs.values()) close(job);
      jobs.clear();
    },
  };
}
