const DEFAULT_BACKOFF = [250, 500, 1000, 2000, 5000];
const MAX_EVENT_CHARS = 1024 * 1024;

function sleep(ms, signal, clock) {
  return new Promise(resolve => {
    if (signal.aborted) return resolve();
    const finish = () => {
      clock.clearTimeout(timer);
      signal.removeEventListener("abort", finish);
      resolve();
    };
    const timer = clock.setTimeout(finish, ms);
    signal.addEventListener("abort", finish, { once: true });
  });
}

function parseStream(lastEventId, publish, retry, active) {
  let line = "", skipLF = false, data = [], dataLength = 0, event = "";
  function endLine() {
    if (line === "") {
      publish(lastEventId, data.length ? { data: data.join("\n"), event: event || "message", id: lastEventId } : null);
      data = [];
      dataLength = 0;
      event = "";
      return;
    }
    const colon = line.indexOf(":");
    const field = colon === -1 ? line : line.slice(0, colon);
    let value = colon === -1 ? "" : line.slice(colon + 1);
    if (value.startsWith(" ")) value = value.slice(1);
    switch (field) {
      case "data":
        dataLength += value.length + 1;
        if (dataLength > MAX_EVENT_CHARS) throw new Error("SSE event exceeds size limit");
        data.push(value);
        break;
      case "event": event = value; break;
      case "id": if (!value.includes("\0")) lastEventId = value; break;
      case "retry":
        if (/^[0-9]+$/.test(value)) retry(Number(value));
        break;
    }
    line = "";
  }

  return text => {
    let from = 0;
    for (let i = 0; i < text.length && active(); i++) {
      const ch = text[i];
      if (skipLF) {
        skipLF = false;
        if (ch === "\n") {
          from = i + 1;
          continue;
        }
      }
      if (ch !== "\r" && ch !== "\n") continue;
      if (line.length + i - from > MAX_EVENT_CHARS) throw new Error("SSE line exceeds size limit");
      line += text.slice(from, i);
      endLine();
      skipLF = ch === "\r";
      from = i + 1;
    }
    if (!active()) return;
    if (line.length + text.length - from > MAX_EVENT_CHARS) throw new Error("SSE line exceeds size limit");
    line += text.slice(from);
  };
}

// Fetch's Headers accepts a ByteString. The SSE resume header is UTF-8.
function cursorHeader(id) {
  return id.replace(/[^\x00-\x7f]+/g, part => {
    let bytes = "";
    for (const byte of new TextEncoder().encode(part)) bytes += String.fromCharCode(byte);
    return bytes;
  });
}

/** Starts a single authenticated fetch stream. Callbacks are synchronous.
 *  close() aborts the stream and retry delay; await done to observe shutdown.
 *  The optional clock supplies setTimeout/clearTimeout for both deadlines and retries.
 */
export function connectFetchSse(url, {
  token, lastEventId = "", onEvent, onOpen, onError, onAuthFailure,
  fetch: fetchImpl = globalThis.fetch, clock = globalThis, sleep: wait = sleep,
  heartbeatMs = 45_000, backoffMs = DEFAULT_BACKOFF, maxBackoffMs = 5_000,
} = {}) {
  const lifetime = new AbortController();
  const { signal } = lifetime;
  const headers = new Headers({ Accept: "text/event-stream" });
  if (token) headers.set("Authorization", "Bearer " + token);
  const ladder = Array.from(backoffMs);
  if ([heartbeatMs, maxBackoffMs, ...ladder].some(ms => !Number.isFinite(ms) || ms <= 0 || ms > 0x7fffffff)
      || ladder.length === 0) throw new RangeError("Invalid SSE timing options");
  let cursor = lastEventId, serverDelay = 0;
  const close = () => lifetime.abort();
  let callbackFailed = false;
  const notify = (callback, ...args) => {
    if (signal.aborted) return;
    try {
      callback?.(...args);
    } catch (error) {
      callbackFailed = true;
      close();
      throw error;
    }
  };

  async function run() {
    let attempt = 0;
    while (!signal.aborted) {
      const request = new AbortController();
      let timer, reader;
      const abort = () => {
        request.abort();
        reader?.cancel().catch(() => {});
      };
      signal.addEventListener("abort", abort, { once: true });
      const resetDeadline = () => {
        clock.clearTimeout(timer);
        timer = clock.setTimeout(() => {
          request.abort(new Error("SSE heartbeat timeout"));
          reader?.cancel().catch(() => {});
        }, heartbeatMs);
      };
      try {
        resetDeadline();
        const requestHeaders = new Headers(headers);
        if (cursor) requestHeaders.set("Last-Event-ID", cursorHeader(cursor));
        const response = await fetchImpl(url, {
          headers: requestHeaders, signal: request.signal, cache: "no-store",
          credentials: "omit", redirect: "error",
        });
        if (request.signal.aborted) {
          response.body?.cancel().catch(() => {});
          if (signal.aborted) break;
          throw request.signal.reason;
        }
        if (response.status === 401 || response.status === 403) {
          notify(onAuthFailure, response.status);
          break;
        }
        if (response.status === 204) break;
        const type = response.headers.get("content-type")?.split(";")[0].trim().toLowerCase();
        if (response.status !== 200 || type !== "text/event-stream" || !response.body) {
          throw new Error("Invalid SSE response (" + response.status + ")");
        }

        reader = response.body.getReader();
        resetDeadline();
        notify(onOpen);
        const decoder = new TextDecoder();
        const parse = parseStream(cursor, (id, event) => {
          cursor = id;
          if (event) notify(onEvent, event);
        }, ms => { serverDelay = ms; }, () => !signal.aborted);
        while (!signal.aborted) {
          const { done, value } = await reader.read();
          if (signal.aborted) break;
          if (request.signal.aborted) throw request.signal.reason;
          if (done) {
            parse(decoder.decode());
            break;
          }
          if (!value.byteLength) continue;
          resetDeadline();
          attempt = 0;
          parse(decoder.decode(value, { stream: true }));
        }
      } catch (error) {
        if (signal.aborted) {
          // A callback error closes the client and rejects done.
          if (!callbackFailed) break;
          throw error;
        }
        notify(onError, request.signal.reason ?? error);
      } finally {
        clock.clearTimeout(timer);
        signal.removeEventListener("abort", abort);
        request.abort();
        reader?.releaseLock();
      }
      if (signal.aborted) break;
      const delay = Math.min(maxBackoffMs, Math.max(serverDelay, ladder[attempt]));
      attempt = Math.min(attempt + 1, ladder.length - 1);
      await wait(delay, signal, clock);
    }
  }

  const done = run().finally(close);
  return { close, done, get lastEventId() { return cursor; } };
}
