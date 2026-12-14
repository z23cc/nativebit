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
  let active = null, last = 0, disposed = false;
  async function send(id, url, controller) {
    const start = performance.now();
    const timer = setTimeout(() => controller.abort(), 15000);
    let status = 0, result;
    try {
      const body = context.exports.request_body();
      const headers = new Headers();
      for (const line of context.exports.request_headers().split("\n")) {
        if (!line) continue;
        const colon = line.indexOf(":");
        headers.append(line.slice(0, colon), line.slice(colon + 1).trim());
      }
      const response = await fetch(url, {
        method: body ? "POST" : "GET", headers, body: body || undefined,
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
    if (active !== controller || disposed) return;
    active = null;
    if (context.exports.receive(id, status, Math.round(performance.now() - start), result)) {
      context.wake();
    }
  }
  function sync() {
    if (disposed) return;
    const id = context.exports.request_ticket();
    if (id === last) return;
    last = id;
    active?.abort();
    active = null;
    if (id) {
      active = new AbortController();
      void send(id, context.exports.request_url(), active);
    }
  }
  return {
    // Run after input dispatch, including frames that go straight to idle.
    beforeStep: () => queueMicrotask(sync),
    dispose() {
      disposed = true;
      active?.abort();
      active = null;
    }
  };
}
