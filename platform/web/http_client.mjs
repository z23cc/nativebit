async function readText(response, controller) {
  if (!response.body) return "";
  const reader = response.body.getReader();
  const bytes = new Uint8Array(256 * 1024);
  let used = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    if (value.length > bytes.length - used) {
      controller.abort();
      throw new RangeError("Response exceeds 256 KiB.");
    }
    bytes.set(value, used);
    used += value.length;
  }
  return new TextDecoder().decode(bytes.subarray(0, used));
}

export function connectHttp(context) {
  return transport(context, 1, false);
}

export function connectHttpGroup(context, capacity) {
  if (!Number.isSafeInteger(capacity) || capacity <= 0) throw new RangeError("Expected a positive HTTP capacity");
  if (typeof context.exports.request_method !== "function") {
    throw new TypeError("connectHttpGroup requires a request_method export");
  }
  return transport(context, capacity, true);
}

function transport(context, capacity, indexed) {
  const active = new Map();
  let last = 0, disposed = false;
  let warnedAboutMethod = false;
  async function send(id, index, controller) {
    const field = name => indexed ? context.exports[name](index) : context.exports[name]();
    const start = performance.now();
    const timer = setTimeout(() => controller.abort(), 15000);
    controller.signal.addEventListener("abort", () => clearTimeout(timer), { once: true });
    let status = 0, result;
    try {
      const url = field("request_url");
      const body = field("request_body");
      let method;
      if (indexed || typeof context.exports.request_method === "function") {
        method = field("request_method");
      } else {
        if (!warnedAboutMethod) {
          warnedAboutMethod = true;
          console.warn("connectHttp is inferring GET or POST because request_method is missing.");
        }
        method = body ? "POST" : "GET";
      }
      const allowsBody = method === "POST" || method === "PUT" || method === "PATCH";
      const headers = new Headers();
      for (const line of field("request_headers").split("\n")) {
        if (!line) continue;
        const colon = line.indexOf(":");
        headers.append(line.slice(0, colon), line.slice(colon + 1).trim());
      }
      const response = await fetch(url, {
        method, headers, body: allowsBody ? body : undefined,
        signal: controller.signal, credentials: "omit", cache: "no-store",
        referrerPolicy: "no-referrer", redirect: "error"
      });
      result = await readText(response, controller);
      status = response.status;
    } catch (error) {
      result = error instanceof RangeError ? error.message :
        controller.signal.aborted ? "Request timed out." :
          "Network, redirect or browser policy error.";
    } finally {
      clearTimeout(timer);
    }
    if (active.get(id) !== controller) return;
    active.delete(id);
    if (indexed) queueMicrotask(sync);
    if (context.exports.receive(id, status, Math.round(performance.now() - start), result)) {
      context.wake();
    }
  }
  function sync() {
    if (disposed) return;
    const pending = new Map();
    const count = indexed ? context.exports.request_count() : 1;
    for (let i = 0; i < count; i++) {
      const id = indexed ? context.exports.request_ticket(i) : context.exports.request_ticket();
      if (id > 0) pending.set(id, i);
    }
    for (const [id, controller] of active) {
      if (!pending.has(id)) {
        active.delete(id);
        controller.abort();
      }
    }
    if (!indexed && !pending.size) last = 0;
    // The snapshot is ordered by ticket. Unadmitted work stays in the model.
    for (const [id, index] of pending) {
      if (active.size >= capacity) break;
      if (indexed ? id <= last : id === last) continue;
      last = id;
      const controller = new AbortController();
      active.set(id, controller);
      void send(id, index, controller);
    }
  }
  return {
    beforeStep: () => queueMicrotask(sync),
    dispose() {
      disposed = true;
      for (const controller of active.values()) controller.abort();
      active.clear();
    }
  };
}
