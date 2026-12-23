// The browser side of `WebImagePort` (docs/images.md). Pass `startApp` a `setup` that returns
// `connectImages(context)`, or spreads its hooks into those it returns.

// `image_state` answers, as in platform/common/nb_image.h.
const pending = 0, ready = 1, corrupt = 2, unsupported = 3;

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
  let last = 0, disposed = false, timer = 0, wakeAt = Infinity;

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
      image_close(ticket) {
        const job = jobs.get(ticket);
        if (!job) return;
        jobs.delete(ticket);
        close(job);
      },
      image_wake(ms) {
        const at = performance.now() + ms;
        if (disposed || at >= wakeAt) return;
        clearTimeout(timer);
        wakeAt = at;
        timer = setTimeout(() => {
          wakeAt = Infinity;
          context.wake();
        }, ms);
      },
    },
    dispose() {
      disposed = true;
      clearTimeout(timer);
      for (const job of jobs.values()) close(job);
      jobs.clear();
    },
  };
}
