import assert from "node:assert/strict";
import { setImmediate } from "node:timers/promises";
import test from "node:test";
import { connectHttp, connectHttpGroup } from "../platform/web/http_client.mjs";

const urlFor = ticket => `https://example.test/requests/${ticket}`;
const request = (ticket, body = "", headers = "", method = "GET") => ({
  ticket, url: urlFor(ticket), body, headers, method,
});

function mockHttp(t, connect, { legacy = false, explicitMethod = !legacy, receiveResult = () => 1 } = {}) {
  const fetches = [];
  const received = [];
  let requests = [];
  let wakes = 0;
  const originalFetch = globalThis.fetch;
  globalThis.fetch = (url, options) => new Promise((resolve, reject) => {
    fetches.push({
      url,
      options,
      respond(status, body) {
        resolve(new Response(body, { status }));
      },
      reject,
    });
  });

  const requestField = (field, empty) => index => {
    if (legacy) {
      assert.equal(index, undefined);
      return requests[0]?.[field] ?? empty;
    }
    assert.ok(Number.isInteger(index) && index >= 0 && index < requests.length);
    return requests[index][field];
  };
  const context = {
    exports: {
      request_ticket: requestField("ticket", 0),
      request_url: requestField("url", ""),
      request_body: requestField("body", ""),
      request_headers: requestField("headers", ""),
      receive(ticket, status, ms, body) {
        received.push({ ticket, status, ms, body });
        return receiveResult(ticket);
      },
    },
    wake() {
      wakes++;
    },
  };
  if (!legacy) context.exports.request_count = () => requests.length;
  if (explicitMethod) context.exports.request_method = requestField("method", "");

  const client = connect(context);
  t.after(async () => {
    try {
      client.dispose();
      for (const fetch of fetches) fetch.reject(new Error("Test finished"));
      await setImmediate();
    } finally {
      globalThis.fetch = originalFetch;
    }
  });

  return {
    client,
    fetches,
    received,
    get wakes() { return wakes; },
    setRequests(...snapshot) { requests = snapshot; },
    async sync() {
      client.beforeStep();
      await setImmediate();
    },
  };
}

test("group requires a callable request_method export at connection", () => {
  for (const exports of [{}, { request_method: "GET" }]) {
    assert.throws(() => connectHttpGroup({ exports }, 1), {
      name: "TypeError",
      message: /request_method/,
    });
  }
});

test("group starts up to capacity and delivers responses by ticket in completion order", async t => {
  const http = mockHttp(t, context => connectHttpGroup(context, 2), {
    receiveResult: ticket => ticket === 14 ? 0 : 1,
  });
  http.setRequests(request(11), request(14, "payload", "X-Test: second", "POST"), request(20));

  http.client.beforeStep();
  assert.equal(http.fetches.length, 0);
  await setImmediate();
  assert.deepEqual(http.fetches.map(fetch => fetch.url), [urlFor(11), urlFor(14)]);
  assert.equal(http.fetches[0].options.method, "GET");
  assert.equal(http.fetches[0].options.body, undefined);
  assert.equal(http.fetches[1].options.method, "POST");
  assert.equal(http.fetches[1].options.body, "payload");
  assert.equal(http.fetches[1].options.headers.get("X-Test"), "second");

  http.fetches[1].respond(201, "second finished first");
  await http.sync();
  assert.equal(http.wakes, 0);
  assert.deepEqual(http.fetches.map(fetch => fetch.url), [urlFor(11), urlFor(14), urlFor(20)]);

  http.fetches[0].respond(200, "first finished second");
  await setImmediate();
  http.fetches[2].respond(202, "queued");
  await http.sync();
  assert.deepEqual(http.received.map(({ ticket, status, body }) => [ticket, status, body]), [
    [14, 201, "second finished first"],
    [11, 200, "first finished second"],
    [20, 202, "queued"],
  ]);
  for (const { ms } of http.received) assert.ok(Number.isInteger(ms) && ms >= 0);
  assert.equal(http.wakes, 2);
  assert.equal(http.fetches.length, 3);
});

test("group forwards request_method from each request index", async t => {
  const http = mockHttp(t, context => connectHttpGroup(context, 5));
  http.setRequests(
    request(21, "unexpected body", "", "GET"),
    request(24, "", "", "POST"),
    request(28, '{"put":true}', "", "PUT"),
    request(32, "", "", "PATCH"),
    request(35, "unexpected body", "", "DELETE"),
  );
  await http.sync();
  assert.deepEqual(http.fetches.map(({ url, options: { method, body } }) => [url, method, body]), [
    [urlFor(21), "GET", undefined],
    [urlFor(24), "POST", ""],
    [urlFor(28), "PUT", '{"put":true}'],
    [urlFor(32), "PATCH", ""],
    [urlFor(35), "DELETE", undefined],
  ]);
});

test("group cancels a removed ticket and keeps an in-flight ticket whose slot shifts", async t => {
  const http = mockHttp(t, context => connectHttpGroup(context, 2));
  const survivor = request(42);
  const queued = request(47, "queued body", "X-Test: queued", "POST");
  http.setRequests(request(40), survivor, queued);
  await http.sync();
  const [canceled, retained] = http.fetches;

  http.setRequests(survivor, queued);
  await http.sync();
  assert.equal(canceled.options.signal.aborted, true);
  assert.equal(retained.options.signal.aborted, false);
  assert.deepEqual(http.fetches.map(fetch => fetch.url), [urlFor(40), urlFor(42), urlFor(47)]);
  assert.equal(http.fetches[2].options.body, "queued body");
  assert.equal(http.fetches[2].options.headers.get("X-Test"), "queued");

  // The fetch mock deliberately ignores abort and still resolves.
  canceled.respond(200, "stale");
  await setImmediate();
  assert.deepEqual(http.received, []);
  assert.equal(http.wakes, 0);

  retained.respond(200, "retained");
  http.fetches[2].respond(200, "admitted");
  await setImmediate();
  assert.deepEqual(http.received.map(({ ticket, body }) => [ticket, body]), [
    [42, "retained"], [47, "admitted"],
  ]);
  assert.equal(http.wakes, 2);
});

test("group does not resend a completed ticket still present in snapshots", async t => {
  const http = mockHttp(t, context => connectHttpGroup(context, 1));
  const completed = request(50);
  http.setRequests(completed);
  await http.sync();
  http.fetches[0].respond(200, "complete");
  await setImmediate();

  await http.sync();
  assert.equal(http.fetches.length, 1);
  http.setRequests(completed, request(51));
  await http.sync();
  assert.deepEqual(http.fetches.map(fetch => fetch.url), [urlFor(50), urlFor(51)]);
  assert.deepEqual(http.received.map(({ ticket }) => ticket), [50]);
});

test("group dispose aborts active fetches and ignores queued syncs and late results", async t => {
  const http = mockHttp(t, context => connectHttpGroup(context, 2));
  http.setRequests(request(61), request(62), request(63));
  await http.sync();
  assert.equal(http.fetches.length, 2);

  http.client.beforeStep();
  http.client.dispose();
  assert.ok(http.fetches.every(fetch => fetch.options.signal.aborted));
  http.fetches[0].respond(200, "late");
  http.fetches[1].reject(new Error("Aborted"));
  http.setRequests(request(70));
  await http.sync();
  assert.equal(http.fetches.length, 2);
  assert.deepEqual(http.received, []);
  assert.equal(http.wakes, 0);
});

test("legacy connectHttp retains the single-request ABI and drops replaced responses", async t => {
  const warn = t.mock.method(console, "warn", () => {});
  const http = mockHttp(t, connectHttp, { legacy: true });
  http.setRequests(request(81));
  await http.sync();
  const [replaced] = http.fetches;
  assert.equal(warn.mock.callCount(), 1);
  assert.equal(replaced.options.method, "GET");
  assert.equal(replaced.options.body, undefined);
  http.setRequests(request(84, "legacy body", "X-Test: legacy"));
  await http.sync();
  assert.equal(replaced.options.signal.aborted, true);
  assert.deepEqual(http.fetches.map(fetch => fetch.url), [urlFor(81), urlFor(84)]);
  assert.equal(http.fetches[1].options.method, "POST");
  assert.equal(http.fetches[1].options.body, "legacy body");
  assert.equal(http.fetches[1].options.headers.get("X-Test"), "legacy");
  assert.equal(warn.mock.callCount(), 1);

  replaced.respond(200, "stale legacy response");
  await setImmediate();
  assert.deepEqual(http.received, []);
  assert.equal(http.wakes, 0);

  http.fetches[1].respond(201, "legacy response");
  await setImmediate();
  await http.sync();
  assert.equal(http.fetches.length, 2);
  assert.deepEqual(http.received.map(({ ticket, status, body }) => [ticket, status, body]), [
    [84, 201, "legacy response"],
  ]);
  assert.equal(http.wakes, 1);
});

test("connectHttp forwards request_method without passing an index", async t => {
  const http = mockHttp(t, connectHttp, { legacy: true, explicitMethod: true });
  http.setRequests(request(91, "", "Content-Type: application/json", "PATCH"));
  await http.sync();
  assert.equal(http.fetches.length, 1);
  const [{ url, options }] = http.fetches;
  assert.equal(url, urlFor(91));
  assert.equal(options.method, "PATCH");
  assert.equal(options.body, "");
  assert.equal(options.headers.get("Content-Type"), "application/json");
});
