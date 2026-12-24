// Optional host for app-owned PCM clips. Buffer allocation needs no output device.
const Cold = 0, Warming = 1, Ready = 2, Resting = 3, NoDevice = 4, Locked = 5;

export function connectSound(context) {
  const doc = context.canvas.ownerDocument;
  const win = doc.defaultView;
  const devices = win.navigator?.mediaDevices;
  const apps = new Map();
  const gestures = ["pointerup", "click", "keydown"];
  let serial = 0, activated = false;

  function publish(a, state) {
    if (!apps.has(a.id) || state === a.state) return;
    a.state = state;
    context.wake();
  }

  function idle(a) {
    win.clearTimeout(a.timer);
    a.timer = 0;
    if (!a.loaded || a.state !== Ready || a.track || a.voices.size) return;
    a.timer = win.setTimeout(() => {
      a.timer = 0;
      if (a.state !== Ready || a.track || a.voices.size) return;
      const turn = ++a.turn;
      publish(a, Resting);
      a.ctx.suspend().catch(() => {
        if (turn === a.turn) publish(a, NoDevice);
      });
    }, 30000);
  }

  function finish(a, slot, voice, cancel) {
    if (!voice || a.voices.get(slot) !== voice) return;
    a.voices.delete(slot);
    voice.src.onended = null;
    if (cancel) voice.src.stop();
    voice.src.disconnect();
    voice.gain.disconnect();
    for (const node of voice.nodes) node.disconnect();
    idle(a);
  }

  function stopAll(a) {
    for (const [slot, v] of a.voices) finish(a, slot, v, true);
  }

  function reset(a) {
    a.turn++;
    stopAll(a);
    win.clearTimeout(a.timer);
    if (!a.ctx) return;
    a.ctx.onstatechange = null;
    a.ctx.close().catch(() => {});
    a.ctx = null;
  }

  function enable(a, restarting = false) {
    a.wanted = true;
    if (!activated || a.state === Warming) return;
    if (a.state === Ready) return idle(a);
    const turn = ++a.turn;
    try {
      const ctx = a.ctx ??= new win.AudioContext();
      ctx.onstatechange = () => {
        if (a.ctx !== ctx || a.state === Resting || a.state === Warming) return;
        if (ctx.state === "running") {
          publish(a, Ready);
          idle(a);
        } else {
          stopAll(a);
          publish(a, NoDevice);
        }
      };
      // Keep Resting visible through resume so simultaneous clicks get distinct sources.
      if (!restarting) publish(a, Warming);
      ctx.resume().then(() => {
        if (turn !== a.turn) return;
        publish(a, ctx.state === "running" ? Ready : NoDevice);
        idle(a);
      }, error => {
        if (turn !== a.turn) return;
        stopAll(a);
        publish(a, error.name === "NotAllowedError" ? Locked : NoDevice);
      });
    } catch {
      publish(a, NoDevice);
    }
  }

  function unlock(event) {
    if (!event.isTrusted || event.repeat || event.key === "Escape") return;
    activated = true;
    for (const a of apps.values()) {
      if (!a.wanted) publish(a, Cold);
      else if (a.state === Locked || a.state === NoDevice) enable(a);
    }
  }

  function changed() {
    for (const a of apps.values()) {
      if (!a.wanted || !activated || a.state === Resting) continue;
      reset(a);
      publish(a, Cold);
      enable(a);
    }
  }

  function close(a) {
    apps.delete(a.id);
    reset(a);
    a.bank.clear();
  }

  for (const event of gestures) doc.addEventListener(event, unlock, true);
  devices?.addEventListener("devicechange", changed);
  return {
    imports: {
      sound_open() {
        const id = ++serial;
        apps.set(id, { id, state: activated ? Cold : Locked, turn: 0,
          bank: new Map(), voices: new Map(), ctx: null, timer: 0 });
        return id;
      },
      sound_cmd(id, op, arg) {
        const a = apps.get(id);
        if (!a) return op === 0 ? NoDevice : 0;
        switch (op) {
          case 0: return a.decoding ? Warming : a.state;
          case 8: return a.frames;
          case 9: return a.format;
          case 1: enable(a); break;
          case 2: return +a.voices.has(arg);
          case 3: finish(a, arg, a.voices.get(arg), true); break;
          case 4:
            if (a.decoding === arg) a.cancelled = arg;
            a.bank.delete(arg);
            break;
          case 5: a.track = !!arg; idle(a); break;
          case 6: close(a); break;
        }
        return 0;
      },
      sound_decode(id, key, n, data) {
        const a = apps.get(id);
        if (!a || a.decoding) return 0;
        a.decoding = key;
        a.frames = -1;
        const bytes = new Uint8Array(n);
        for (let i = 0; i < n; i++) bytes[i] = data.charCodeAt(i >> 1) >> (8 * (i & 1));
        Promise.resolve().then(() =>
          new win.OfflineAudioContext(2, 1, 48000).decodeAudioData(bytes.buffer)
        ).then(buffer => {
          if (!apps.has(id) || a.cancelled === key || buffer.numberOfChannels > 2) return;
          if (buffer.length > buffer.sampleRate * 5) { a.frames = -2; return; }
          a.frames = buffer.length;
          a.format = 2 * buffer.sampleRate + buffer.numberOfChannels - 1;
          a.bank.set(key, buffer);
          a.loaded = true;
          idle(a);
        }, () => {}).finally(() => {
          a.decoding = 0;
          if (apps.has(id)) context.wake();
        });
        return 1;
      },
      sound_alloc(id, key, length, numberOfChannels, sampleRate) {
        const a = apps.get(id);
        if (!a) return 0;
        try {
          a.bank.set(key, new win.AudioBuffer({ length, numberOfChannels, sampleRate }));
          a.loaded = true;
          context.wake();
          return 1;
        } catch { return 0; }
      },
      sound_chunk(id, key, frame, data) {
        const buffer = apps.get(id)?.bank.get(key);
        if (!buffer) return 0;
        const channels = buffer.numberOfChannels;
        for (let ch = 0; ch < channels; ch++) {
          const dest = buffer.getChannelData(ch);
          for (let i = ch, j = frame; i < data.length; i += channels, j++) {
            dest[j] = ((data.charCodeAt(i) << 16) >> 16) / 32768;
          }
        }
        return 1;
      },
      sound_play(id, slot, key, volume, rate, pan = 0, looping = 0) {
        const a = apps.get(id);
        if (!key) {
          const v = a?.voices.get(slot);
          if (v) v.gain.gain.value = volume;
          return +!!v;
        }
        if (!a || !a.bank.has(key) || a.voices.has(slot)) return 0;
        if (a.state === Resting && !a.voices.size) enable(a, true);
        if (!a.ctx || (a.state !== Ready && a.state !== Resting)) return 0;
        try {
          const src = a.ctx.createBufferSource(), gain = a.ctx.createGain();
          const voice = { src, gain, nodes: [] };
          src.loop = !!looping;
          src.buffer = a.bank.get(key);
          src.playbackRate.value = rate;
          gain.gain.value = volume;
          if (!pan) src.connect(gain);
          else {
            const split = a.ctx.createChannelSplitter(2), join = a.ctx.createChannelMerger(2);
            voice.nodes.push(split, join);
            src.connect(split);
            for (let c = 0; c < 2; c++) {
              const level = a.ctx.createGain();
              level.gain.value = 1 - Math.max(0, c ? -pan : pan);
              split.connect(level, c % src.buffer.numberOfChannels);
              level.connect(join, 0, c);
              voice.nodes.push(level);
            }
            join.connect(gain);
          }
          gain.connect(a.ctx.destination);
          src.onended = () => finish(a, slot, voice, false);
          src.start();
          a.voices.set(slot, voice);
          idle(a);
          return 1;
        } catch { return 0; }
      },
    },
    dispose() {
      for (const event of gestures) doc.removeEventListener(event, unlock, true);
      devices?.removeEventListener("devicechange", changed);
      for (const a of apps.values()) close(a);
    },
  };
}
