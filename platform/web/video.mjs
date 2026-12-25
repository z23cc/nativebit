// Each source has its own element, ticket and callbacks. Only video_place
// writes the surface, synchronously in the owning window's layout pass.
export function connectVideo(context) {
  const doc = context.canvas.ownerDocument;
  const players = new Map();
  let serial = 0;
  let activated = false;
  let listening = false;
  const gestures = ["pointerup", "keydown", "click"];
  function unlock(event) {
    if (!event.isTrusted || event.repeat || event.key === "Escape") return;
    activated = true;
    for (const p of players.values()) {
      if (!p.track || p.error !== 3 || !p.playing) continue;
      p.error = 0;
      control(p);
      notify(p);
    }
  }

  function notify(p) {
    if (!players.has(p.id) || p.changed) return;
    p.changed = true;
    if (p.timer || p.track) context.wake();
  }

  function requestFrame(p) {
    if (!p.playing || doc.hidden || p.callback || !p.el.requestVideoFrameCallback) return;
    p.callback = p.el.requestVideoFrameCallback(() => {
      p.callback = 0;
      if (!players.has(p.id) || !p.playing || doc.hidden) return;
      p.frame = true;
      requestFrame(p);
    });
  }

  function control(p) {
    const el = p.el;
    const turn = ++p.turn;
    if (!p.playing || (!p.track && doc.hidden)) {
      if (p.track && p.error === 3) p.error = 0;
      if (p.callback) el.cancelVideoFrameCallback(p.callback);
      p.callback = 0;
      el.pause();
      return;
    }
    if (p.track && !activated) {
      p.error = 3;
      return;
    }
    if (!p.track) requestFrame(p);
    el.play().catch(error => {
      if (!players.has(p.id) || turn !== p.turn) return;
      p.error = error.name === "NotAllowedError" ? 3 : (p.error || 5);
      if (p.track && p.error === 3) activated = false;
      notify(p);
    });
  }

  function visibility() {
    for (const p of players.values()) if (!p.track) control(p);
    if (!doc.hidden && players.size) context.wake();
  }
  doc.addEventListener("visibilitychange", visibility);

  function seek(p) {
    if (p.el.readyState < 1 || !p.request) return;
    p.frame = false;
    const duration = p.el.duration;
    p.el.currentTime = Number.isFinite(duration) ? Math.min(duration, p.target) : p.target;
  }

  function close(id) {
    const p = players.get(id);
    if (!p) return;
    players.delete(id);
    clearTimeout(p.timer);
    p.playing = false;
    control(p);
    const el = p.el;
    el.onloadedmetadata = el.onloadeddata = el.oncanplay = el.onseeked = el.onended = el.onerror = null;
    el.removeAttribute("src");
    el.load();
  }

  function address(src, track) {
    if (!src) return null;
    let url;
    try { url = new URL(src, doc.baseURI); } catch { return null; }
    if (url.protocol !== "https:" && url.protocol !== "blob:" &&
        (track || !url.href.startsWith("data:video/")) &&
        !(url.protocol === "http:" && url.origin === doc.location.origin)) return null;
    return url.href;
  }
  const failure = el => el.error?.code === 2 ? 2 : el.error?.code === 3 ? 1 : 5;

  // Pictures without a player: a silent element outside the page and one seek for each time.
  const stills = new Map();
  function stills_open(src, side) {
    const url = address(src, false), el = doc.createElement("video");
    if (!url || !el.canPlayType) return 0;
    const s = { el, side, want: 0, sent: false, settled: false, error: 0 };
    el.crossOrigin = "anonymous";
    el.muted = el.playsInline = true;
    el.preload = "auto";
    el.onseeked = () => { s.settled = !el.seeking; };
    el.onerror = () => { s.error = failure(el); };
    el.src = url;
    stills.set(++serial, s);
    return serial;
  }
  function stills_poll(id) {
    const s = stills.get(id), el = s.el;
    if (s.error) return s.error;
    if (el.readyState < 1) return -1;
    if (!s.sent) {
      s.sent = true;
      s.settled = false;
      // Not fastSeek, which takes a key frame where the sound outlasts the pictures.
      el.currentTime = Math.min(s.want, el.duration || s.want);
      return -1;
    }
    if (!s.settled || el.readyState < 2) return -1;
    const w = el.videoWidth, h = el.videoHeight;
    if (!w || !h) return 1;
    const scale = Math.min(1, s.side / Math.max(w, h));
    const canvas = doc.createElement("canvas");
    s.width = canvas.width = Math.max(1, Math.round(w * scale));
    s.height = canvas.height = Math.max(1, Math.round(h * scale));
    const ctx = canvas.getContext("2d", { alpha: false, willReadFrequently: true });
    try {
      ctx.drawImage(el, 0, 0, s.width, s.height);
      s.data = ctx.getImageData(0, 0, s.width, s.height).data;
    } catch { return 5; }
    return 0;
  }
  function stills_pixels(id) {
    const s = stills.get(id), data = s.data;
    s.data = null;
    for (let i = 0; i < data.length; i += 4) [data[i], data[i + 2]] = [data[i + 2], data[i]];
    const units = new Uint16Array(data.buffer);
    let packed = "";
    for (let i = 0; i < units.length; i += 8192) packed += String.fromCharCode(...units.subarray(i, i + 8192));
    return packed;
  }
  function stills_close(id) {
    const el = stills.get(id)?.el;
    if (!stills.delete(id)) return;
    el.onseeked = el.onerror = null;
    el.removeAttribute("src");
    el.load();
  }

  function open(src, track) {
    const href = address(src, track);
    if (!href) return 0;
    if (track && !listening) {
      listening = true;
      activated = !!doc.defaultView?.navigator?.userActivation?.hasBeenActive;
      for (const type of gestures) doc.addEventListener(type, unlock, true);
    }
    const el = doc.createElement(track ? "audio" : "video");
    if (!el.play || !el.canPlayType) return 0;
    const id = ++serial;
    const p = { id, el, track, request: 0, completed: 0, turn: 0, frame: false, error: 0 };
    players.set(id, p);
    if (!track) el.crossOrigin = "anonymous";
    el.playsInline = true;
    el.onloadedmetadata = () => { seek(p); notify(p); };
    el.onloadeddata = el.oncanplay = el.onended = () => {
      p.frame = true;
      notify(p);
    };
    el.onseeked = () => {
      if (el.seeking) return;
      p.positioned = p.request;
      notify(p);
      p.frame = true;
    };
    el.onerror = () => { p.error = failure(el); notify(p); };
    el.src = href;
    return id;
  }

  function blit(sid, gen, image, size) {
    return context.renderer.writeSurface(sid, gen, target => {
      target.save();
      try {
        target.globalCompositeOperation = "copy";
        if (size) target.drawImage(image, 0, 0, size.width, size.height);
        else target.drawImage(image, 0, 0);
      } finally {
        target.restore();
      }
    });
  }

  const writers = new Map();
  function frames_close(id) {
    writers.get(id)?.image?.close?.();
    writers.delete(id);
  }
  function offer(id, seq, image) {
    const f = writers.get(id);
    if (!f) return "Closed";
    if (image && image === f.image) return "Busy";
    if (!Number.isSafeInteger(seq) || seq <= f.seq) return "Late";
    if (!(globalThis.VideoFrame && image instanceof VideoFrame) &&
        !(globalThis.ImageBitmap && image instanceof ImageBitmap)) return "Format";
    if ((image.displayWidth ?? image.width) !== f.width ||
        (image.displayHeight ?? image.height) !== f.height) return "Size";
    f.image?.close?.();
    f.image = image;
    f.seq = seq;
    context.wake();
    return "Accepted";
  }
  return {
    offer,
    capture(id, element, scale = false) {
      const f = writers.get(id);
      if (f && !element) { f.image = null; return; }
      if (!f || (!scale && (element.videoWidth !== f.width || element.videoHeight !== f.height))) return;
      if (!f.image) context.wake();
      f.image = element;
    },
    imports: {
      frames_new(width, height) {
        if (width <= 0 || height <= 0 || width * height > 0x1fffffff) return 0;
        writers.set(++serial, { width, height, seq: 0 });
        return serial;
      },
      frames_close,
      frames_poll: id => +!!writers.get(id)?.image,
      frames_place(id, sid, gen) {
        const f = writers.get(id);
        if (!f?.image || !blit(sid, gen, f.image, f)) return 0;
        f.image.close?.();
        f.image = null;
        return 1;
      },
      stills_open,
      stills_ask(id, t) { Object.assign(stills.get(id), { want: t, sent: false }); },
      stills_poll,
      stills_read(id, field) {
        const s = stills.get(id);
        return field === 0 ? s.width : field === 1 ? s.height : field === 2 ? s.el.currentTime
          : Number.isFinite(s.el.duration) ? s.el.duration : 0;
      },
      stills_pixels,
      stills_close,
      video_open: src => open(src, false),
      track_open: src => open(src, true),
      video_control(id, playing, volume, rate) {
        const p = players.get(id);
        if (!p) return;
        try {
          p.el.muted = !volume;
          p.el.volume = volume;
          p.el.playbackRate = rate;
          if (p.playing !== !!playing) {
            p.playing = !!playing;
            if (!playing && p.el.readyState >= 2) p.frame = true;
            control(p);
          }
        } catch { p.error = 1; }
      },
      video_seek(id, n, target) {
        const p = players.get(id);
        if (!p) return;
        p.request = n;
        p.target = target;
        seek(p);
      },
      video_changed(id, delay) {
        const p = players.get(id);
        if (!p) return 0;
        if (delay < 0) {
          clearTimeout(p.timer);
          p.timer = 0;
        } else if (!p.timer && !p.changed && (!p.track || delay > 0)) {
          p.timer = setTimeout(() => {
            p.timer = 0;
            if (players.has(id)) context.wake();
          }, delay);
        }
        return +!!p.changed;
      },
      video_read(id, field) {
        const p = players.get(id);
        if (!p) return field === 8 ? 4 : 0;
        const el = p.el;
        switch (field) {
          case 0: return el.videoWidth || 0;
          case 1: return el.videoHeight || 0;
          case 2: return el.currentTime;
          case 3: return Number.isFinite(el.duration) ? el.duration : 0;
          case 4:
            // A seek can leave the clock at the target before current data is available.
            if (p.positioned === p.request && !el.seeking && el.readyState >= 2) p.completed = p.request;
            return p.completed;
          case 5:
            if (!el.videoWidth || !el.videoHeight) return 0;
            if (el.readyState >= 2 && !el.seeking && !doc.hidden &&
                (p.frame || (!el.requestVideoFrameCallback && p.shown !== el.currentTime))) return 1;
            return p.shown == null ? 0 : 2;
          case 6:
            if (el.readyState >= 3) return 0;
            return el.networkState === 2 && !el.src.startsWith("blob:") ? 2 : 1;
          case 7: return +el.ended;
          default:
            clearTimeout(p.timer);
            p.timer = 0;
            p.changed = false;
            return p.error;
        }
      },
      video_place(id, sid, gen) {
        const p = players.get(id);
        if (!p || p.track || doc.hidden || p.request !== p.completed || p.el.seeking) return 0;
        const ok = blit(sid, gen, p.el);
        if (ok) {
          p.frame = false;
          p.shown = p.el.currentTime;
        }
        return ok;
      },
      video_close: close,
    },
    dispose() {
      for (const id of writers.keys()) frames_close(id);
      for (const id of stills.keys()) stills_close(id);
      if (listening) for (const type of gestures) doc.removeEventListener(type, unlock, true);
      doc.removeEventListener("visibilitychange", visibility);
      for (const id of players.keys()) close(id);
    },
  };
}
