import assert from "node:assert/strict";
import { copyFile, mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { pathToFileURL } from "node:url";
import { Worker as NodeWorker } from "node:worker_threads";

async function loadFiles() {
  const source = process.env.NB_EXPLORER_FILES ??
    new URL("../../../templates/explorer/web/files.mjs.in", import.meta.url);
  const temp = await mkdtemp(join(tmpdir(), "nb-explorer-files-"));
  const modulePath = join(temp, "files.mjs");
  test.after(() => rm(temp, { recursive: true, force: true }));
  await copyFile(source, modulePath);
  return { module: await import(pathToFileURL(modulePath)), temp };
}

const { module: filesModule, temp } = await loadFiles();
const { LIMITS, basename, checkText, checkFile, createImporter, createPreferences, connectFileInputs } =
  filesModule;

const encoder = new TextEncoder();
const bytes = text => encoder.encode(text);
const file = (name, text = "x", size = bytes(text).length) => ({ name, text, size });

function importerFixture({ read = file => bytes(file.text), limits, onDelivery, worker } = {}) {
  const events = [];
  const reads = [];
  const record = kind => (id, ...args) => {
    events.push([kind, id, ...args]);
    return onDelivery?.(kind, id, ...args) ?? 1;
  };
  const importer = createImporter({
    begin: record("begin"),
    file: record("file"),
    error: record("error"),
  }, {
    limits,
    worker,
    read(file, signal) {
      reads.push({ file, signal });
      return read(file, signal);
    },
    wake: () => events.push(["wake"]),
  });
  return { importer, events, reads };
}

const wake = ["wake"];
const names = reads => reads.map(({ file }) => file.name);

test("default limits and both basename separators", () => {
  assert.deepEqual(LIMITS, { maxFiles: 8, maxBytes: 8 * 1024 * 1024, maxLines: 120000 });
  assert.equal(basename("a/b.txt"), "b.txt");
  assert.equal(basename("a\\b.txt"), "b.txt");
  assert.equal(basename("a\\b/c.txt"), "c.txt");
  assert.equal(basename("plain.txt"), "plain.txt");
});

test("text validation counts LF plus one and strips a UTF-8 BOM", () => {
  const name = "text.txt";
  assert.deepEqual(checkText(bytes(""), name, { maxLines: 1 }), { content: "" });
  assert.deepEqual(checkText(bytes("a\r\n"), name, { maxLines: 2 }), { content: "a\r\n" });
  assert.match(checkText(bytes("a\n"), name, { maxLines: 1 }).error, /more than 1 lines/);
  assert.deepEqual(checkText(bytes("\uFEFF你好"), name), { content: "你好" });
});

test("text validation checks NUL first, then line count, then fatal UTF-8", () => {
  const limits = { maxLines: 1 };
  assert.match(checkText(Uint8Array.of(0xff, 10, 0), "x", limits).error, /NUL bytes/);
  assert.match(checkText(Uint8Array.of(0xff, 10), "x", limits).error, /more than 1 lines/);
  assert.match(checkText(Uint8Array.of(0xff), "x", limits).error, /not valid UTF-8/);
});

test("open reads and delivers multiple files sequentially, including ArrayBuffer reads", async () => {
  const first = Promise.withResolvers();
  const second = Promise.withResolvers();
  const { importer, events, reads } = importerFixture({
    read: file => file.name.endsWith("first.txt") ? first.promise : second.promise,
  });
  assert.equal(importer.busy, false);
  const batch = importer.open([file("a\\first.txt"), file("b/second.txt")]);
  const id = events[0][1];
  assert.equal(importer.busy, true);
  assert.deepEqual(names(reads), ["a\\first.txt"]);
  assert.deepEqual(events, [["begin", id, 2], wake]);

  first.resolve(bytes("first"));
  await first.promise;
  assert.deepEqual(names(reads), ["a\\first.txt", "b/second.txt"]);
  assert.deepEqual(events, [["begin", id, 2], wake, ["file", id, "first.txt", "first"], wake]);
  assert.equal(reads[0].signal, reads[1].signal);

  second.resolve(bytes("second").buffer);
  assert.equal(await batch, id);
  assert.deepEqual(events, [
    ["begin", id, 2], wake, ["file", id, "first.txt", "first"], wake,
    ["file", id, "second.txt", "second"], wake,
  ]);
  assert.equal(importer.busy, false);
});

test("file count equal to the limit passes and one extra file only sends begin", async () => {
  const { importer, events, reads } = importerFixture();
  const files = Array.from({ length: LIMITS.maxFiles }, (_, i) => file(String(i)));
  const id = await importer.open(files);
  assert.deepEqual(events, [
    ["begin", id, LIMITS.maxFiles], wake,
    ...files.flatMap(({ name, text }) => [["file", id, name, text], wake]),
  ]);
  assert.deepEqual(names(reads), files.map(({ name }) => name));

  events.length = 0;
  reads.length = 0;
  const extraId = await importer.open([...files, file("extra")]);
  assert.deepEqual(events, [["begin", extraId, LIMITS.maxFiles + 1], wake]);
  assert.deepEqual(reads, []);
  assert.equal(importer.busy, false);
});

const smallLimits = { maxFiles: 3, maxBytes: 4, maxLines: 2 };

test("declared and actual aggregate bytes may each equal the limit", async () => {
  const { importer, events, reads } = importerFixture({ limits: smallLimits });
  const id = await importer.open([file("a", ""), file("b", "a\n"), file("c", "é")]);
  assert.deepEqual(names(reads), ["a", "b", "c"]);
  assert.deepEqual(events, [
    ["begin", id, 3], wake, ["file", id, "a", ""], wake,
    ["file", id, "b", "a\n"], wake, ["file", id, "c", "é"], wake,
  ]);
});

test("declared total one byte over the limit fails once before reading", async () => {
  const { importer, events, reads } = importerFixture({ limits: smallLimits });
  const id = await importer.open([file("a", "xx"), file("b", "xxx")]);
  assert.deepEqual(reads, []);
  assert.match(events[2]?.[2], /exceed .* in total/);
  assert.deepEqual(events, [
    ["begin", id, 2], wake, ["error", id, events[2][2]], wake,
  ]);
  assert.equal(importer.busy, false);
});

for (const [label, readBad, reason] of [
  ["actual total one byte over the limit", () => bytes("xxxx"), /exceed .* in total/],
  ["rejected read", () => Promise.reject(new Error("disk")), /Could not read "bad.txt"/],
  ["synchronous read failure", () => { throw new Error("disk"); }, /Could not read "bad.txt"/],
  ["NUL bytes", () => Uint8Array.of(0), /"bad.txt".*NUL bytes/],
  ["one line over the limit", () => bytes("a\n\n"), /"bad.txt".*more than 2 lines/],
  ["invalid UTF-8", () => Uint8Array.of(0xc3, 0x28), /"bad.txt".*not valid UTF-8/],
]) {
  test(`${label} sends one error and stops before reading later files`, async () => {
    const { importer, events, reads } = importerFixture({
      limits: smallLimits,
      read: file => file.name.endsWith("bad.txt") ? readBad() : bytes(file.text),
    });
    const id = await importer.open([file("first.txt"), file("dir\\bad.txt"), file("later.txt")]);
    assert.deepEqual(names(reads), ["first.txt", "dir\\bad.txt"]);
    assert.match(events[4]?.[2], reason);
    assert.deepEqual(events, [
      ["begin", id, 3], wake, ["file", id, "first.txt", "x"], wake,
      ["error", id, events[4][2]], wake,
    ]);
    assert.equal(importer.busy, false);
  });
}

for (const settle of ["resolve", "reject"]) {
  test(`superseded read can ${settle} without delivering anything else`, async () => {
    const oldRead = Promise.withResolvers();
    const newRead = Promise.withResolvers();
    const { importer, events, reads } = importerFixture({
      read: file => file.name === "old.txt" ? oldRead.promise : newRead.promise,
    });
    const oldBatch = importer.open([file("old.txt"), file("never.txt")]);
    const newBatch = importer.open([file("new.txt")]);
    const newId = events[2][1];
    assert.equal(reads[0].signal.aborted, true);
    assert.equal(reads[1].signal.aborted, false);

    oldRead[settle](settle === "resolve" ? bytes("old") : new Error("late failure"));
    const oldId = await oldBatch;
    assert.ok(newId > oldId);
    assert.equal(importer.busy, true);
    assert.deepEqual(names(reads), ["old.txt", "new.txt"]);
    assert.deepEqual(events, [["begin", oldId, 2], wake, ["begin", newId, 1], wake]);

    newRead.resolve(bytes("new"));
    assert.equal(await newBatch, newId);
    assert.deepEqual(events.slice(4), [["file", newId, "new.txt", "new"], wake]);
    const laterId = await importer.open([file("later.txt")]);
    assert.ok(laterId > newId);
  });
}

test("an empty picker result leaves an in-flight batch alone", async () => {
  const pending = Promise.withResolvers();
  const { importer, events, reads } = importerFixture({ read: () => pending.promise });
  assert.equal(await importer.open([]), 0);
  assert.deepEqual(events, []);
  const batch = importer.open([file("keep.txt")]);
  assert.equal(await importer.open([]), 0);
  assert.equal(importer.busy, true);
  assert.equal(reads[0].signal.aborted, false);
  pending.resolve(bytes("keep"));
  const id = await batch;
  assert.deepEqual(events, [["begin", id, 1], wake, ["file", id, "keep.txt", "keep"], wake]);
});

test("cancel aborts the active read and sends exactly one cancellation error", async () => {
  const pending = Promise.withResolvers();
  const { importer, events, reads } = importerFixture({ read: () => pending.promise });
  assert.equal(importer.cancel(), false);
  const batch = importer.open([file("a"), file("b")]);
  assert.equal(importer.cancel(), true);
  assert.equal(importer.busy, false);
  assert.equal(importer.cancel(), false);
  assert.equal(reads[0].signal.aborted, true);
  pending.reject(new Error("aborted"));
  const id = await batch;
  assert.deepEqual(events, [["begin", id, 2], wake, ["error", id, "Import cancelled."], wake]);
  assert.deepEqual(names(reads), ["a"]);
});

test("dispose aborts silently and ignores subsequent opens", async () => {
  const pending = Promise.withResolvers();
  const { importer, events, reads } = importerFixture({ read: () => pending.promise });
  const batch = importer.open([file("a"), file("b")]);
  importer.dispose();
  assert.equal(importer.busy, false);
  assert.equal(reads[0].signal.aborted, true);
  assert.equal(await importer.open([file("after.txt")]), 0);
  pending.resolve(bytes("a"));
  const id = await batch;
  assert.deepEqual(events, [["begin", id, 2], wake]);
  assert.deepEqual(names(reads), ["a"]);
});

for (const [kind, result] of [["begin", 0], ["begin", true], ["file", 0], ["error", 0]]) {
  test(`sink ${kind} returning ${result} stops delivery without a wake for that call`, async () => {
    const { importer, events, reads } = importerFixture({
      onDelivery: deliveredKind => deliveredKind === kind ? result : 1,
      read: file => kind === "error" ? Uint8Array.of(0) : bytes(file.text),
    });
    const id = await importer.open([file("a"), file("b")]);
    const expected = [["begin", id, 2]];
    if (kind === "file") expected.push(wake, ["file", id, "a", "x"]);
    if (kind === "error") {
      assert.match(events[2]?.[2], /NUL bytes/);
      expected.push(wake, ["error", id, events[2][2]]);
    }
    assert.deepEqual(events, expected);
    assert.deepEqual(names(reads), kind === "begin" ? [] : ["a"]);
    assert.equal(importer.busy, false);
  });
}

for (const kind of ["begin", "file", "error"]) {
  test(`reentrant open from sink.${kind} supersedes the original ticket`, async () => {
    let reopened = false;
    let replacement;
    const { importer, events, reads } = importerFixture({
      read: file => kind === "error" && file.name === "a" ? Uint8Array.of(0) : bytes(file.text),
      onDelivery(deliveredKind) {
        if (deliveredKind === kind && !reopened) {
          reopened = true;
          replacement = importer.open([file("replacement")]);
        }
        return 1;
      },
    });
    const oldId = await importer.open([file("a"), file("b")]);
    assert.ok(replacement);
    const newId = await replacement;
    assert.ok(newId > oldId);
    assert.deepEqual(names(reads), kind === "begin" ? ["replacement"] : ["a", "replacement"]);
    const expected = [["begin", oldId, 2]];
    if (kind === "file") expected.push(wake, ["file", oldId, "a", "x"]);
    if (kind === "error") {
      assert.match(events[2]?.[2], /NUL bytes/);
      expected.push(wake, ["error", oldId, events[2][2]]);
    }
    expected.push(["begin", newId, 1], wake, wake, ["file", newId, "replacement", "x"], wake);
    assert.deepEqual(events, expected);
    assert.equal(importer.busy, false);
  });
}

for (const kind of ["begin", "file", "error"]) {
  for (const action of ["cancel", "dispose"]) {
    test(`reentrant ${action} from sink.${kind} ends the same ticket once`, async () => {
      let cancelled;
      const { importer, events, reads } = importerFixture({
        read: file => kind === "error" ? Uint8Array.of(0) : bytes(file.text),
        onDelivery(deliveredKind) {
          if (deliveredKind === kind) {
            if (action === "cancel") {
              cancelled = importer.cancel("Stopped.");
            } else {
              importer.dispose();
            }
          }
          return 1;
        },
      });
      const id = await importer.open([file("a"), file("b")]);
      const expected = [["begin", id, 2]];
      if (kind === "file") expected.push(wake, ["file", id, "a", "x"]);
      if (kind === "error") {
        assert.match(events[2]?.[2], /NUL bytes/);
        expected.push(wake, ["error", id, events[2][2]]);
      }
      if (action === "cancel") {
        assert.equal(cancelled, kind !== "error");
        if (kind !== "error") expected.push(["error", id, "Stopped."], wake);
      }
      assert.deepEqual(events, [...expected, wake]);
      assert.deepEqual(names(reads), kind === "begin" ? [] : ["a"]);
      assert.equal(importer.busy, false);
    });
  }
}

class FakeWorker {
  posts = [];
  terminations = 0;

  postMessage(message) { this.posts.push(message); }
  terminate() { this.terminations++; }
  send(data) { this.onmessage({ data }); }
}

function workerFixture(options) {
  const workers = [];
  const fixture = importerFixture({
    ...options,
    worker() {
      const worker = new FakeWorker();
      workers.push(worker);
      return worker;
    },
  });
  return { ...fixture, workers };
}

function assertWorkerClosed(worker) {
  assert.equal(worker.terminations, 1);
  assert.equal(worker.onmessage, null);
  assert.equal(worker.onerror, null);
  assert.equal(worker.onmessageerror, null);
}

test("worker results are delivered in order without main-thread reads and the worker closes", async () => {
  const { importer, events, reads, workers } = workerFixture({ limits: smallLimits });
  const files = [file("dir/a.txt"), file("dir\\b.txt")];
  const batch = importer.open(files);
  assert.equal(workers.length, 1);
  const [worker] = workers;
  assert.deepEqual(worker.posts, [{ files, limits: smallLimits }]);
  worker.send({ ready: true });
  worker.send({ content: "a", total: 1 });
  worker.send({ content: "b", total: 2 });
  const id = await batch;
  assert.deepEqual(events, [
    ["begin", id, 2], wake, ["file", id, "a.txt", "a"], wake, ["file", id, "b.txt", "b"], wake,
  ]);
  assert.deepEqual(reads, []);
  assert.equal(importer.busy, false);
  assertWorkerClosed(worker);
});

for (const [label, data, reason] of [
  ["invalid UTF-8", Uint8Array.of(0xc3, 0x28), /"bad.txt".*not valid UTF-8/],
  ["NUL", Uint8Array.of(0), /"bad.txt".*NUL bytes/],
  ["line limit", bytes("a\n\n"), /"bad.txt".*more than 2 lines/],
  ["total byte limit", bytes("xxxx"), /exceed .* in total/],
]) {
  test(`worker ${label} result sends exactly one sink error`, async () => {
    const { importer, events, reads, workers } = workerFixture({ limits: smallLimits });
    const batch = importer.open([file("first.txt"), file("bad.txt"), file("later.txt")]);
    const [worker] = workers;
    worker.send({ ready: true });
    worker.send({ content: "x", total: 1 });
    worker.send(checkFile(data, "bad.txt", 1, smallLimits));
    const id = await batch;
    assert.match(events[4]?.[2], reason);
    assert.deepEqual(events, [
      ["begin", id, 3], wake, ["file", id, "first.txt", "x"], wake, ["error", id, events[4][2]], wake,
    ]);
    assert.deepEqual(reads, []);
    assertWorkerClosed(worker);
  });
}

for (const action of ["cancel", "replacement", "dispose"]) {
  test(`${action} closes the old worker and drops stale messages`, async () => {
    const { importer, events, reads, workers } = workerFixture();
    const oldBatch = importer.open([file("old.txt")]);
    const [oldWorker] = workers;
    oldWorker.send({ ready: true });
    const staleMessage = oldWorker.onmessage;
    let newBatch;
    if (action === "replacement") {
      newBatch = importer.open([file("new.txt")]);
    } else if (action === "cancel") {
      assert.equal(importer.cancel(), true);
    } else {
      importer.dispose();
    }
    assertWorkerClosed(oldWorker);
    staleMessage({ data: { content: "stale", total: 5 } });

    const oldId = await oldBatch;
    const expected = [["begin", oldId, 1], wake];
    if (action === "cancel") expected.push(["error", oldId, "Import cancelled."], wake);
    if (newBatch) {
      assert.equal(workers.length, 2);
      const newWorker = workers[1];
      newWorker.send({ ready: true });
      newWorker.send({ content: "new", total: 3 });
      const newId = await newBatch;
      assert.ok(newId > oldId);
      expected.push(["begin", newId, 1], wake, ["file", newId, "new.txt", "new"], wake);
      assertWorkerClosed(newWorker);
    }
    assert.deepEqual(events, expected);
    assert.deepEqual(reads, []);
    assert.equal(importer.busy, false);
  });
}

test("sink refusal closes the worker and discards queued results", async () => {
  const { importer, events, reads, workers } = workerFixture({
    onDelivery: kind => kind === "file" ? true : 1,
  });
  const batch = importer.open([file("a"), file("b")]);
  const [worker] = workers;
  worker.send({ ready: true });
  worker.send({ content: "a", total: 1 });
  worker.send({ content: "b", total: 2 });
  const id = await batch;
  assert.deepEqual(events, [["begin", id, 2], wake, ["file", id, "a", "a"]]);
  assert.deepEqual(reads, []);
  assertWorkerClosed(worker);
});

for (const [label, create, event] of [
  ["factory throws", () => { throw new Error("Worker unavailable"); }],
  ["factory returns null", () => null],
  ["postMessage throws", () => {
    const worker = new FakeWorker();
    worker.postMessage = () => { throw new Error("Could not clone files"); };
    return worker;
  }],
  ["error before ready", () => new FakeWorker(), "onerror"],
  ["messageerror before ready", () => new FakeWorker(), "onmessageerror"],
]) {
  test(`${label} falls back once and caches the worker failure`, async () => {
    let calls = 0;
    let worker;
    const { importer, events, reads } = importerFixture({
      worker() {
        calls++;
        return worker = create();
      },
    });
    const batch = importer.open([file("a", "first"), file("b", "second")]);
    if (event) worker[event]({});
    const id = await batch;
    const nextBatch = importer.open([file("c", "third")]);
    assert.equal(calls, 1);
    const nextId = await nextBatch;
    assert.deepEqual(events, [
      ["begin", id, 2], wake, ["file", id, "a", "first"], wake, ["file", id, "b", "second"], wake,
      ["begin", nextId, 1], wake, ["file", nextId, "c", "third"], wake,
    ]);
    assert.deepEqual(names(reads), ["a", "b", "c"]);
    if (worker) assertWorkerClosed(worker);
  });
}

for (const event of ["onerror", "onmessageerror"]) {
  test(`worker ${event} before ready is cached even when a replacement opens first`, async () => {
    const { importer, events, reads, workers } = workerFixture();
    const oldBatch = importer.open([file("a")]);
    workers[0][event]({});
    const newBatch = importer.open([file("b")]);
    assert.equal(workers.length, 1);
    const oldId = await oldBatch, newId = await newBatch;
    assert.deepEqual(events, [["begin", oldId, 1], wake, ["begin", newId, 1], wake, ["file", newId, "b", "x"], wake]);
    assert.deepEqual(names(reads), ["b"]);
  });

  test(`worker ${event} after ready delivers queued results before one read error`, async () => {
    const { importer, events, reads, workers } = workerFixture();
    const batch = importer.open([file("a"), file("b"), file("dir/bad.txt"), file("later.txt")]);
    const [worker] = workers;
    worker.send({ ready: true });
    worker.send({ content: "a", total: 1 });
    worker.send({ content: "b", total: 2 });
    const staleError = worker[event];
    staleError({});
    staleError({});
    const id = await batch;
    assert.deepEqual(events, [
      ["begin", id, 4], wake, ["file", id, "a", "a"], wake, ["file", id, "b", "b"], wake,
      ["error", id, 'Could not read "bad.txt".'], wake,
    ]);
    assert.deepEqual(reads, []);
    assertWorkerClosed(worker);
  });
}

test("file count overflow and declared byte overflow never spawn a worker", async () => {
  const { importer, events, reads, workers } = workerFixture({ limits: smallLimits });
  const countId = await importer.open([file("a"), file("b"), file("c"), file("d")]);
  const sizeId = await importer.open([file("a", "xx"), file("b", "xxx")]);
  assert.match(events[4]?.[2], /exceed .* in total/);
  assert.deepEqual(events, [
    ["begin", countId, 4], wake, ["begin", sizeId, 2], wake, ["error", sizeId, events[4][2]], wake,
  ]);
  assert.deepEqual(workers, []);
  assert.deepEqual(reads, []);
});

test("checkFile accepts ArrayBuffer bytes at the aggregate limit and rejects one extra byte", () => {
  const data = bytes("é").buffer;
  assert.deepEqual(checkFile(data, "a", 2, smallLimits), { content: "é", total: 4 });
  assert.match(checkFile(data, "a", 3, smallLimits).error, /exceed .* in total/);
});

test("the real file worker imports File objects in order", { timeout: 5000 }, async t => {
  const workerPath = join(temp, "files-worker.mjs");
  await copyFile(new URL("../../../templates/explorer/web/files-worker.mjs.in", import.meta.url), workerPath);
  const bootstrap = `
    import { parentPort, workerData } from "node:worker_threads";
    globalThis.self = globalThis;
    self.postMessage = data => parentPort.postMessage(data);
    await import(workerData);
    parentPort.on("message", data => self.onmessage({ data }));
  `;
  let termination;
  const thread = new NodeWorker(new URL(`data:text/javascript,${encodeURIComponent(bootstrap)}`), {
    workerData: pathToFileURL(workerPath).href,
  });
  const worker = {
    postMessage: message => thread.postMessage(message),
    terminate: () => termination ??= thread.terminate(),
  };
  t.after(worker.terminate);
  thread.on("message", data => worker.onmessage?.({ data }));
  thread.on("error", error => worker.onerror?.({ error }));
  thread.on("messageerror", error => worker.onmessageerror?.({ error }));
  thread.on("exit", () => worker.onerror?.({}));
  const { importer, events, reads } = importerFixture({ worker: () => worker });
  const id = await importer.open([
    new File(["one"], "dir/one.txt"),
    new File(["\uFEFF你好"], "two.txt"),
    new File(["3\n"], "dir\\three.txt"),
  ]);
  assert.deepEqual(events, [
    ["begin", id, 3], wake, ["file", id, "one.txt", "one"], wake,
    ["file", id, "two.txt", "你好"], wake, ["file", id, "three.txt", "3\n"], wake,
  ]);
  assert.deepEqual(reads, []);
  assert.ok(termination);
});

function preferencesFixture({ stored = null, getItem, applyResult = 1 } = {}) {
  const key = "explorer.preferences";
  const writes = [];
  const applied = [];
  let current = { dark: false, width: 320 };
  let writeFails = false;
  const preferences = createPreferences({
    key,
    storage: {
      getItem(requestedKey) {
        assert.equal(requestedKey, key);
        return getItem ? getItem() : stored;
      },
      setItem(requestedKey, value) {
        assert.equal(requestedKey, key);
        writes.push(JSON.parse(value));
        if (writeFails) throw new Error("quota");
      },
    },
    read: () => current,
    apply(dark, width) {
      applied.push({ dark, width });
      if (applyResult === 1) current = { dark, width };
      return applyResult;
    },
  });
  return {
    preferences, writes, applied,
    setCurrent: value => { current = value; },
    failWrites: value => { writeFails = value; },
  };
}

test("preferences apply and remember valid storage, then write only changed values", () => {
  const stored = { dark: true, width: 480.5 };
  const { preferences, writes, applied, setCurrent } = preferencesFixture({
    stored: JSON.stringify(stored),
  });
  preferences.restore();
  assert.deepEqual(applied, [stored]);
  assert.deepEqual(writes, []);
  preferences.sync();
  assert.deepEqual(writes, []);

  const resized = { ...stored, width: 500 };
  setCurrent(resized);
  preferences.sync();
  setCurrent({ ...resized });
  preferences.sync();
  assert.deepEqual(writes, [resized]);
  const light = { ...resized, dark: false };
  setCurrent(light);
  preferences.sync();
  assert.deepEqual(writes, [resized, light]);
});

for (const [label, options, expectedApplied = []] of [
  ["missing storage value", {}],
  ["corrupt JSON", { stored: "{" }],
  ["non-boolean dark", { stored: '{"dark":"true","width":480}' }],
  ["non-number width", { stored: '{"dark":true,"width":"480"}' }],
  ["non-finite width", { stored: '{"dark":true,"width":1e999}' }],
  ["zero width", { stored: '{"dark":true,"width":0}' }],
  ["negative width", { stored: '{"dark":true,"width":-1}' }],
  ["throwing getItem", { getItem() { throw new Error("storage unavailable"); } }],
  ["apply refusal", { stored: '{"dark":true,"width":480}', applyResult: 0 }, [{ dark: true, width: 480 }]],
]) {
  test(`preferences use the live baseline after ${label}`, () => {
    const { preferences, writes, applied, setCurrent } = preferencesFixture(options);
    preferences.restore();
    assert.deepEqual(applied, expectedApplied);
    preferences.sync();
    assert.deepEqual(writes, []);

    const changed = { dark: false, width: 400 };
    setCurrent(changed);
    preferences.sync();
    assert.deepEqual(writes, [changed]);
  });
}

test("preferences retry a failed write and skip writes without a session", () => {
  const { preferences, writes, setCurrent, failWrites } = preferencesFixture();
  setCurrent(null);
  preferences.restore();
  preferences.sync();
  assert.deepEqual(writes, []);

  const changed = { dark: true, width: 440 };
  setCurrent(changed);
  failWrites(true);
  preferences.sync();
  assert.deepEqual(writes, [changed]);
  failWrites(false);
  preferences.sync();
  preferences.sync();
  setCurrent(null);
  preferences.sync();
  assert.deepEqual(writes, [changed, changed]);
});

function dispatch(target, type, fields = {}) {
  const event = Object.assign(new Event(type, { cancelable: true }), fields);
  target.dispatchEvent(event);
  return event;
}

function inputsFixture(open = async () => {}) {
  const view = new EventTarget();
  const button = new EventTarget();
  const input = new EventTarget();
  input.files = [];
  let clicks = 0;
  input.click = () => { clicks++; };
  let value = "";
  Object.defineProperty(input, "value", {
    get: () => value,
    set(next) {
      value = next;
      if (next === "") input.files.length = 0;
    },
  });
  const classes = new Set();
  const calls = [];
  const errors = [];
  const disconnect = connectFileInputs({
    open(files) {
      calls.push({ files, inputValue: input.value });
      return open(files);
    },
  }, {
    view, button, input,
    dropTarget: {
      classList: {
        toggle: (name, force) => force ? classes.add(name) : classes.delete(name),
      },
    },
    onError: error => errors.push(error),
  });
  return { view, button, input, classes, calls, errors, disconnect, clicks: () => clicks };
}

test("picker opens on click, snapshots files before reset, and ignores empty changes", () => {
  const { button, input, calls, clicks, disconnect } = inputsFixture();
  dispatch(button, "click");
  assert.equal(clicks(), 1);

  const picked = file("picked.txt");
  input.value = "fake path";
  input.files.push(picked);
  dispatch(input, "change");
  assert.equal(input.value, "");
  assert.deepEqual(input.files, []);
  assert.deepEqual(calls, [{ files: [picked], inputValue: "" }]);

  dispatch(input, "change");
  assert.equal(calls.length, 1);
  disconnect();
});

test("only file drags are accepted and dropping clears the highlight", () => {
  const { view, classes, calls, disconnect } = inputsFixture();
  const dropped = file("dropped.txt");
  const text = { types: ["text/plain"], files: [dropped] };
  assert.equal(dispatch(view, "dragover", { dataTransfer: text }).defaultPrevented, false);
  assert.equal(dispatch(view, "drop", { dataTransfer: text }).defaultPrevented, false);
  assert.equal(classes.size, 0);
  assert.deepEqual(calls, []);

  const transfer = { types: ["text/plain", "Files"], files: [dropped], dropEffect: "none" };
  assert.equal(dispatch(view, "dragover", { dataTransfer: transfer }).defaultPrevented, true);
  assert.equal(transfer.dropEffect, "copy");
  assert.equal(classes.has("dropping"), true);
  dispatch(view, "dragleave", { relatedTarget: new EventTarget() });
  assert.equal(classes.has("dropping"), true);
  dispatch(view, "dragleave", { relatedTarget: null });
  assert.equal(classes.has("dropping"), false);

  dispatch(view, "dragover", { dataTransfer: transfer });
  assert.equal(dispatch(view, "drop", { dataTransfer: transfer }).defaultPrevented, true);
  assert.equal(classes.has("dropping"), false);
  transfer.files.length = 0;
  assert.deepEqual(calls, [{ files: [dropped], inputValue: "" }]);
  dispatch(view, "drop", { dataTransfer: transfer });
  assert.equal(calls.length, 1);
  disconnect();
});

test("disconnect clears the highlight and removes every listener", () => {
  const { view, button, input, classes, calls, clicks, disconnect } = inputsFixture();
  const picked = file("picked.txt");
  const dataTransfer = { types: ["Files"], files: [picked] };
  dispatch(view, "dragover", { dataTransfer });
  assert.equal(classes.has("dropping"), true);
  disconnect();
  assert.equal(classes.size, 0);

  input.value = "fake path";
  input.files.push(picked);
  dispatch(button, "click");
  dispatch(input, "change");
  assert.equal(clicks(), 0);
  assert.equal(input.value, "fake path");
  assert.equal(dispatch(view, "dragover", { dataTransfer }).defaultPrevented, false);
  assert.equal(classes.size, 0);
  classes.add("dropping");
  dispatch(view, "dragleave", { relatedTarget: null });
  assert.equal(dispatch(view, "drop", { dataTransfer }).defaultPrevented, false);
  assert.equal(classes.has("dropping"), true);
  assert.deepEqual(calls, []);
});

test("file input forwards a rejected open to onError", async () => {
  const pending = Promise.withResolvers();
  const { input, errors, disconnect } = inputsFixture(() => pending.promise);
  input.files.push(file("picked.txt"));
  dispatch(input, "change");
  const failure = new Error("open failed");
  pending.reject(failure);
  await assert.rejects(pending.promise, error => error === failure);
  assert.deepEqual(errors, [failure]);
  disconnect();
});
