// Optional host for app-owned PCM clips. Buffer allocation needs no output device.
const Cold = 0, Warming = 1, Ready = 2, Resting = 3, NoDevice = 4, Locked = 5;

export function connectSound(context) {
  const doc = context.canvas.ownerDocument;
  const win = doc.defaultView;
  const mic = inputs(win, () => survey());
  const speech = speechOutput(win, () => context.wake());
  const panel = nowPlaying(win, () => context.wake());
  const devices = win.navigator?.mediaDevices;
  const apps = new Map(), readers = new Map();
  function offline(n, data) {
    const bytes = new Uint8Array(n);
    for (let i = 0; i < n; i++) bytes[i] = data.charCodeAt(i >> 1) >> (8 * (i & 1));
    return Promise.resolve().then(() =>
      new win.OfflineAudioContext(2, 1, 48000).decodeAudioData(bytes.buffer));
  }
  const gestures = ["pointerup", "click", "keydown"];
  let serial = 0, activated = false;
  let listen, chosen = "", known = [], surveys = 0;

  // Asks for no permission. Until the page has one the browser gives no ids.
  async function survey() {
    if (!listen) return;
    const turn = ++surveys;
    const all = await devices.enumerateDevices().catch(() => []);
    if (!listen || turn !== surveys) return;
    known = all.filter(d => !["", "default", "communications"].includes(d.deviceId) && d.kind.startsWith("audio"));
    for (const a of apps.values()) route(a.ctx);
    listen(known.map(d => {
      const system = all.some(x => x.deviceId === "default" && x.kind === d.kind &&
        x.groupId === d.groupId && x.label.endsWith(d.label));
      const kind = d.kind === "audioinput" ? "i" : "o";
      return [system ? kind.toUpperCase() : kind, d.deviceId, d.label, ""].join("\0");
    }).join(""));
    context.wake();
  }

  function route(ctx) {
    const id = known.some(d => d.kind === "audiooutput" && d.deviceId === chosen) ? chosen : "";
    // Its own sinkId lags behind while a change is on the way.
    if (!ctx?.setSinkId || (ctx.wish ?? ctx).sinkId === id) return;
    const wish = ctx.wish = { sinkId: id };
    const settle = () => { if (ctx.wish === wish) ctx.wish = null; };
    wish.done = ctx.setSinkId(id).then(settle, settle);
  }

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
      const s = a.stream;
      const ctx = a.ctx ??= new win.AudioContext(s && { sampleRate: s.rate });
      route(ctx);
      if (s) s.loading ??= attach(a, ctx, s).catch(error => {
        s.loading = null;
        throw error;
      });
      ctx.onstatechange = () => {
        if (a.ctx !== ctx || a.state === Resting || a.state === Warming || (s && !s.node)) return;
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
      const others = [s?.loading, ctx.wish?.done].filter(Boolean), resumed = ctx.resume();
      (others.length ? Promise.all([resumed, ...others]) : resumed).then(() => {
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

  async function attach(a, ctx, s) {
    await addWorklet(ctx, streamWorklet);
    if (a.ctx !== ctx) return;
    const node = s.node = new win.AudioWorkletNode(ctx, "nb-stream", {
      numberOfInputs: 0, outputChannelCount: [s.channels], processorOptions: { gain: s.gain, paused: s.paused },
    });
    node.port.onmessage = ({ data }) => {
      Object.assign(s, data);
      if (data.done) context.wake();
    };
    node.connect(ctx.destination);
    s.queue.forEach(m => node.port.postMessage(m));
    s.queue = { push: m => node.port.postMessage(m) };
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
    survey();
    for (const a of apps.values()) {
      if (!a.wanted || !activated || a.state === Resting) continue;
      if (a.stream) {
        // Its context goes along with the system, a new one would lose the queue.
        if (a.state === NoDevice) enable(a);
        continue;
      }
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

  function sound_open() {
    const id = ++serial;
    apps.set(id, { id, state: activated ? Cold : Locked, turn: 0,
      bank: new Map(), voices: new Map(), ctx: null, timer: 0 });
    return id;
  }

  for (const event of gestures) doc.addEventListener(event, unlock, true);
  devices?.addEventListener("devicechange", changed);
  return {
    imports: {
      ...mic.imports,
      ...speech.imports,
      panel_send: panel.panel_send, panel_poll: panel.panel_poll,
      pcm_open(data, n) {
        if (!win.OfflineAudioContext || n <= 0 || n > 16777216) return 0;
        const id = ++serial, r = { state: 0, at: 0 };
        readers.set(id, r);
        offline(n, data).then(b => {
          if (!readers.has(id)) return;
          if (b.numberOfChannels > 8 || !b.length) r.state = -1;
          else if (b.length > 600 * b.sampleRate) r.state = -2;
          else r.b = b;
        }, () => { r.state = -3; }).finally(() => {
          if (readers.has(id)) context.wake();
        });
        return id;
      },
      pcm_info(id, op) {
        const r = readers.get(id);
        if (op === 4) { readers.delete(id); return 0; }
        if (!r?.b) return r?.state ?? -3;
        const b = r.b;
        return [Math.min(16384, b.length - r.at) || -4, b.sampleRate, b.numberOfChannels, b.length][op];
      },
      pcm_read(id) {
        const r = readers.get(id), b = r.b, end = Math.min(r.at + 16384, b.length);
        const block = new Int16Array((end - r.at) * b.numberOfChannels);
        for (let c = 0; c < b.numberOfChannels; c++) {
          const src = b.getChannelData(c);
          for (let i = r.at; i < end; i++)
            block[(i-r.at)*b.numberOfChannels+c] = Math.max(-32768, Math.min(32767, Math.round(src[i]*32768)));
        }
        r.at = end;
        let text = "";
        for (let i = 0; i < block.length; i += 8192) text += String.fromCharCode(...block.subarray(i,i+8192));
        return text;
      },
      sound_open,
      sound_watch(f) {
        if (!devices?.enumerateDevices) return;
        listen = f;
        survey();
      },
      sound_choose(id) {
        if (!win.AudioContext?.prototype.setSinkId) return 0;
        chosen = id;
        for (const a of apps.values()) route(a.ctx);
        return 1;
      },
      stream_open(rate, channels, frames, gain) {
        if (!win.AudioWorkletNode) return 0;
        const id = sound_open(), a = apps.get(id);
        a.loaded = true;
        a.stream = { rate, channels, frames, gain, written: 0, read: 0, underruns: 0, done: false, queue: [] };
        return id;
      },
      stream_cmd(id, op, arg) {
        const s = apps.get(id)?.stream;
        if (!s) return 0;
        switch (op) {
          case 0: return s.frames - (s.written - s.read);
          case 1: return s.underruns;
          case 2: s.queue.push({ finished: true }); break;
          case 3: return +s.done;
          // Before there is a processor only the last one of each counts.
          case 4: s.paused = !!arg; s.node?.port.postMessage({ paused: s.paused }); break;
          case 5: s.gain = arg; s.node?.port.postMessage({ gain: arg }); break;
        }
        return 0;
      },
      stream_write(id, data) {
        const s = apps.get(id)?.stream;
        if (!s) return;
        const units = new Uint16Array(data.length);
        for (let i = 0; i < units.length; i++) units[i] = data.charCodeAt(i);
        const block = new Float32Array(units.buffer);
        s.written += block.length / s.channels;
        s.queue.push(block);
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
        offline(n, data).then(buffer => {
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
      listen = null;
      panel.clear();
      speech.close();
      mic.dispose();
      readers.clear();
      for (const event of gestures) doc.removeEventListener(event, unlock, true);
      devices?.removeEventListener("devicechange", changed);
      for (const a of apps.values()) close(a);
    },
  };
}

async function addWorklet(ctx, code) {
  const url = URL.createObjectURL(new Blob(["(" + code + ")()"], { type: "text/javascript" }));
  try { await ctx.audioWorklet.addModule(url); }
  finally { URL.revokeObjectURL(url); }
}

// Runs on the audio thread, with the rules of nb_stream.h.
function streamWorklet() {
  class Stream extends AudioWorkletProcessor {
    constructor({ processorOptions: { gain, paused } }) {
      super();
      Object.assign(this, { gain, paused, level: gain, blocks: [], at: 0, read: 0, underruns: 0, tail: 0, turn: 0 });
      this.port.onmessage = ({ data }) => {
        if (data instanceof Float32Array) this.blocks.push(data);
        else Object.assign(this, data);
      };
    }
    process(_, [out]) {
      const c = out.length, step = 200 / sampleRate;
      const { read, underruns } = this;
      if (!read) this.level = this.paused ? 0 : this.gain;
      for (let i = 0; i < out[0].length; i++) {
        const move = (this.paused ? 0 : this.gain) - this.level;
        this.level += Math.min(step, Math.max(-step, move));
        const block = this.blocks[0];
        if (block && this.paused && !this.level) continue;
        if (block) {
          for (let k = 0; k < c; k++) out[k][i] = block[this.at++] * this.level;
          this.read++;
          this.starved = false;
          if (this.at === block.length) { this.blocks.shift(); this.at = 0; }
        } else if (this.finished) this.tail++;
        else if (this.read && !this.paused && !this.starved) {
          this.starved = true;
          this.underruns++;
        }
      }
      const done = this.tail >= sampleRate / 5;
      this.moved ||= read !== this.read || underruns !== this.underruns;
      if (done || (this.moved && ++this.turn % 4 === 0)) {
        this.port.postMessage({ read: this.read, underruns: this.underruns, done });
        this.moved = false;
      }
      return !done;
    }
  }
  registerProcessor("nb-stream", Stream);
}

// Runs on the audio thread. Only a pull or the final flush transfers samples.
function recorderWorklet() {
  class Recorder extends AudioWorkletProcessor {
    constructor({ processorOptions: { limit } }) {
      super();
      this.remaining = limit || Infinity;
      this.ring = new Int16Array(10 * sampleRate);
      this.write = this.read = 0;
      this.port.onmessage = ({ data }) => this.send(data);
    }
    send(end) {
      if (this.ended) return;
      const n = this.write - this.read;
      const block = new Int16Array(n);
      for (let i = 0; i < n; i++) block[i] = this.ring[this.read++ % this.ring.length];
      this.ended = end;
      this.port.postMessage({ end, block }, [block.buffer]);
    }
    process(inputs) {
      const data = inputs[0]?.[0];
      if (this.ended || !data) return !this.ended;
      for (let i = 0; i < data.length; i++) {
        if (this.write - this.read === this.ring.length) { this.send(5); return false; }
        this.ring[this.write++ % this.ring.length] = Math.max(-32768, Math.min(32767, data[i] * 32768));
        if (!--this.remaining) { this.send(3); return false; }
      }
      return true;
    }
  }
  registerProcessor("nb-recorder", Recorder);
}

function inputs(win, granted) {
  let serial = 0, permission = 0;
  const sessions = new Map();
  const stopTracks = stream => stream?.getTracks().forEach(t => t.stop());
  function release(s) {
    stopTracks(s.stream);
    s.stream = null;
    s.node?.disconnect();
    s.node = null;
    s.ctx?.close().catch(() => {});
    s.ctx = null;
  }
  async function start(s, limit) {
    try {
      if (!win.navigator.mediaDevices?.getUserMedia) { s.state = 6; return; }
      if (!win.navigator.userActivation?.isActive) { s.state = 7; return; }
      const stream = await win.navigator.mediaDevices.getUserMedia({ audio: true });
      if (s.state !== 1) return stopTracks(stream);
      permission = 1;
      granted();
      s.stream = stream;
      const ctx = s.ctx = new win.AudioContext({ sampleRate: 48000 });
      if (ctx.sampleRate > 48000) throw Error("sample rate");
      s.rate = ctx.sampleRate;
      await addWorklet(ctx, recorderWorklet);
      await ctx.resume();
      if (s.state !== 1) return;
      const node = s.node = new win.AudioWorkletNode(ctx, "nb-recorder", {
        numberOfOutputs: 0, processorOptions: { limit },
      });
      node.port.onmessage = ({ data: { end, block } }) => {
        if (s.node !== node) return;
        s.busy = false;
        if (block.length) s.blocks.push(block);
        if (end) { s.state = end; release(s); }
      };
      node.onprocessorerror = () => { s.state = 7; release(s); };
      stream.getAudioTracks()[0].onended = () => node.port.postMessage(7);
      ctx.createMediaStreamSource(stream).connect(node);
      s.state = 2;
    } catch (e) {
      if (s.state === 1) {
        s.state = e.name === "NotAllowedError" ? 4 : e.name === "NotFoundError" ? 6 : 7;
        if (s.state === 4) permission = 2;
        release(s);
      }
    }
  }
  function close(s) { s.state = 3; release(s); }
  return {
    imports: {
      mic_open(limit) {
        const s = { state: 1, blocks: [], rate: 0 };
        sessions.set(++serial, s);
        start(s, limit);
        return serial;
      },
      mic_cmd(id, op) {
        if (!id) return win.navigator.mediaDevices?.getUserMedia ? permission : 3;
        const s = sessions.get(id);
        if (!s) return 7;
        if (!op) return s.state;
        if (op === 1) return s.rate;
        if (op === 3) { sessions.delete(id); close(s); }
        else if (s.node) { stopTracks(s.stream); s.node.port.postMessage(3); }
        else if (s.state === 1) close(s);
        return 0;
      },
      mic_pull(id) {
        const s = sessions.get(id);
        if (!s) return "";
        if (!s.blocks.length && s.node && !s.busy) {
          s.busy = true;
          s.node.port.postMessage(0);
        }
        const b = s.blocks.shift();
        let text = "";
        if (b) for (let i = 0; i < b.length; i += 8192)
          text += String.fromCharCode(...b.subarray(i, i + 8192));
        return text;
      },
    },
    dispose() { for (const s of sessions.values()) close(s); sessions.clear(); },
  };
}

// Only HTML media tracks are eligible. A Web Audio voice cannot promise a session.
function nowPlaying(win, wake) {
  const keys = ["play", "pause", "stop", "previoustrack", "nexttrack", "seekto"];
  let session, pending, cover, bits = 0;
  function clear() {
    if (!session) return;
    pending = null;
    for (const key of keys) try { session.setActionHandler(key, null); } catch {}
    try { session.setPositionState?.(); } catch {}
    try { session.metadata = null; session.playbackState = "none"; } catch {}
    if (cover) win.URL.revokeObjectURL(cover);
    session = cover = null;
    bits = 0;
  }
  function panel_send(mode, title, artist, png, n, mask, position, duration, rate) {
    try {
      if (mode !== 1) {
        clear();
        if (mode !== 2 || !win.MediaMetadata || !win.navigator?.mediaSession?.setActionHandler) return 0;
        session = win.navigator.mediaSession;
        pending = [];
        if (n) {
          const bytes = new Uint8Array(n);
          for (let i = 0; i < n; i++) bytes[i] = png.charCodeAt(i >> 1) >> (i % 2 * 8);
          cover = win.URL.createObjectURL(new Blob([bytes], { type: "image/png" }));
        }
        session.metadata = new win.MediaMetadata({title, artist, artwork: cover ? [{src: cover, type: "image/png"}] : []});
        bits = 64 | 128;
      }
      if (!session) return 0;
      const queue = pending;
      bits &= ~63;
      keys.forEach((key, i) => {
          const bit = 1 << i;
          try {
            session.setActionHandler(key, mask & bit ? event => {
              if (queue !== pending || queue.length === 16) return;
              if (bit === 32 && !(event.seekTime >= 0 && Number.isFinite(event.seekTime))) return;
              queue.push(bit === 32 ? event.seekTime : -bit);
              wake();
            } : null);
            bits |= mask & bit;
          } catch {}
      });
      session.playbackState = rate ? "playing" : "paused";
      if (session.setPositionState) {
        bits &= ~256;
        try {
          if (duration) {
            session.setPositionState({duration, position, playbackRate: rate || 1});
            bits |= 256;
          } else session.setPositionState();
        } catch {}
      }
      return bits;
    } catch { clear(); return 0; }
  }
  function panel_poll() {
    const command = pending?.shift() ?? -64;
    if (pending?.length) wake();
    return command;
  }
  return { panel_send, panel_poll, clear };
}

function speechOutput(win, wake) {
  let serial = 0, active;
  function close() {
    if (!active) return;
    const ended = active.done;
    active = null;
    const engine = win.speechSynthesis;
    if (!ended) engine.cancel();
    if (engine.paused) engine.resume();
  }
  return {close, imports: {
    speaker(i) {
      const v = win.speechSynthesis?.getVoices()[i];
      return v ? [v.voiceURI,v.name,v.lang].join("\t") : "";
    },
    say(text, id, rate, pitch, volume) {
      const engine = win.speechSynthesis;
      if (active || !engine || engine.speaking || engine.pending) return 0;
      try {
        const u = new win.SpeechSynthesisUtterance(text);
        if (id) {
          const voice = engine.getVoices().find(v => v.voiceURI === id);
          if (!voice) return 0;
          u.voice = voice;
          u.lang = voice.lang;
        }
        Object.assign(u, {rate,pitch,volume});
        const a = active = {id: ++serial, queue: [], done: false};
        const emit = code => {
          if (active !== a || a.done) return;
          a.done = code < 0;
          a.queue.push(code);
          wake();
        };
        let words;
        u.onboundary = e => {
          if (e.name === "sentence") return;
          const i = e.charIndex;
          if (!Number.isInteger(i) || i < 0 || i >= text.length) return emit(1);
          let n = e.charLength;
          if (!n) {
            if (win.Intl?.Segmenter) {
              words ??= new win.Intl.Segmenter(undefined, {granularity:"word"}).segment(text);
              const s = words.containing(i);
              n = s.index + s.segment.length - i;
            } else n = text.slice(i).match(/^[\p{L}\p{M}\p{N}]+|^./u)?.[0].length;
          }
          emit(n > 0 && i + n <= text.length ? ((i+n) << 16) | i : 1);
        };
        u.onend = () => emit(-1);
        u.onerror = () => emit(-2);
        engine.speak(u);
        return a.id;
      } catch { active = null; return 0; }
    },
    speech_cmd(id, op) {
      const engine = win.speechSynthesis, Utterance = win.SpeechSynthesisUtterance;
      if (!id) return engine?.speak && Utterance ? 1 | (engine.pause && engine.resume ? 2 : 0) |
        ("onboundary" in Utterance.prototype ? 4 : 0) : 0;
      if (!active || active.id !== id) return op ? 0 : -2;
      if (!op) return active.queue.shift() ?? 0;
      try {
        if (op === 3) close();
        else if (op === 1) engine.pause();
        else engine.resume();
        return 1;
      } catch { return 0; }
    },
  }};
}
