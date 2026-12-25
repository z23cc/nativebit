import { test } from "node:test";
import assert from "node:assert/strict";
import { connectSound } from "../sound.mjs";

function fixture() {
  const events = new Map(), timers = new Map(), contexts = [], sources = [];
  let denied = false;
  const devices = new EventTarget();
  const win = {
    navigator: { mediaDevices: devices },
    setTimeout(f, ms) {
      assert.equal(ms, 30000);
      timers.set(f, ms);
      return f;
    },
    clearTimeout(f) { timers.delete(f); },
    AudioBuffer: class {
      constructor(options) {
        this.numberOfChannels = options.numberOfChannels;
        this.data = Array.from({ length: this.numberOfChannels }, () => new Float32Array(options.length));
      }
      getChannelData(c) { return this.data[c]; }
    },
    AudioContext: class {
      constructor() { contexts.push(this); }
      async close() { this.state = "closed"; }
      async resume() {
        if (denied) throw new DOMException("", "NotAllowedError");
        this.state = "running";
      }
      async suspend() { this.state = "suspended"; }
      createBufferSource() {
        const s = {
          playbackRate: {}, start() { this.started = true; }, stop() { this.stopped = true; },
          connect(g) { this.g = g; }, disconnect() {},
        };
        sources.push(s);
        return s;
      }
      createGain() { return { gain: {}, connect() {}, disconnect() {} }; }
    }
  };
  const doc = {
    defaultView: win,
    addEventListener(type, f) { events.set(type, f); },
    removeEventListener(type) { events.delete(type); }
  };
  const host = connectSound({ canvas: { ownerDocument: doc }, wake() {} });
  const api = host.imports;
  const id = api.sound_open();
  const cmd = (op, arg = 0) => api.sound_cmd(id, op, arg);
  const load = () => {
    assert.equal(api.sound_alloc(id, 7, 2, 2, 44100), 1);
    assert.equal(api.sound_chunk(id, 7, 0, String.fromCharCode(0x8000, 16384)), 1);
    assert.equal(api.sound_chunk(id, 7, 1, String.fromCharCode(0, 0xd800)), 1);
    cmd(1);
  };
  return { cmd, contexts, dispose: host.dispose, load, sources, timers, events,
    play: i => api.sound_play(id, i, 7, .6, 1.5),
    deny(value) { denied = value; },
    change() { devices.dispatchEvent(new Event("devicechange")); },
    async click(ok = true) { events.get("click")({ isTrusted: ok }); await Promise.resolve(); },
    rest() {
      for (const f of [...timers.keys()]) { timers.delete(f); f(); }
    },
  };
}

test("loading before a gesture never opens a context or queues a click", async () => {
  const f = fixture();
  f.load();
  assert.equal(f.cmd(0), 5);
  assert.equal(f.play(0), 0);
  await f.click(false);
  assert.equal(f.contexts.length, 0);
  await f.click();
  assert.equal(f.sources.length, 0);
  assert.equal(f.cmd(0), 2);
  assert.equal(f.play(0), 1);
  const s = f.sources[0];
  assert.equal(s.playbackRate.value, 1.5);
  assert.equal(s.g.gain.value, .6);
  assert.deepEqual([...s.buffer.getChannelData(0)], [-1, 0]);
  assert.deepEqual([...s.buffer.getChannelData(1)], [.5, -.3125]);
  f.dispose();
  assert.ok(s.stopped);
  assert.equal(f.events.size + f.timers.size, 0);
});

test("prewarm alone has no timer, track holds the graph, two overlapping starts survive rest", async () => {
  const f = fixture();
  f.cmd(1);
  await f.click();
  assert.equal(f.timers.size, 0);
  f.load();
  assert.equal(f.timers.size, 1);
  f.cmd(5, 1);
  assert.equal(f.timers.size, 0);
  f.cmd(5, 0);
  f.rest();
  assert.equal(f.cmd(0), 3);
  assert.equal(f.play(0), 1);
  assert.equal(f.play(1), 1);
  await Promise.resolve();
  assert.equal(f.cmd(0), 2);
  assert.equal(f.timers.size, 0);
  assert.equal(f.sources[0].buffer, f.sources[1].buffer);
  const stale = f.sources[0].onended;
  f.cmd(3, 0);
  f.play(0);
  stale();
  assert.equal(f.cmd(2, 0), 1);
  f.sources[2].onended();
  f.sources[1].onended();
  assert.equal(f.timers.size, 1);
  f.dispose();
});

// The real processor on a graph that renders when it is told to.
function streaming() {
  let click, processor, refuse = true, sent = [];
  class Context {
    async resume() { this.state = "running"; this.onstatechange?.(); }
    async close() {}
    audioWorklet = { addModule: async url => {
      const code = await (await fetch(url)).text();
      if (refuse) throw Error("policy");
      const Processor = class { port = { postMessage: m => processor.node.port.onmessage({ data: m }) }; };
      new Function("AudioWorkletProcessor", "registerProcessor", "sampleRate", code)(
        Processor, (_, type) => { processor = type; }, 8000);
    } };
  }
  const win = {
    navigator: {}, setTimeout: () => 0, clearTimeout() {}, AudioContext: Context,
    AudioWorkletNode: class {
      port = { postMessage: data => { sent.push(data); processor.port.onmessage({ data }); } };
      constructor(_ctx, _name, options) { processor = new processor(options); processor.node = this; }
      connect() {}
    },
  };
  const host = connectSound({ wake() {}, canvas: { ownerDocument: { defaultView: win,
    addEventListener(type, f) { if (type === "click") click = f; }, removeEventListener() {} } } });
  const api = host.imports, id = api.stream_open(8000, 1, 800, 1);
  api.sound_cmd(id, 1, 0);
  return { sent, dispose: host.dispose,
    cmd: (op, arg) => api.stream_cmd(id, op, arg), state: () => api.sound_cmd(id, 0),
    write(n) { if (n) api.stream_write(id, String.fromCharCode(...new Uint16Array(new Float32Array(n).fill(1).buffer))); },
    async click(ok) {
      refuse = !ok;
      click({ isTrusted: true });
      const during = api.sound_cmd(id, 0);
      await new Promise(r => setTimeout(r, 20));
      return during;
    },
    render(blocks) {
      const all = [];
      for (let i = 0; i < blocks; i++) {
        const out = new Float32Array(128);
        processor.process([], [[out]]);
        all.push(...out);
      }
      return all;
    } };
}

test("a stream is ready with its processor, and keeps only the last gain until then", async () => {
  const f = streaming();
  assert.equal(await f.click(false), 1);
  assert.equal(f.state(), 4);
  for (let i = 0; i < 1000; i++) f.cmd(5, i % 2);
  f.cmd(5, 0);
  f.cmd(4, 1);
  f.write(400);
  assert.equal(await f.click(true), 1);
  assert.equal(f.state(), 2);
  assert.equal(f.sent.length, 1);
  // Paused, then muted before the first frame.
  assert.ok(f.render(4).every(v => v === 0) && f.cmd(0) === 400);
  f.cmd(4, 0);
  assert.ok(f.render(4).every(v => v === 0) && f.cmd(0) === 800);
  f.dispose();
});

test("the smallest buffer lasts when it is filled up each turn, and ends in a pause", async () => {
  const f = streaming();
  await f.click(true);
  for (let i = 0; i < 100; i++) {
    f.write(f.cmd(0));
    assert.ok(f.render(1).every(v => v === 1));
  }
  assert.equal(f.cmd(1), 0);
  f.cmd(2);
  f.render(7);
  f.cmd(4, 1);
  f.render(13);
  assert.equal(f.cmd(3), 1);
  f.dispose();
});

test("denial is observable, endpoint change drops voices and restores ready without an app call", async () => {
  const f = fixture();
  f.deny(true);
  f.load();
  await f.click();
  assert.equal(f.cmd(0), 5);
  f.deny(false);
  await f.click();
  for (let i = 0; i < 16; i++) assert.equal(f.play(i), 1);
  f.change();
  await Promise.resolve();
  assert.equal(f.cmd(0), 2);
  assert.equal(f.contexts[0].state, "closed");
  assert.ok(f.sources.every(s => s.stopped));
  assert.equal(f.play(0), 1);
  f.cmd(6);
  assert.equal(f.contexts[1].state, "closed");
  assert.equal(f.timers.size, 0);
  f.dispose();
});

test("capture requires user activation and disposes a late grant without creating a graph", async () => {
  const events = new Map();
  let requests = 0, stopped = 0, grant;
  const win = {
    navigator: {
      userActivation: { isActive: false },
      mediaDevices: {
        addEventListener() {}, removeEventListener() {},
        getUserMedia: () => { ++requests; return new Promise(resolve => grant = resolve); },
      },
    },
    AudioContext: class { constructor() { assert.fail("unexpected audio context"); } },
  };
  const host = connectSound({ canvas: { ownerDocument: {
    defaultView: win,
    addEventListener(k, f) { events.set(k, f); },
    removeEventListener(k) { events.delete(k); },
  } } });
  const api = host.imports;
  assert.equal(api.mic_cmd(0, 0), 0);
  assert.equal(api.mic_cmd(api.mic_open(0), 0), 7);
  assert.equal(requests, 0);
  win.navigator.userActivation.isActive = true;
  const handle = api.mic_open(0);
  assert.equal(api.mic_cmd(handle, 0), 1);
  api.mic_cmd(handle, 3);
  grant({ getTracks() { return [{ stop() { ++stopped; } }]; } });
  await Promise.resolve();
  assert.equal(requests, 1);
  assert.equal(stopped, 1);
  host.dispose();
});

test("panel releases targets, old commands and cover URLs on every owner change", () => {
  const actions = new Map(), revoked = [], frames = [];
  const session = {
    setActionHandler(key, fn) {
      if (key === "nexttrack") throw Error("unsupported");
      actions.set(key, fn);
    },
    setPositionState(info) { frames.push(info); },
  };
  const win = {
    navigator: {mediaSession: session},
    MediaMetadata: class { constructor(info) { Object.assign(this,info); } },
    URL: {createObjectURL: b => "blob:" + b.size, revokeObjectURL: src => revoked.push(src)},
  };
  const doc = {defaultView: win, addEventListener() {}, removeEventListener() {}};
  let wakes = 0;
  const host = connectSound({canvas:{ownerDocument:doc}, wake() { wakes++; }});
  const {panel_send: send, panel_poll: poll} = host.imports;
  assert.equal(send(3,"voice","","",0,4,0,1,1),0);
  assert.equal(actions.size,0);
  assert.equal(send(2,"A","artist","XY",3,50,1,3,1),448 | 34);
  assert.equal(session.metadata.artwork[0].src,"blob:3");
  assert.equal(actions.get("play"),null);
  const old = actions.get("pause");
  old();
  assert.equal(wakes,1);
  const first = session.metadata;
  assert.equal(send(1,"A","artist","",0,33,1,3,0),448 | 33);
  assert.equal(session.metadata, first);
  assert.deepEqual(revoked, []);
  assert.equal(poll(),-2);
  assert.equal(send(2,"B","","",0,33,1,3,0),448 | 33);
  assert.deepEqual(revoked, ["blob:3"]);
  old();
  assert.equal(poll(),-64);
  assert.equal(actions.get("pause"),null);
  actions.get("seekto")({seekTime: 1.75});
  actions.get("play")();
  assert.equal(wakes,3);
  assert.equal(poll(),1.75);
  assert.equal(wakes,4);
  assert.equal(poll(),-1);
  assert.equal(poll(),-64);
  assert.deepEqual(frames.at(-1),{position:1, duration:3, playbackRate:1});
  assert.equal(session.playbackState,"paused");
  host.dispose();
  assert.equal(actions.get("play"),null);
  assert.equal(session.metadata,null);
  assert.equal(session.playbackState,"none");
  assert.equal(wakes,4);
});

test("the list of devices follows the browser, and so does a chosen output", async () => {
  const device = (kind, deviceId, label, groupId = deviceId) => ({ kind, deviceId, label, groupId });
  const a = device("audiooutput", "a", "Speakers"), b = device("audiooutput", "b", "Headset");
  let all = [device("audiooutput", "", ""), device("videoinput", "v", "Camera")];
  const sinks = [], lists = [], doc = new EventTarget(), devices = new EventTarget();
  devices.enumerateDevices = async () => all;
  class AudioContext {
    async resume() { this.state = "running"; }
    async close() {}
    sinkId = "";
    async setSinkId(id) { sinks.push(id); this.sinkId = id; }
  }
  doc.defaultView = { AudioContext, navigator: { mediaDevices: devices }, setTimeout() {}, clearTimeout() {} };
  const host = connectSound({ canvas: { ownerDocument: doc }, wake() {} });
  const { sound_open, sound_cmd, sound_watch, sound_choose } = host.imports;
  const settle = () => new Promise(done => setImmediate(done));
  const change = async list => { all = list; devices.dispatchEvent(new Event("devicechange")); await settle(); };
  sound_watch(text => lists.push(text));
  await settle();
  assert.deepEqual(lists, [""]);
  await change([device("audiooutput", "default", "Default - Speakers", "a"), a, b, device("audioinput", "m", "Mic")]);
  assert.equal(lists.at(-1), "O\0a\0Speakers\0o\0b\0Headset\0i\0m\0Mic\0");
  const id = sound_open();
  // Only a trusted gesture starts a context, so this one gets none.
  assert.equal(sound_choose("b"), 1);
  sound_cmd(id, 1, 0);
  assert.deepEqual(sinks, []);
  const click = new Event("click");
  Object.defineProperty(click, "isTrusted", { value: true });
  doc.dispatchEvent(click);
  await settle();
  assert.deepEqual(sinks, ["b"]);
  sound_choose("");
  sound_choose("b");
  assert.deepEqual(sinks, ["b", "", "b"]);
  await change([a]);
  assert.equal(sinks.at(-1), "");
  delete AudioContext.prototype.setSinkId;
  assert.equal(sound_choose("a"), 0);
  const count = lists.length;
  host.dispose();
  await change([a, b]);
  assert.equal(lists.length, count);
});

test("a refused output, one on its way and an old list leave the last choice in place", async () => {
  const device = id => ({ kind: "audiooutput", deviceId: id, label: id, groupId: id });
  const calls = [], reads = [], lists = [], doc = new EventTarget(), devices = new EventTarget();
  devices.enumerateDevices = () => new Promise(done => reads.push(done));
  let context, resumed = 0;
  class AudioContext {
    constructor() { context = this; }
    sinkId = "";
    async resume() { resumed++; this.state = "running"; }
    async close() {}
    setSinkId(id) {
      return new Promise((ok, refuse) => calls.push({ id, ok: () => { this.sinkId = id; ok(); }, refuse }));
    }
  }
  doc.defaultView = { AudioContext, navigator: { mediaDevices: devices }, setTimeout() {}, clearTimeout() {} };
  const { sound_open, sound_cmd, sound_watch, sound_choose } =
    connectSound({ canvas: { ownerDocument: doc }, wake() {} }).imports;
  const settle = () => new Promise(done => setImmediate(done));
  const end = async (n, how) => { calls[n][how](); await settle(); };
  sound_watch(text => lists.push(text));
  // The second list is there before the first.
  devices.dispatchEvent(new Event("devicechange"));
  reads[1]([device("a"), device("b")]);
  await settle();
  reads[0]([]);
  await settle();
  assert.deepEqual(lists, ["o\0a\0a\0o\0b\0b\0"]);
  const id = sound_open();
  sound_choose("a");
  sound_cmd(id, 1, 0);
  const click = new Event("click");
  Object.defineProperty(click, "isTrusted", { value: true });
  doc.dispatchEvent(click);
  assert.deepEqual([calls[0].id, resumed], ["a", 1]);
  await settle();
  assert.equal(sound_cmd(id, 0, 0), 1);
  // A choice while the start waits is waited for as well.
  sound_choose("b");
  await end(0, "ok");
  assert.equal(sound_cmd(id, 0, 0), 1);
  sound_choose("a");
  await end(1, "ok");
  assert.equal(sound_cmd(id, 0, 0), 1);
  await end(2, "ok");
  assert.equal(sound_cmd(id, 0, 0), 2);
  // A plays, B is refused, so the system's output is a change.
  sound_choose("b");
  await end(3, "refuse");
  sound_choose("");
  assert.equal(calls[4].id, "");
  await end(4, "ok");
  // The refusal of A comes after the choice of B.
  sound_choose("a");
  sound_choose("b");
  await end(5, "refuse");
  sound_choose("b");
  assert.equal(calls.length, 7);
  await end(6, "ok");
  assert.equal(context.sinkId, "b");
  sound_choose("");
  assert.equal(calls[7].id, "");
});

test("a refused output still lets the sound start", async () => {
  const doc = new EventTarget(), devices = new EventTarget();
  devices.enumerateDevices = async () => [{ kind: "audiooutput", deviceId: "a", label: "", groupId: "" }];
  class AudioContext {
    sinkId = "";
    async resume() { this.state = "running"; }
    async setSinkId() { throw new DOMException("", "NotAllowedError"); }
  }
  doc.defaultView = { AudioContext, navigator: { mediaDevices: devices }, setTimeout() {}, clearTimeout() {} };
  const { sound_open, sound_cmd, sound_watch, sound_choose } =
    connectSound({ canvas: { ownerDocument: doc }, wake() {} }).imports;
  const settle = () => new Promise(done => setImmediate(done));
  sound_watch(() => {});
  await settle();
  const id = sound_open();
  sound_choose("a");
  sound_cmd(id, 1, 0);
  const click = new Event("click");
  Object.defineProperty(click, "isTrusted", { value: true });
  doc.dispatchEvent(click);
  await settle();
  assert.equal(sound_cmd(id, 0, 0), 2);
});

test("stop and dispose cancel paused speech before resuming the page queue", () => {
  const started = [];
  const engine = {
    paused: false,
    speak(u) { this.current = u; if (!this.paused) started.push(u.text); },
    pause() { this.paused = true; },
    cancel() { this.current = null; },
    resume() { this.paused = false; if (this.current) started.push(this.current.text); },
  };
  const win = {speechSynthesis:engine, SpeechSynthesisUtterance:class { constructor(text) { this.text = text; } }};
  const doc = {defaultView:win,addEventListener(){},removeEventListener(){}};
  const host = connectSound({canvas:{ownerDocument:doc},wake(){}});
  const {say,speech_cmd:cmd} = host.imports;
  const h = say("First","",1,1,1);
  cmd(h,1);
  cmd(h,3);
  const next = say("Next","",1,1,1);
  assert.deepEqual(started,["First","Next"]);
  cmd(next,1);
  host.dispose();
  assert.equal(engine.paused,false);
  assert.deepEqual(started,["First","Next"]);
});

test("speech uses real UTF-16 starts, derives missing ends and drops late events", () => {
  class Utterance { constructor(text) { this.text = text; } }
  Utterance.prototype.onboundary = null;
  const said = [], turns = [];
  const engine = {
    speak(u) { said.push(u); }, cancel() { turns.push("stop"); },
    pause() { turns.push("pause"); }, resume() { turns.push("resume"); },
    getVoices: () => [{name:"Test",lang:"en-US",voiceURI:"test"}],
  };
  const win = {speechSynthesis:engine, SpeechSynthesisUtterance:Utterance, Intl};
  const doc = {defaultView:win,addEventListener(){},removeEventListener(){}};
  const host = connectSound({canvas:{ownerDocument:doc},wake(){}});
  const {speaker,say,speech_cmd:cmd} = host.imports;
  assert.equal(cmd(0,0),7);
  assert.equal(speaker(0),"test\tTest\ten-US");
  const h = say("Red 🐦 blue sky.","test",1.5,.75,.5);
  const u = said[0];
  assert.deepEqual([u.voice.name,u.rate,u.pitch,u.volume],["Test",1.5,.75,.5]);
  u.onboundary({charIndex:4,charLength:2});
  u.onboundary({charIndex:7});
  u.onboundary({name:"sentence",charIndex:12});
  u.onboundary({name:"word"});
  assert.deepEqual([cmd(h,0),cmd(h,0),cmd(h,0),cmd(h,0)],[6<<16|4,11<<16|7,1,0]);
  cmd(h,1); cmd(h,2); cmd(h,3);
  const next = say("Hello","",1,1,1);
  u.onboundary({charIndex:12});
  u.onend();
  assert.equal(cmd(next,0),0);
  host.dispose();
  assert.deepEqual(turns,["pause","resume","stop","stop"]);
  delete win.speechSynthesis;
  assert.equal(cmd(0,0),0);
});
