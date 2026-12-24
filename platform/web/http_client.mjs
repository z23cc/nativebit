// Each Wasm port owns its admission queue. Handles here are unique across ports.
export function connectHttp({ wake }) {
  const live = new Map();
  let serial = 0, closed = false;

  function start(method, url, fields, packed, size, limit, headerLimit, idle, total, hops) {
    if (closed || serial === 0x7fffffff) return 0;
    const id = ++serial, controller = new AbortController();
    const q = { code: 0, value: "", resume: null, length: -1 };
    live.set(id, q);
    let reader, idleTimer, totalTimer, ended = false;
    const deadline = total ? performance.now() + total : Infinity;
    let quiet = Infinity;

    function finish(code) {
      if (ended) return;
      ended = true;
      clearTimeout(idleTimer);
      clearTimeout(totalTimer);
      if (code !== 2) {
        controller.abort();
        reader?.cancel().catch(() => {});
      }
      q.resume?.();
      q.resume = null;
      q.value = "";
      q.code = code;
      if (code) wake();
    }
    q.cancel = () => finish(0);
    function expired() {
      if (performance.now() >= deadline) finish(-2);
      else if (performance.now() >= quiet) finish(-1);
      return ended;
    }
    function armIdle() {
      clearTimeout(idleTimer);
      quiet = performance.now() + idle;
      idleTimer = setTimeout(() => finish(-1), idle);
    }
    function offer(code, value) {
      clearTimeout(idleTimer);
      quiet = Infinity;
      q.code = code;
      q.value = value;
      return new Promise(resolve => {
        q.resume = resolve;
        wake();
      });
    }

    async function send() {
      if (total) totalTimer = setTimeout(() => finish(-2), total);
      if (!size) armIdle();
      const headers = new Headers();
      if (fields) for (const line of fields.split("\n")) {
        const i = line.indexOf(":");
        headers.append(line.slice(0, i), line.slice(i + 1));
      }
      const body = /^(POST|PUT|PATCH)$/.test(method) ? new Uint8Array(size) : undefined;
      for (let i = 0; i < size; ++i) body[i] = packed.charCodeAt(i >> 1) >> (8 * (i & 1));
      const response = await fetch(url, {
        method, headers, body, signal: controller.signal, credentials: "omit",
        cache: "no-store", referrerPolicy: "no-referrer", redirect: hops ? "follow" : "manual",
      });
      if (expired()) return;
      if (response.type === "opaqueredirect" || (!hops && [301,302,303,307,308].includes(response.status))) {
        return finish(-4);
      }
      let head = "";
      for (const [name, text] of response.headers) {
        if (name === "set-cookie") continue;
        headerLimit -= name.length + text.length + 4;
        if (headerLimit < 0) return finish(-3);
        head += name + ":" + text + "\n";
      }
      const length = response.headers.get("content-length");
      if (response.body && response.type !== "cors" && !response.headers.has("content-encoding")
          && length !== null && /^\d+$/.test(length)) {
        if (Number(length) > limit) return finish(-3);
        q.length = Number(length);
      }
      await offer(response.status, head);
      if (expired()) return;
      if (!response.body) return finish(2);
      reader = response.body.getReader();
      armIdle();
      for (;;) {
        const { done, value } = await reader.read();
        if (expired()) return;
        if (done) return finish(2);
        if (value.length > limit) return finish(-3);
        limit -= value.length;
        for (let i = 0; i < value.length; i += 16384) {
          await offer(1, String.fromCharCode(...value.subarray(i, i + 16384)));
          if (expired()) return;
          armIdle();
        }
      }
    }
    send().catch(() => finish(-5));
    return id;
  }

  function cancel(id) {
    live.get(id)?.cancel();
    live.delete(id);
  }
  return {
    imports: {
      http_start: start,
      http_take(id) {
        const q = live.get(id);
        if (!q) return 0;
        const code = q.code;
        q.code = 0;
        return code;
      },
      http_length: id => live.get(id)?.length ?? -1,
      http_value: id => live.get(id)?.value ?? "",
      http_ack(id) {
        const q = live.get(id);
        if (!q?.resume) return;
        q.resume();
        q.resume = null;
        q.value = "";
      },
      http_cancel: cancel,
    },
    dispose() {
      closed = true;
      for (const id of live.keys()) cancel(id);
    },
  };
}
