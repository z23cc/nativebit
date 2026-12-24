// Each Wasm port owns its admission queue. Handles here are unique across ports.
export function connectHttp({ wake, takeFile }) {
  const live = new Map();
  let serial = 0, closed = false;

  // Retain the tail of the last browser read even if a deadline expires
  // while the window is full. Ack moves it into the window synchronously.
  function fill(q) {
    const cap = q.ring.length;
    while (q.tail && q.used < cap) {
      const at = (q.offset + q.used) % cap;
      const n = Math.min(q.tail.length, cap - at, cap - q.used);
      q.ring.set(q.tail.subarray(0, n), at);
      q.used += n;
      q.tail = n === q.tail.length ? null : q.tail.subarray(n);
    }
  }

  function start(method, url, fields, packed, size, limit, headerLimit, idle, total, hops, browserCache, maxUpload) {
    if (closed || serial === 0x7fffffff) return 0;
    if (limit === -1) limit = Infinity; // SSE caps individual lines and events.
    const id = ++serial, controller = new AbortController();
    const q = { code: 0, value: "", resume: null, length: -1, end: 0,
      ring: null, offset: 0, used: 0, held: 0 };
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
      q.end = code;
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
    function stopIdle() {
      clearTimeout(idleTimer);
      quiet = Infinity;
    }
    function room() {
      return new Promise(resolve => { q.resume = resolve; });
    }

    const snapshots = [];
    async function upload(descriptor, headers) {
      const files = new Map(), parts = [];
      const records = new TextDecoder().decode(descriptor).split("\0");
      records.pop();
      const boundary = records[0]==="B" ? Array.from(crypto.getRandomValues(new Uint8Array(16)),
        x => x.toString(16).padStart(2,"0")).join("") : "";
      if (boundary) headers.set("Content-Type","multipart/form-data; boundary="+boundary);
      let remaining = maxUpload;
      for (const record of records) {
        if (expired()) return;
        let part;
        if (record[0]==="F") {
          const [,off,count,key] = /^F(\d+):(-?\d+):([\s\S]+)$/.exec(record);
          if (!files.has(key)) {
            const item = takeFile?.(key);
            const file = item?.getFile ? await item.getFile() : item;
            if (item?.getFile) snapshots.push([item, file.size]);
            files.set(key, file);
          }
          const f = files.get(key);
          if (!(f instanceof Blob) || +off > f.size || +count > f.size-off) throw -8;
          part = f.slice(+off, count==="-1" ? f.size : +off + +count);
        } else part = new Blob([record==="B" ? "--"+boundary : record.slice(1)]);
        remaining -= part.size;
        if (remaining < 0) throw -3;
        if (boundary && record!=="B") {
          for (let i=0;i<part.size;i+=65536) {
            if (expired()) return;
            const chunk=await part.slice(i,i+65536+boundary.length-1).text();
            if (chunk.includes(boundary)) throw -8;
          }
        }
        parts.push(part);
      }
      return new Blob(parts);
    }

    async function send() {
      if (total) totalTimer = setTimeout(() => finish(-2), total);
      if (!size) armIdle();
      const headers = new Headers();
      if (fields) for (const line of fields.split("\n")) {
        const i = line.indexOf(":");
        headers.append(line.slice(0, i), line.slice(i + 1));
      }
      let body = /^(POST|PUT|PATCH)$/.test(method) ? new Uint8Array(Math.abs(size)) : undefined;
      for (let i = 0; i < Math.abs(size); ++i) body[i] = packed.charCodeAt(i >> 1) >> (8 * (i & 1));
      if (size<0) {
        body=await upload(body,headers);
        if (expired()) return;
      }
      const response = await fetch(url, {
        method, headers, body, signal: controller.signal, credentials: "omit",
        cache: browserCache ? "default" : "no-store", referrerPolicy: "no-referrer", redirect: hops > 0 ? "follow" : "manual",
      });
      if (expired()) return;
      for (const [handle, expected] of snapshots) {
        if ((await handle.getFile()).size !== expected) return finish(-8);
      }
      if (expired()) return;
      const redirect = [301,302,303,307,308].includes(response.status);
      if (hops === -1 && (response.type === "opaqueredirect" || redirect)) {
        // Node Fetch can expose Location. Keep the browser contract uniform.
        response.body?.cancel().catch(() => {});
        q.code = 3;
        return finish(2);
      }
      if (response.type === "opaqueredirect" || (!hops && redirect)) {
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
      stopIdle();
      q.code = response.status;
      q.value = head;
      wake();
      if (!response.body) return finish(2);
      reader = response.body.getReader();
      const capacity = Math.min(limit, 1 << 20);
      for (;;) {
        if (capacity && q.used === capacity) await room();
        if (expired()) return;
        armIdle();
        const { done, value } = await reader.read();
        if (expired()) return;
        stopIdle();
        if (done) return finish(2);
        const count = Math.min(value.length, limit);
        limit -= count;
        if (count) {
          const notify = !q.used && !q.held && !q.code;
          q.ring ??= new Uint8Array(capacity);
          q.tail = value.subarray(0, count);
          fill(q);
          if (notify) wake();
        }
        if (count < value.length) return finish(-3);
      }
    }
    send().catch(e => finish(e===-3 || e===-8 ? e : -5));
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
        if (!q || q.held) return 0;
        if (q.code) {
          const head = q.code;
          q.code = 0;
          q.held = -1;
          return head;
        }
        if (!q.used) {
          const end = q.end;
          q.end = 0;
          return end;
        }
        q.held = Math.min(q.used, 256 << 10);
        for (let i = 0; i < q.held;) {
          const at = (q.offset + i) % q.ring.length;
          const n = Math.min(16384, q.held - i, q.ring.length - at);
          q.value += String.fromCharCode(...q.ring.subarray(at, at + n));
          i += n;
        }
        return 1;
      },
      http_length: id => live.get(id)?.length ?? -1,
      http_value: id => live.get(id)?.value ?? "",
      http_ack(id) {
        const q = live.get(id);
        if (!q?.held) return;
        if (q.held > 0) {
          q.offset = (q.offset + q.held) % q.ring.length;
          q.used -= q.held;
          fill(q);
          if (q.used < q.ring.length) {
            q.resume?.();
            q.resume = null;
          }
        }
        q.held = 0;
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
