import { readFileSync } from "node:fs";
import assert from "node:assert/strict";
import { engines } from "./engines.mjs";

const source = readFileSync(new URL("../../platform/web/sound.mjs", import.meta.url), "utf8");
const fixtures = ["mp3", "flac", "long.flac", "m4a", "ogg"].map(ext => {
  const data = readFileSync(new URL("../../tests/sound/clip." + ext, import.meta.url));
  return [ext, data.toString("base64")];
});
for (const engine of engines) {
  const browser = await engine.launch();
  try {
    const page = await browser.newPage();
    await page.route("https://audio.test/", route => route.fulfill({ contentType: "text/html", body: "<!doctype html>" }));
    await page.goto("https://audio.test/");
    await page.addScriptTag({ content: source.replace("export function", "function") });
    // Never play through a real device. Only hosted runners may set system metadata.
    const speech = await page.evaluate(() => {
      if (!window.SpeechSynthesisUtterance) return null;
      let u;
      const speechSynthesis = {speak(v){ u = v; }, cancel(){}};
      const host = speechOutput({SpeechSynthesisUtterance,Intl,speechSynthesis},()=>{});
      const api = host.imports;
      const h = api.say("Red 🐦 blue sky.", "", 1, 1, .5);
      if (!h) throw Error("utterance");
      u.onboundary({name:"word",charIndex:7});
      const code = api.speech_cmd(h,0);
      host.close();
      return [api.speech_cmd(0,0),code];
    });
    console.log(engine.name(),"speech",speech);
    if (speech) assert.equal(speech[1],(11 << 16) | 7);
    const panel = await page.evaluate(hosted => {
      const element = document.createElement("audio");
      const api = nowPlaying(window, () => {});
      const voice = api.panel_send(3,"effect","","",0,4,0,1,1);
      const available = !!(navigator.mediaSession?.setActionHandler && window.MediaMetadata);
      let track = null;
      try {
        if (hosted && available && element instanceof HTMLMediaElement) {
          track = api.panel_send(2,"NB","test","",0,2,1,3,1);
          if (navigator.mediaSession.metadata?.title !== "NB") throw Error("metadata");
        }
      } finally { api.clear(); }
      return {voice, available, track};
    }, process.env.GITHUB_ACTIONS === "true" && process.env.NB_TEST_PANEL === "1");
    console.log(engine.name(), panel);
    assert.equal(panel.voice, 0);
    if (panel.track !== null) assert.ok(panel.track & 64);
    for (const limit of [511, 0]) {
      const capture = await page.evaluate(async limit => {
        const ctx = new OfflineAudioContext(1, limit ? 1024 : 480128, 48000);
        const url = URL.createObjectURL(new Blob(["(" + recorderWorklet.toString() + ")()"], {type:"text/javascript"}));
        try { await ctx.audioWorklet.addModule(url); }
        finally { URL.revokeObjectURL(url); }
        const node = new AudioWorkletNode(ctx, "nb-recorder", {processorOptions: { limit }});
        const result = new Promise(resolve => { node.port.onmessage = event => resolve(event.data); });
        const input = ctx.createBufferSource();
        input.buffer = ctx.createBuffer(1, ctx.length, 48000);
        input.buffer.getChannelData(0).set([.5, -.5, .25, 0]);
        input.connect(node).connect(ctx.destination);
        input.start();
        await ctx.startRendering();
        const {end, block} = await result;
        return [end, block.length, ...block.slice(0,4)];
      }, limit);
      assert.deepEqual(capture, [limit ? 3 : 5, limit || 480000, 16384, -16384, 8192, 0]);
    }
    const [sizes, left, right] = await page.evaluate(async files => {
      let wake, click;
      const offline = new OfflineAudioContext(2, 4808, 48000);
      const ctx = {
        state: "running", resume: async () => {}, close: async () => {},
        createBufferSource: () => offline.createBufferSource(),
        createGain: () => offline.createGain(),
        createChannelSplitter: n => offline.createChannelSplitter(n),
        createChannelMerger: n => offline.createChannelMerger(n),
        destination: offline.destination,
      };
      const doc = {
        addEventListener(type, fn) { if (type === "click") click = fn; },
        removeEventListener() {},
        defaultView: { OfflineAudioContext, AudioContext: class { constructor() { return ctx; } },
          setTimeout: () => 0, clearTimeout() {}, AudioBuffer },
      };
      const host = connectSound({ canvas: { ownerDocument: doc }, wake() { wake?.(); } });
      const api = host.imports, id = api.sound_open();
      const sizes = {};
      for (const [i, [ext, file]] of files.entries()) {
        const bytes = atob(file);
        let packed = "";
        for (let j = 0; j < bytes.length; j += 2) {
          packed += String.fromCharCode(bytes.charCodeAt(j) | (bytes.charCodeAt(j + 1) << 8));
        }
        const ready = new Promise(resolve => { wake = resolve; });
        if (!api.sound_decode(id, i + 1, bytes.length, packed)) throw Error(ext);
        await ready;
        sizes[ext] = api.sound_cmd(id, 8);
        if (sizes[ext] > 0 || sizes[ext] === -2) {
          const loaded = new Promise(resolve => { wake = resolve; });
          const r = api.pcm_open(packed, bytes.length);
          await loaded;
          const channels = api.pcm_info(r, 2);
          if (channels < 1 || api.pcm_info(r, 1) !== 48000) throw Error("format " + ext);
          let frames = 0, parts = 0;
          while (api.pcm_info(r,0) > 0) {
            const n = api.pcm_info(r,0), samples = api.pcm_read(r);
            if (n > 16384 || samples.length !== n*channels) throw Error("size");
            if (ext === "flac" && Math.abs(samples.charCodeAt(0)-16384)>1) throw Error("first sample");
            frames += n; parts++;
          }
          if (frames !== api.pcm_info(r,3) || (ext === "long.flac" && parts < 10)) throw Error("lost frames");
          api.pcm_info(r,4);
        }
      }
      const bad = new Promise(resolve => { wake = resolve; });
      const invalid = api.pcm_open("abcd", 8);
      await bad;
      if (api.pcm_info(invalid,0) >= 0) throw Error("invalid bytes");
      api.pcm_info(invalid,4);
      click({ isTrusted: true });
      api.sound_cmd(id, 1);
      await Promise.resolve();
      if (!api.sound_play(id, 0, 2, 1, 1, -1, 1) ||
          !api.sound_play(id, 1, 2, 1, 1, 1, 1)) throw Error(JSON.stringify([sizes, api.sound_cmd(id,0)]));
      api.sound_play(id, 1, 0, .5, 1);
      // Two stereo frames of PCM16 from the WAV adapter, then stop before rendering.
      if (!api.sound_alloc(id, 6, 2, 2, 48000) ||
          !api.sound_chunk(id, 6, 0, String.fromCharCode(16384, 49152, 8192, 0)) ||
          !api.sound_play(id, 2, 6, 1, 1, 0, 1)) throw Error("PCM16");
      api.sound_cmd(id, 3, 2);
      const buffer = await offline.startRendering();
      host.dispose();
      return [sizes, buffer.getChannelData(0)[4800], buffer.getChannelData(1)[4800]];
    }, fixtures);
    console.log(engine.name(), sizes, left, right);
    assert.ok(sizes.mp3 > 0 && sizes.flac === 4800 && sizes["long.flac"] === -2);
    assert.ok(Math.abs(left - .5) < 1 / 32768 && Math.abs(right + .25) < 1 / 32768);
  } finally { await browser.close(); }
}
