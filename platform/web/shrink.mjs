// The browser side of `web_services/shrink` (docs/images.md). Pass `startApp` a `setup` that
// returns `connectShrink(context)`, or spreads its hooks into those it returns. `takeFile` finds the
// File of a key for `read`.
import { packBytesU16, unpackU16Bytes } from "./js/nb_wire.mjs";

// The codes of platform/common/nb_image.h. `shrink` also says 6 where the browser has no parts for it.
const corrupt = 2, outOfMemory = 4;

// Runs in the worker from its source text, or on the page where the content policy allows no such
// worker, so it takes everything it uses as an argument or from the browser.
async function shrink({ file, mime, side, quality }) {
  if (!globalThis.OffscreenCanvas?.prototype.convertToBlob) return { code: 6 };
  let picture;
  try {
    picture = await createImageBitmap(new Blob([file], { type: mime }), { imageOrientation: "from-image" });
  } catch {
    const known = globalThis.ImageDecoder?.isTypeSupported;
    return { code: (known ? await ImageDecoder.isTypeSupported(mime) : mime !== "image/heic") ? 2 : 3 };
  }
  try {
    const { width, height } = picture, longest = Math.max(width, height);
    const fit = length => longest <= side ? length : Math.max(1, Math.round(length * side / longest));
    const end = [fit(width), fit(height)];
    // Halves until the last step: one long step leaves out most of the pixels in some browsers.
    for (let last = false; !last;) {
      last = picture.width <= 2 * end[0] && picture.height <= 2 * end[1];
      const [w, h] = last ? end : [Math.ceil(picture.width / 2), Math.ceil(picture.height / 2)];
      const canvas = new OffscreenCanvas(w, h), target = canvas.getContext("2d");
      if (!target) return { code: 4 };
      if (last && quality) {
        target.fillStyle = "#fff";
        target.fillRect(0, 0, w, h);
      }
      target.imageSmoothingQuality = "high";
      target.drawImage(picture, 0, 0, w, h);
      picture.close?.();
      picture = canvas;
    }
    const type = quality ? "image/jpeg" : "image/png";
    const blob = await picture.convertToBlob({ type, quality: quality / 100 });
    if (blob.type !== type) return { code: 6 };
    return { code: 1, file: await blob.arrayBuffer() };
  } catch {
    return { code: 4 };
  }
}

export function connectShrink({ wake, takeFile = () => null }) {
  const jobs = new Map();
  let last = 0, open = true;

  function finish(id, code, file) {
    const job = jobs.get(id);
    if (!job) return;
    jobs.delete(id);
    job.worker?.terminate();
    const bytes = file && new Uint8Array(file);
    job.done(id, bytes ? -bytes.length : code, bytes ? packBytesU16(bytes) : "");
    wake();
  }

  function begin(id, job, request) {
    const here = () => shrink(request).catch(() => ({ code: outOfMemory }))
      .then(({ code, file }) => finish(id, code, file));
    const source = URL.createObjectURL(new Blob(
      [`onmessageerror = () => postMessage({ code: ${outOfMemory} });
      onmessage = async ({ data }) => {
        postMessage(0);
        try { postMessage(await (${shrink})(data)); } catch { postMessage({ code: ${outOfMemory} }); }
      }`],
      { type: "text/javascript" }));
    try {
      job.worker = new Worker(source);
    } catch {
      return here();
    } finally {
      URL.revokeObjectURL(source);
    }
    let started = false;
    job.worker.onmessage = ({ data }) => {
      if (data) finish(id, data.code, data.file);
      else started = true;
    };
    const fail = () => {
      if (!job.worker || !jobs.has(id)) return;
      job.worker.terminate();
      job.worker = null;
      if (started) finish(id, outOfMemory);
      else here();
    };
    job.worker.onerror = job.worker.onmessageerror = fail;
    try {
      job.worker.postMessage(request);
    } catch {
      fail();
    }
  }

  return {
    imports: {
      nb_shrink_start(packed, size, mime, side, quality, done) {
        const id = ++last, job = { done, worker: null };
        jobs.set(id, job);
        // The app hears of an answer only after this call returned.
        queueMicrotask(() => {
          if (jobs.has(id)) begin(id, job, { file: unpackU16Bytes(packed, size), mime, side, quality });
        });
        return id;
      },
      nb_shrink_read(key, max, done) {
        const id = ++last, file = takeFile(key);
        (file && file.size <= max ? file.arrayBuffer() : Promise.reject())
          .then(data => new Uint8Array(data), () => null)
          .then(bytes => {
            if (!open) return;
            done(id, bytes ? bytes.length : -1, bytes ? packBytesU16(bytes) : "");
            wake();
          });
        return id;
      },
      // On the page a decode goes on to its end, and the next one waits for it.
      nb_shrink_cancel(id) { queueMicrotask(() => { if (jobs.get(id)?.worker) finish(id, corrupt); }); },
    },
    dispose() {
      open = false;
      for (const { worker } of jobs.values()) worker?.terminate();
      jobs.clear();
    },
  };
}
