// The browser side of `WebImagePort` (docs/images.md). Pass `startApp` a `setup` that returns
// `connectImages(context)`, or spreads its hooks into those it returns.

// `image_state` answers, as in platform/common/nb_image.h.
const pending = 0, ready = 1, corrupt = 2, unsupported = 3, tooComplex = 4;

const svgSpace = "http://www.w3.org/2000/svg", linkSpace = "http://www.w3.org/1999/xlink";
// What one SVG may ask of the browser: elements, each counted as often as it is drawn, where a step
// of a filter works on all the pixels. Elements to compare with style sheets. Pixels of its pictures.
const maxElements = 200_000, filterStep = 200, maxMatches = 20_000_000, maxPixels = 16_000_000;
const pixels = { "": 1, px: 1, pt: 4 / 3, pc: 16, mm: 96 / 25.4, cm: 96 / 2.54, in: 96 };
// The browser gets references in these two forms only, so that it follows what is counted here.
const plainLink = /^#[\w.:-]+$/, plainUrl = /url\(#([\w.:-]+)\)/g;
const plainCall = /^(|rgba?|hsla?|hwb|lab|lch|oklab|oklch|color|matrix|(translate|scale)[XY]?|rotate|skew[XY]|calc|min|max|clamp)$/;

function isPlain(value) {
  const rest = value.replace(plainUrl, " ");
  return !/\\|\/\*/.test(rest) && [...rest.matchAll(/([\w-]*)\s*\(/g)].every(match => plainCall.test(match[1]));
}

// The declarations of a rule or an element as text. The browser writes quotes around every link.
function plainStyle(style, left) {
  const plain = text => text.replace(/url\("(#[\w.:-]+)"\)/g, "url($1)");
  for (const name of [...style]) {
    if (!name.startsWith("--") && isPlain(plain(style.getPropertyValue(name)))) continue;
    left.add(name);
    style.removeProperty(name);
  }
  // A shorthand with a variable reads as nothing, but is in the text.
  if (isPlain(plain(style.cssText))) return plain(style.cssText);
  left.add("style: var()");
  return "";
}

const forScreen = media => !media || media.split(",").some(one =>
  /^(all|screen|only all|only screen|not print)$/i.test(one.trim()));

function plainSheet({ textContent: text, media }, left, rules) {
  if (/\\|@import/i.test(text)) {
    left.add("style: escapes or @import");
    return "";
  }
  const sheet = new CSSStyleSheet();
  sheet.replaceSync(text);
  const walk = (list, screen) => [...list].map(rule => {
    const at = rule.cssRules && rule.media?.mediaText;
    if (at !== undefined) return `@media ${at}{${walk(rule.cssRules, screen && forScreen(at))}}`;
    // States and nested rules may match otherwise in the picture.
    const states = rule.selectorText?.replace(/:(root|empty|not|is|where|(first|last|only|nth|nth-last)-(child|of-type))\b/g, "");
    if (!states || states.includes(":") || rule.cssRules?.length) {
      left.add("style: " + (rule.selectorText ?? "at-rule"));
      return "";
    }
    rules.push(Object.assign(rule, { screen }));
    return `${rule.selectorText}{${plainStyle(rule.style, left)}}`;
  }).join("\n");
  return walk(sheet.cssRules, forScreen(media));
}

// Takes out of `root` what is not in a plain form, and what the browser would load or run.
function clean(root, files) {
  const left = new Set(), rules = [], inner = new Map();
  for (const node of [root, ...root.querySelectorAll("*")]) {
    const link = node.getAttribute("href") ?? node.getAttributeNS(linkSpace, "href");
    const file = /^(image|feImage)$/.test(node.localName) && /^data:/i.test(link) ? readFile(link, files) : null;
    if (node.namespaceURI !== svgSpace || node.localName === "image" && !file ||
      /^(script|foreignObject|set|discard|animate.*)$/.test(node.localName)) {
      if (node.namespaceURI === svgSpace) left.add(node.localName);
      node.remove();
      continue;
    }
    if (node.localName === "style") node.textContent = plainSheet(node, left, rules);
    for (const { name, value, namespaceURI } of [...node.attributes]) {
      if (/^(id|class|href)$/.test(name) || namespaceURI) continue;
      if (name === "style" && !value.includes("\\")) node.setAttribute(name, plainStyle(node.style, left));
      else if (!isPlain(value)) {
        left.add(name);
        node.removeAttribute(name);
      }
    }
    if (link === null) continue;
    node.removeAttribute("href");
    node.removeAttributeNS(linkSpace, "href");
    inner.set(node, file?.count ?? 0);
    if (file || plainLink.test(link)) node.setAttribute("href", file?.href ?? link);
    else left.add("href");
  }
  return { left, rules, inner };
}

// The type and the size in a header. None for a GIF: its first frame may be larger than that.
function pictureSize(b) {
  const at = new DataView(b.buffer), tag = (from, text) => [...text].every((c, i) => b[from + i] === c.charCodeAt(0));
  if (tag(1, "PNG\r\n")) return ["image/png", at.getUint32(16), at.getUint32(20)];
  if (tag(0, "RIFF") && tag(8, "WEBPVP8")) {
    const side = from => 1 + (at.getUint32(from, true) & 0xffffff), bits = at.getUint32(21, true);
    if (tag(15, "X")) return ["image/webp", side(24), side(27)];
    if (tag(15, "L")) return ["image/webp", 1 + (bits & 16383), 1 + (bits >>> 14 & 16383)];
    return ["image/webp", at.getUint16(26, true) & 16383, at.getUint16(28, true) & 16383];
  }
  if (b[0] !== 255 || b[1] !== 216) return null;
  for (let i = 2; b[i] === 255; i += 2 + at.getUint16(i + 2)) {
    if (b[i + 1] >= 192 && b[i + 1] < 208 && ![196, 200, 204].includes(b[i + 1])) {
      return ["image/jpeg", at.getUint16(i + 7), at.getUint16(i + 5)];
    }
  }
  return null;
}

// A picture inside of the file, written again from the bytes that were measured. Read once.
function readFile(link, files) {
  if (files.has(link)) return files.get(link);
  let file = null;
  try {
    const comma = link.indexOf(","), body = decodeURIComponent(link.slice(comma + 1));
    const bytes = /;\s*base64\s*$/i.test(link.slice(0, comma))
      ? Uint8Array.from(atob(body), c => c.charCodeAt(0)) : new TextEncoder().encode(body);
    const size = pictureSize(bytes);
    if (size) {
      files.pixels += size[1] * size[2];
      const text = Array.from(bytes, byte => String.fromCharCode(byte)).join("");
      file = { href: `data:${size[0]};base64,${btoa(text)}`, count: 0 };
    } else if (files.depth < 8) {
      files.depth++;
      const svg = readSvg(new TextDecoder().decode(bytes), files);
      files.depth--;
      if (svg) file = { href: "data:image/svg+xml," + encodeURIComponent(svg.text), count: svg.count };
    }
  } catch { /* Not a file. */ }
  files.set(link, file);
  if (file) files.set(file.href, file);
  return file;
}

function parse(text) {
  const doc = new DOMParser().parseFromString(text, "image/svg+xml"), root = doc.documentElement;
  if (root.localName !== "svg" || root.namespaceURI !== svgSpace || doc.querySelector("parsererror")) return null;
  for (const node of [...doc.childNodes]) if (node !== root) node.remove();
  return root;
}

// The text for the browser with the longest side `side`, and what it draws, counted from that text.
function readSvg(source, files, side) {
  const root = parse(source);
  if (!root) return null;
  const { left, ...links } = clean(root, files);
  // The reference that closes a loop draws nothing in a browser.
  countDrawn(root, links, (node, name) => {
    if (name === "href") node.removeAttribute(name);
    else if (name) node.style.setProperty(name, "none", "important");
  });
  const full = setSize(root, links.rules, side);
  const text = new XMLSerializer().serializeToString(root), given = parse(text);
  const again = clean(given, files);
  return { text, left, full, count: again.left.size ? Infinity : countDrawn(given, again) };
}

// How many elements are drawn with every reference. `cut` gets those that close a loop, else it is Infinity.
function countDrawn(root, { rules, inner }, cut) {
  const ids = new Map(), links = new Map(), counts = new Map(), all = root.querySelectorAll("*").length;
  for (const node of [root, ...root.querySelectorAll("[id]")]) if (!ids.has(node.id)) ids.set(node.id, node);
  const link = (node, name, target) => {
    const cut = name !== "href" && node.style.getPropertyPriority(name) && node.style.getPropertyValue(name) === "none";
    if (target && !cut) links.get(node).push([name, target]);
  };
  const add = (node, name, value) => {
    if (!links.has(node)) links.set(node, []);
    for (const [, id] of value.matchAll(plainUrl)) link(node, name, ids.get(id));
  };
  const addStyle = (nodes, style) => {
    for (const name of style) {
      const value = style.getPropertyValue(name).replaceAll('"', "");
      if (value.includes("url(")) for (const node of nodes) add(node, name, value);
    }
  };
  let matches = 0;
  for (const rule of rules) {
    if (!rule.style.cssText.includes("url(")) continue;
    matches += all * rule.style.length;
    if (matches > maxMatches) return Infinity;
    addStyle(root.ownerDocument.querySelectorAll(rule.selectorText), rule.style);
  }
  for (const node of [root, ...root.querySelectorAll("*")]) {
    for (const { name, value } of node.attributes) {
      if (name === "style") addStyle([node], node.style);
      else add(node, name, name === "href" ? `url(${value})` : value);
    }
  }
  // What is in these gets its paint from the elements around them, not from those that use them.
  const users = "pattern,marker,mask";
  for (const node of root.querySelectorAll(users)) {
    for (let up = node.parentElement; up; up = up.matches(users) ? null : up.parentElement) {
      for (const [name, target] of links.get(up) ?? []) if (/^(fill|stroke|marker)/.test(name)) link(node, name, target);
    }
  }
  const count = node => {
    if (counts.has(node)) return counts.get(node);
    counts.set(node, null);
    const path = node.getAttribute("d") ?? node.getAttribute("points") ?? "";
    const length = path.length + (node.children.length ? 0 : node.textContent.length);
    // Everything inside inherits paint and markers. A marker in the middle is drawn at every point.
    let drawn = (node.localName.startsWith("fe") ? filterStep : 1) + (inner.get(node) ?? 0) + length / 64;
    let paints = 1, markers = 0, points = 1 + (path.match(/[a-z]|\d*\.?\d+/gi)?.length ?? 0);
    for (const [name, target] of [...[...node.children].map(child => ["", child]), ...links.get(node) ?? []]) {
      const part = count(target);
      if (!part) drawn += cut ? cut(node, name) ?? 0 : Infinity;
      else if (name === "marker-mid") markers += part.drawn;
      else if (/^(fill|stroke|marker-start|marker-end)$/.test(name)) paints += part.drawn;
      else drawn += part.drawn;
      if (!name || name === "href") points += part?.points ?? 0;
    }
    counts.set(node, { drawn: (drawn + markers * points) * paints, points });
    return counts.get(node);
  };
  return count(root).drawn;
}

// What the file says of a property of its root in the end, by the selectors and units that
// `@vector.parse_svg` knows. Browsers know more, and not all the same.
function rootValue(root, rules, name, isValue) {
  const matches = part => {
    try {
      return root.matches(part);
    } catch {
      return false;
    }
  };
  const found = rules.filter(rule => rule.screen).flatMap(({ selectorText, style }) => selectorText.split(",").map(part => {
    const plain = part.replace(/"[^"]*"/g, "").replaceAll(":first-child", "."), count = form => plain.match(form)?.length ?? 0;
    return { style, weight: plain.includes(":") || !matches(part) ? -1 : count(/#/g) * 1e6 + count(/[.[]/g) * 1e3 + count(/(^|[\s>])[a-z]/gi) };
  })).filter(rule => rule.weight >= 0).sort((a, b) => a.weight - b.weight);
  let value = root.getAttribute(name) ?? "";
  for (const priority of ["", "important"]) {
    for (const { style } of [...found, root]) {
      const next = style.getPropertyValue(name);
      if (style.getPropertyPriority(name) === priority && (isValue(next) || /^(auto|inherit|initial|unset|revert)$/.test(next))) value = next;
    }
  }
  return value;
}

// Works out the size, as `@vector.parse_svg` does, and writes it over all that the file says. With
// `side` that is the longest side: an `img` is drawn sharp at the size its file names.
function setSize(root, rules, side) {
  const box = root.getAttribute("viewBox")?.trim().split(/[\s,]+/).map(Number);
  const boxed = box?.length === 4 && box[2] > 0 && box[3] > 0;
  const [, , bw, bh] = boxed ? box : [0, 0, 300, 150];
  const measure = (text, whole, font) => {
    const [, number, unit = ""] = /^\s*(\+?[\d.]+(?:e[-+]?\d+)?)\s*(%|[a-z]*)\s*$/i.exec(text) ?? [];
    const length = number * ({ "%": whole / 100, em: font, ex: font / 2 }[unit.toLowerCase()] ?? pixels[unit.toLowerCase()]);
    return length >= 0 ? length : null;
  };
  const word = text => ["xx-small", "x-small", "small", "medium", "large", "x-large", "xx-large"].indexOf(text.replace(/er$/, ""));
  const size = rootValue(root, rules, "font-size", text => measure(text, 1, 1) !== null || word(text) >= 0);
  const font = measure(size, 16, 16) ?? (word(size) < 0 ? 16 : 16 * 1.2 ** (word(size) - 3));
  const read = (name, whole) => measure(rootValue(root, rules, name, text => measure(text, 1, 1) !== null), whole, font);
  let w = read("width", bw), h = read("height", bh);
  [w, h] = !boxed ? [w ?? 300, h ?? 150]
    : [w ?? (h === null ? bw : bw * h / bh), h ?? (w === null ? bh : bh * w / bw)];
  if (!boxed) {
    root.setAttribute("viewBox", `0 0 ${w} ${h}`);
    root.setAttribute("preserveAspectRatio", "none");
  }
  const scaled = [w, h].map(length => side ? Math.max(1, Math.round(length * side / (Math.max(w, h) || 1))) : length);
  // What comes later in a style wins over names for the same side, such as `inline-size`.
  const last = { "min-width": 0, "min-height": 0, "max-width": "none", "max-height": "none", padding: 0, border: 0, margin: 0 };
  for (const [name, value] of Object.entries({ ...last, width: `${scaled[0]}px`, height: `${scaled[1]}px` })) {
    root.style.removeProperty(name);
    root.style.setProperty(name, value, "important");
  }
  root.setAttribute("width", scaled[0]);
  root.setAttribute("height", scaled[1]);
  return [w, h];
}

async function decodeSvg(job, maxSide) {
  const files = Object.assign(new Map(), { pixels: 0, depth: 0 });
  const svg = readSvg(new TextDecoder().decode(job.bytes), files, maxSide);
  if (!svg) return corrupt;
  job.full = svg.full.map(side => Math.min(1e9, Math.max(1, Math.round(side))));
  if (!(svg.count <= maxElements) || files.pixels > maxPixels) return tooComplex;
  if (!maxSide) {
    if (svg.left.size) console.warn("SVG drawn without: " + [...svg.left].slice(0, 20).join(", "));
    return null;
  }
  const url = URL.createObjectURL(new Blob([svg.text], { type: job.mime }));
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
