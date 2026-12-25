// Installed explicitly by camera and screen apps. No device or permission request at setup.
export function connectCamera(context, video, media = navigator.mediaDevices) {
  const doc = context.canvas.ownerDocument;
  const sessions = new Map();
  let serial = 0;
  function notify(s, state) {
    s.state = state;
    s.changed = true;
    context.wake();
  }
  async function refresh(s) {
    const ticket = ++s.list;
    try {
      const items = (await media.enumerateDevices()).filter(d => d.kind === "videoinput");
      if (s.list !== ticket) return;
      const names = items.flatMap(d => [d.deviceId, d.label]);
      if (s.seen && names.length === s.names.length && names.every((v,i) => v === s.names[i])) return;
      s.seen = true;
      s.names = names;
      notify(s, s.state);
    } catch {
      if (s.list === ticket && !s.state) notify(s, 12);
    }
  }
  function stop(s, status) {
    ++s.turn;
    clearTimeout(s.timer);
    if (s.writer) video.capture(s.writer, null);
    if (s.video?.cancelVideoFrameCallback) s.video.cancelVideoFrameCallback(s.callback);
    else if (s.callback) cancelAnimationFrame(s.callback);
    s.callback = 0;
    if (s.video) s.video.srcObject = null;
    s.stream?.getTracks().forEach(t => t.stop());
    s.stream = s.video = null;
    s.writer = 0;
    notify(s, status);
  }
  async function open(id, device, width, height, frameRate, hide, cursor) {
    const s = sessions.get(id);
    stop(s, 1);
    s.hide = hide;
    if (hide && doc.hidden) return stop(s, 5);
    const turn = s.turn;
    try {
      const stream = s.screen ? await media.getDisplayMedia({
        video: { cursor: cursor ? "always" : "never", frameRate: { max: frameRate },
          width: { max: width }, height: { max: height } }, audio: false,
      }) : await media.getUserMedia({video:{
        deviceId: device ? {exact:device} : undefined, width, height, frameRate
      }, audio:false});
      if (turn !== s.turn) return stream.getTracks().forEach(t => t.stop());
      s.stream = stream;
      const track = stream.getVideoTracks()[0];
      track.onended = () => { if (s.turn === turn) stop(s, s.screen ? 4 : 7); };
      if (track.readyState === "ended") return stop(s, s.screen ? 4 : 7);
      if (!s.screen) refresh(s);
      notify(s, 2);
      s.timer = setTimeout(() => { if (s.turn === turn) stop(s, 11); }, 8000);
      const el = s.video = doc.createElement("video");
      el.muted = el.playsInline = true;
      el.srcObject = stream;
      await el.play();
      if (s.turn !== turn) return;
      function next() {
        if (s.turn !== turn) return;
        const scale = s.screen ? Math.min(1, width / el.videoWidth, height / el.videoHeight) : 1;
        const w = el.videoWidth && Math.max(1, Math.round(el.videoWidth * scale));
        const h = el.videoHeight && Math.max(1, Math.round(el.videoHeight * scale));
        if (w && h) {
          if (s.state !== 3 || w !== s.w || h !== s.h) {
            clearTimeout(s.timer);
            if (s.writer) video.capture(s.writer, null);
            s.writer = 0;
            s.w = w; s.h = h; s.rate = Math.round(track.getSettings().frameRate || 0);
            notify(s, 3);
          }
          if (s.writer) video.capture(s.writer, el, s.screen);
        }
        if (el.requestVideoFrameCallback) s.callback = el.requestVideoFrameCallback(next);
        else s.callback = requestAnimationFrame(next);
      }
      next();
    } catch (e) {
      if (turn === s.turn) stop(s, ({ NotAllowedError:6, SecurityError:6, NotFoundError:7,
          OverconstrainedError:7, NotReadableError:8, NotSupportedError:9 })[e.name] || 12);
    }
  }
  function close(id) {
    const s = sessions.get(id);
    if (!s) return;
    stop(s, 4);
    ++s.list;
    clearInterval(s.refreshTimer);
    if (!s.screen) media.removeEventListener("devicechange", s.refresh);
    if (!s.screen) doc.removeEventListener("visibilitychange", s.visibility);
    sessions.delete(id);
  }
  return {
    imports: {
      screen_watch() {
        if (!media?.getDisplayMedia) return 0;
        sessions.set(++serial, {screen:true, state:0, list:0, turn:0, names:[]});
        return serial;
      },
      screen_pick(id, side, rate, cursor) {
        if (sessions.get(id)?.screen) void open(id, "", side, side, rate, false, cursor);
      },
      camera_watch() {
        if (!media?.getUserMedia || !media.enumerateDevices) return 0;
        const s = {state:0, list:0, turn:0, names:[]};
        s.refresh = () => refresh(s);
        s.visibility = () => { if (s.hide && doc.hidden && s.state >= 1 && s.state <= 3) stop(s, 5); };
        media.addEventListener("devicechange", s.refresh);
        if (!("ondevicechange" in media)) s.refreshTimer = setInterval(s.refresh, 2000);
        doc.addEventListener("visibilitychange", s.visibility);
        s.refresh();
        sessions.set(++serial, s);
        return serial;
      },
      camera_open(id, ...args) { void open(id, ...args); },
      camera_changed: id => +!!sessions.get(id)?.changed,
      camera_read(id, i) {
        const s = sessions.get(id);
        if (!i) s.changed = false;
        return [s.state, s.w, s.h, s.rate, s.names.length/2][i] || 0;
      },
      camera_text: (id,i) => sessions.get(id).names[i] ?? "",
      camera_attach(id, writer) {
        const s = sessions.get(id);
        s.writer = writer;
        if (s.screen && s.state === 3) video.capture(writer, s.video, true);
      },
      camera_stop(id) { stop(sessions.get(id), 4); },
      camera_close: close,
    },
    dispose() { for (const id of sessions.keys()) close(id); },
  };
}
