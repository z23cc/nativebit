import { test } from "node:test";
import assert from "node:assert/strict";
import { connectVideo } from "../video.mjs";

test("an inline video reaches the media element, other data URLs stay out", () => {
  const { api, dispose } = fixture();
  assert.equal(api.video_open("data:text/html,hello"), 0);
  assert.ok(api.video_open("data:video/mp4;base64,AAAA"));
  dispose();
});

function fixture() {
  const doc = new EventTarget();
  doc.baseURI = "https://example.test/";
  let video;
  doc.createElement = () => video = {
    play: () => Promise.resolve(), pause() { this.paused = true; },
    canPlayType: () => "maybe", load() {}, removeAttribute() {},
    readyState: 4, duration: 5, videoWidth: 4, videoHeight: 2,
    requestVideoFrameCallback(f) { this.callback = f; return 1; },
    cancelVideoFrameCallback() { this.callback = null; },
  };
  let draws = 0;
  const { imports: api, dispose } = connectVideo({
    canvas: { ownerDocument: doc }, wake() {},
    renderer: { writeSurface(_id, _gen, write) { write({ save() {}, restore() {}, drawImage() { assert.equal(this.globalCompositeOperation, "copy"); draws++; } }); return 1; } },
  });
  return { api, doc, dispose, open: () => [api.video_open("clip.mp4"), video], draws: () => draws };
}

test("each ticket owns its frames and playback; pause, hide and dispose cancel the callback", () => {
  const { api, doc, dispose, open, draws } = fixture();
  const [id, el] = open();
  api.video_control(id, 1, 0, 1.25);
  assert.ok(el.muted);
  const late = el.callback;
  doc.hidden = true;
  doc.dispatchEvent(new Event("visibilitychange"));
  assert.ok(el.paused);
  assert.equal(el.callback, null);
  doc.hidden = false;
  doc.dispatchEvent(new Event("visibilitychange"));
  el.callback();
  assert.equal(api.video_place(id, 1, 1), 1);
  api.video_control(id, 0, 0.5, 1);
  assert.equal(el.volume, 0.5);
  assert.equal(el.callback, null);
  api.video_close(id);
  const [next] = open();
  late();
  assert.equal(api.video_read(next, 5), 0);
  assert.equal(api.video_place(id, 1, 1), 0);
  assert.equal(draws(), 1);
  dispose();
});

test("only a settled seek can publish, and blocked play is observable", async () => {
  const { api, dispose, open } = fixture();
  const [id, el] = open();
  api.video_seek(id, 1, 2);
  api.video_seek(id, 2, 12);
  el.seeking = true;
  el.onseeked();
  assert.equal(api.video_place(id, 1, 1), 0);
  el.seeking = false;
  el.onseeked();
  assert.equal(api.video_read(id, 4), 2);
  assert.equal(api.video_read(id, 2), 5);
  el.play = () => Promise.reject({ name: "NotAllowedError" });
  api.video_control(id, 1, 1, 1);
  await Promise.resolve();
  assert.equal(api.video_read(id, 8), 3);
  dispose();
});

test("audio-only seek wakes the paused owner without a picture", () => {
  const { api, open, dispose } = fixture();
  const [id, el] = open();
  el.videoWidth = el.videoHeight = 0;
  api.video_seek(id, 1, 1);
  el.onseeked();
  assert.equal(api.video_read(id, 4), 1);
  assert.equal(api.video_read(id, 5), 0);
  assert.equal(api.video_changed(id, 500), 1);
  dispose();
});

test("surface reuse replaces translucent pixels and opaque load errors stay unclassified", async () => {
  const { api, open, dispose } = fixture();
  const [id, el] = open();
  el.onloadeddata();
  assert.equal(api.video_place(id, 1, 1), 1);
  el.error = { code: 4 };
  el.onerror();
  assert.equal(api.video_read(id, 8), 5);
  el.play = () => Promise.reject({ name: "NotSupportedError" });
  api.video_control(id, 1, 1, 1);
  await Promise.resolve();
  assert.equal(api.video_read(id, 8), 5);
  dispose();
});

test("seeked before HAVE_CURRENT_DATA does not settle or publish", () => {
  const { api, open, dispose } = fixture();
  const [id, el] = open();
  el.readyState = 1;
  api.video_seek(id, 1, 2);
  el.onseeked();
  assert.equal(api.video_read(id, 4), 0);
  assert.equal(api.video_place(id, 1, 1), 0);
  api.video_read(id, 8);
  assert.equal(api.video_changed(id, 10000), 0);
  el.readyState = 2;
  el.onloadeddata();
  assert.equal(api.video_changed(id, 10000), 1);
  assert.equal(api.video_read(id, 4), 1);
  assert.equal(api.video_read(id, 5), 1);
  assert.equal(api.video_place(id, 1, 1), 1);
  dispose();
});

function trackHarness() {
  const listeners = new Map();
  const elements = [];
  const doc = {
    baseURI: "https://app.test/",
    addEventListener(type, fn) { listeners.set(type, fn); },
    removeEventListener(type) { listeners.delete(type); },
    createElement(tag) {
      assert.equal(tag, "audio");
      const el = {
        calls: 0, paused: false, currentTime: 0, duration: 5, readyState: 4,
        play() { this.calls++; return Promise.resolve(); },
        pause() { this.paused = true; },
        canPlayType: () => "maybe", load() {}, removeAttribute() {},
      };
      elements.push(el);
      return el;
    },
  };
  const adapter = connectVideo({ canvas: { ownerDocument: doc }, wake() {} });
  return { api: adapter.imports, doc, elements, listeners, dispose: adapter.dispose };
}

test("track awaits a trusted gesture, keeps only the latest intent and ignores canvas visibility", () => {
  const { api, doc, elements, listeners, dispose } = trackHarness();
  const old = api.track_open("a.wav");
  api.video_control(old, 1, 1, 1);
  api.video_close(old);
  assert.equal(api.track_open("data:video/mp4,abc"), 0);
  const id = api.track_open("b.ogg");
  const [before, el] = elements;
  api.video_control(id, 1, 0.25, 1.5);
  assert.equal(api.video_read(id, 8), 3);
  listeners.get("click")({ isTrusted: false });
  assert.equal(el.calls, 0);
  listeners.get("keydown")({ isTrusted: true, key: "Enter" });
  assert.equal(el.calls, 1);
  assert.equal(before.calls, 0);
  assert.equal(el.volume, 0.25);
  assert.equal(el.playbackRate, 1.5);
  assert.equal(api.video_read(id, 8), 0);
  doc.hidden = true;
  listeners.get("visibilitychange")();
  assert.equal(el.paused, false);
  assert.equal(api.video_place(id, 1, 1), 0);
  api.video_seek(id, 12, 2);
  el.onseeked();
  assert.equal(api.video_read(id, 4), 12);
  dispose();
  assert.equal(listeners.size, 0);
  assert.equal(el.paused, true);
});

test("a denied track remains blocked until another gesture and a pause cancels pending play", async () => {
  const { api, elements, listeners, dispose } = trackHarness();
  const id = api.track_open("test.mp3");
  const el = elements[0];
  const gesture = () => listeners.get("click")({ isTrusted: true });
  api.video_control(id, 1, 1, 1);
  api.video_control(id, 0, 1, 1);
  gesture();
  assert.equal(el.calls, 0);
  const play = el.play;
  el.play = () => Promise.reject({ name: "NotAllowedError" });
  api.video_control(id, 1, 1, 1);
  await Promise.resolve();
  assert.equal(api.video_read(id, 8), 3);
  el.play = play;
  gesture();
  assert.equal(el.calls, 1);
  assert.equal(api.video_read(id, 8), 0);
  dispose();
});
