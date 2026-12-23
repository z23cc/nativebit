import assert from "node:assert/strict";
import { test } from "node:test";
import { setImmediate as nextTurn } from "node:timers/promises";
import { createRenderer } from "./nb_canvas_renderer.mjs";
import { packBytesU16 } from "./nb_wire.mjs";
import { connectImages } from "../image_decoder.mjs";

function replaceGlobal(t, name, value) {
  const previous = Object.getOwnPropertyDescriptor(globalThis, name);
  Object.defineProperty(globalThis, name, { configurable: true, value });
  t.after(() => {
    if (previous) Object.defineProperty(globalThis, name, previous);
    else delete globalThis[name];
  });
}

function surfaces(t, { made = [], without = () => false } = {}) {
  const uploads = [];
  class Canvas extends EventTarget {
    constructor(width, height) {
      super();
      this.width = width;
      this.height = height;
      made.push(this);
    }
    getContext() {
      return without(this) ? null : {
        canvas: this,
        createImageData: (w, h) => ({ data: new Uint8ClampedArray(w * h * 4) }),
        putImageData: ({ data }, x, y) => uploads.push([x, y, ...data]),
      };
    }
  }
  replaceGlobal(t, "OffscreenCanvas", Canvas);
  const canvas = new Canvas(40, 30);
  const wake = t.mock.fn();
  const renderer = createRenderer(canvas, {}, wake);
  t.after(() => renderer.dispose());
  return { canvas, renderer, port: renderer.imports, uploads, wake };
}

test("surface uploads convert premultiplied BGRA to straight RGBA at the requested offset", t => {
  const { port, uploads } = surfaces(t);
  const gen = port.surface_device();
  const id = port.surface_create(4, 2) | 0;
  assert.equal(port.surface_is_alive(id, gen), 1);
  const rev = port.surface_revision(id, gen);
  const packed = packBytesU16(Uint8Array.of(0, 0, 0, 0, 16, 32, 128, 128, 7, 23, 31, 255));
  assert.equal(port.surface_upload(id, gen, 1, 1, 3, 1, packed.slice(1)), 0);
  assert.equal(port.surface_revision(id, gen), rev);
  assert.equal(port.surface_upload(id, gen, 1, 1, 3, 1, packed), 1);
  assert.deepEqual(uploads, [[1, 1, 0, 0, 0, 0, 255, 64, 32, 128, 31, 23, 7, 255]]);
  assert.ok(port.surface_revision(id, gen) > rev);
  assert.equal(port.surface_resize(id, gen, 2, 5), 1);
  assert.deepEqual([port.surface_size_w(id, gen), port.surface_size_h(id, gen)], [2, 5]);
  port.surface_release(id, gen + 1);
  assert.equal(port.surface_is_alive(id, gen), 1);
  port.surface_release(id, gen);
  assert.equal(port.surface_is_alive(id, gen), 0);
  assert.equal(port.surface_resize(id, gen, 1, 1), 0);
});

test("page surfaces survive app writes, releases and context restoration", t => {
  const { canvas, renderer, port, uploads } = surfaces(t);
  const gen = port.surface_device();
  const app = port.surface_create(2, 2);
  renderer.registerSurface(5, gen, canvas, 9);
  assert.equal(port.surface_upload(5, gen, 0, 0, 1, 1, "\0\0"), 0);
  assert.equal(port.surface_resize(5, gen, 3, 4), 0);
  assert.equal(renderer.writeSurface(5, gen, () => assert.fail("page surface written")), 0);
  port.surface_release(5, gen);
  assert.equal(port.surface_is_alive(5, gen), 1);
  assert.deepEqual(uploads, []);
  canvas.dispatchEvent(new Event("contextlost"));
  canvas.dispatchEvent(new Event("contextrestored"));
  const next = port.surface_device();
  assert.notEqual(next, gen);
  assert.equal(port.surface_is_alive(app, gen), 0);
  assert.equal(port.surface_revision(5, gen), 9);
  assert.equal(port.surface_size_w(5, gen), 40);
  assert.equal(port.surface_is_alive(port.surface_create(2, 2), next), 1);
});

test("an app surface whose own context is lost is made again once it is back", t => {
  const made = [];
  const { renderer, wake } = surfaces(t, { made });
  const port = renderer.imports, gen = port.surface_device();
  const id = port.surface_create(4, 2), other = port.surface_create(4, 2);
  const canvas = made.at(-2);
  canvas.dispatchEvent(new Event("contextlost"));
  assert.equal(wake.mock.callCount(), 0);
  canvas.dispatchEvent(new Event("contextrestored"));
  assert.equal(port.surface_is_alive(id, gen), 0);
  assert.equal(port.surface_is_alive(other, gen), 1);
  assert.equal(port.surface_device(), gen);
  assert.equal(wake.mock.callCount(), 1);
  // Nobody waits for one that was given back.
  port.surface_release(other, gen);
  made.at(-1).dispatchEvent(new Event("contextrestored"));
  assert.equal(wake.mock.callCount(), 1);
});

test("a canvas without a context is refused", t => {
  const { port } = surfaces(t, { without: canvas => canvas.width === 4 });
  assert.equal(port.surface_create(4, 2), 0);
  assert.ok(port.surface_create(5, 2) > 0);
});

function bitmap(width, height) {
  return { width, height, closes: 0, close() { this.closes++; } };
}

function decoder(t, mime = "image/gif") {
  const wake = t.mock.fn();
  const hooks = connectImages({ wake });
  t.after(() => hooks.dispose());
  const port = hooks.imports;
  const ticket = port.image_open("\u4947\u0046", 3, mime);
  return { port, ticket, wake, dispose: hooks.dispose };
}

test("a stale decode closes its bitmap without waking or replacing the latest result", async t => {
  const pending = [];
  replaceGlobal(t, "createImageBitmap", () => new Promise(resolve => pending.push(resolve)));
  const { port, ticket, wake } = decoder(t, "image/png");
  port.image_decode(ticket, 0, 50);
  port.image_decode(ticket, 0, 50);
  assert.equal(port.image_state(ticket), 0);
  const old = bitmap(10, 4);
  const latest = bitmap(22, 5);
  pending[1](latest);
  await nextTurn();
  pending[0](old);
  await nextTurn();
  assert.equal(port.image_state(ticket), 1);
  assert.equal(port.image_w(ticket), 22);
  assert.equal(wake.mock.callCount(), 1);
  assert.equal(old.closes, 1);
  assert.equal(latest.closes, 0);
  port.image_close(ticket);
  assert.equal(latest.closes, 1);
});

test("without ImageDecoder the upright first GIF frame is fitted and later frames are unsupported", async t => {
  replaceGlobal(t, "ImageDecoder", undefined);
  const original = bitmap(5, 10);
  const small = bitmap(4, 7);
  const calls = [];
  replaceGlobal(t, "createImageBitmap", async (source, options) => {
    calls.push([source, options]);
    return source === original ? small : original;
  });
  const { port, ticket } = decoder(t);
  port.image_decode(ticket, 0, 7);
  await nextTurn();
  assert.equal(calls[0][0].type, "image/gif");
  assert.equal(calls[0][1].imageOrientation, "from-image");
  assert.equal(calls[1][0], original);
  assert.deepEqual([calls[1][1].resizeWidth, calls[1][1].resizeHeight], [4, 7]);
  assert.equal(original.closes, 1);
  assert.deepEqual([port.image_w(ticket), port.image_h(ticket)], [4, 7]);
  assert.deepEqual([port.image_full_w(ticket), port.image_full_h(ticket)], [5, 10]);
  port.image_decode(ticket, 1, 7);
  await nextTurn();
  assert.equal(port.image_state(ticket), 3);
  assert.equal(small.closes, 1);
  assert.equal(calls.length, 2);
});

test("disposing during animated decode closes the decoder, frame and late bitmap without waking", async t => {
  const frame = bitmap(4, 3);
  const result = bitmap(4, 3);
  let asked, finish, closed = 0;
  replaceGlobal(t, "ImageDecoder", class {
    async decode({ frameIndex }) {
      asked = frameIndex;
      return { image: frame };
    }
    close() { closed++; }
  });
  replaceGlobal(t, "createImageBitmap", source => new Promise(resolve => {
    assert.equal(source, frame);
    finish = resolve;
  }));
  const { port, ticket, wake, dispose } = decoder(t);
  port.image_decode(ticket, 2, 10);
  await nextTurn();
  assert.equal(asked, 2);
  dispose();
  assert.equal(closed, 1);
  finish(result);
  await nextTurn();
  assert.deepEqual([frame.closes, result.closes], [1, 1]);
  assert.equal(wake.mock.callCount(), 0);
  assert.equal(port.image_w(ticket), 0);
});

test("image_wake keeps the earliest absolute deadline and dispose cancels it", t => {
  let now = 0, next = 0;
  const timers = new Map();
  replaceGlobal(t, "performance", { now: () => now });
  replaceGlobal(t, "setTimeout", (callback, ms) => {
    timers.set(++next, { callback, at: now + ms });
    return next;
  });
  replaceGlobal(t, "clearTimeout", id => timers.delete(id));
  const { port, wake, dispose } = decoder(t);
  port.image_wake(100);
  now = 10;
  port.image_wake(40);
  now = 30;
  port.image_wake(30);
  assert.deepEqual([...timers.values()].map(timer => timer.at), [50]);
  now = 50;
  const [timer] = timers.values();
  timers.clear();
  timer.callback();
  assert.equal(wake.mock.callCount(), 1);
  port.image_wake(80);
  assert.equal(timers.size, 1);
  dispose();
  port.image_wake(5);
  assert.equal(timers.size, 0);
});
