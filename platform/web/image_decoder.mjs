// The browser side of `WebImagePort` (docs/images.md). Pass `startApp` a `setup` that returns
// `connectImages(context)`, or spreads its hooks into those it returns.

// `image_state` answers, as in platform/common/nb_image.h.
const pending = 0, ready = 1, corrupt = 2, unsupported = 3;

async function decodeFrame(job, frame) {
  if (globalThis.ImageDecoder && (job.mime === "image/gif" ||
      (frame > 0 && (job.mime === "image/png" || job.mime === "image/webp")))) {
    job.decoder ??= new ImageDecoder({ data: job.bytes, type: job.mime, preferAnimation: true });
    const { image } = await job.decoder.decode({ frameIndex: frame });
    try {
      return await createImageBitmap(image);
    } finally {
      image.close();
    }
  }
  if (frame > 0) return null;
  try {
    return await createImageBitmap(new Blob([job.bytes], { type: job.mime }), { imageOrientation: "from-image" });
  } catch (error) {
    if ((job.mime === "image/avif" || job.mime === "image/jxl") &&
        !await globalThis.ImageDecoder?.isTypeSupported?.(job.mime)) return null;
    throw error;
  }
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

// Premultiplied BGRA, two bytes to a character, as `surface_upload` takes it.
function readPixels(bitmap) {
  const canvas = Object.assign(document.createElement("canvas"), { width: bitmap.width, height: bitmap.height });
  const target = canvas.getContext("2d", { willReadFrequently: true });
  if (!target) return "";
  target.drawImage(bitmap, 0, 0);
  const { data } = target.getImageData(0, 0, canvas.width, canvas.height);
  const units = new Uint16Array(data.length / 2);
  for (let i = 0; i < data.length; i += 4) {
    const alpha = data[i + 3], times = value => Math.round(value * alpha / 255);
    units[i / 2] = times(data[i + 2]) | times(data[i + 1]) << 8;
    units[i / 2 + 1] = times(data[i]) | alpha << 8;
  }
  let packed = "";
  for (let i = 0; i < units.length; i += 8192) packed += String.fromCharCode.apply(null, units.subarray(i, i + 8192));
  return packed;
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
      image_pixels(ticket) {
        const bitmap = jobs.get(ticket)?.bitmap;
        return bitmap ? readPixels(bitmap) : "";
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
