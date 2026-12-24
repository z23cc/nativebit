// setup hook for startApp. Keep handles in JS and send opaque keys to MoonBit.
export function connectLaunch({ canvas, wake }) {
  const view = canvas.ownerDocument.defaultView;
  const queue = [], files = new Map();
  let size = 0, serial = 0, overflow = false, stopped = false, drain;
  function push(value) {
    if (stopped || overflow) return false;
    if (queue.length === 64 || size + value.length > 524288) overflow = true;
    else { queue.push(value); size += value.length; }
    wake();
    return !overflow;
  }
  function notice(value) {
    if (/^[\w.-]{1,64}(\/[\w.-]{1,64})?$/.test(value)) push("n" + value.replace("/", "\0"));
  }
  function protocol(target) {
    if (!target) return;
    const url = new URL(target);
    const value = url.searchParams.get("nb-url");
    if (url.origin === view.location.origin && url.pathname === view.location.pathname &&
        url.pathname.endsWith("/index.html") && url.searchParams.size === 1 &&
        !url.hash) {
      if (value && !value.includes("\0")) push("u" + value);
      else if (url.searchParams.has("nb-notice")) notice(url.searchParams.get("nb-notice"));
    }
  }
  let initial = view.location.href;
  protocol(initial);
  view.launchQueue?.setConsumer(({ files: handles, targetURL }) => {
    if (stopped) return;
    if (targetURL !== initial) protocol(targetURL);
    initial = null;
    if (!handles?.length) return;
    if (files.size + handles.length > 4096) { overflow = true; wake(); return; }
    const keys = handles.map(() => "launch:" + (++serial));
    if (push("f" + keys.join("\0"))) keys.forEach((key, i) => files.set(key, handles[i]));
  });
  return {
    notice,
    imports: {
      app_info() {
        const meta = canvas.ownerDocument.querySelector('meta[name="nativebit-app"]');
        return meta ? [new URL(".", view.location.href).href, ...JSON.parse(meta.content)].join("\0") : "";
      },
      launch_register(f) { drain = f; },
      launch_take() {
        if (queue.length) { const s = queue.shift(); size -= s.length; return s; }
        if (overflow) { overflow = false; return "!"; }
        return "";
      },
    },
    beforeStep() { drain?.(); },
    debug: {
      takeLaunchFile(key) { const file = files.get(key); files.delete(key); return file; },
    },
    dispose() {
      stopped = true; drain = null; queue.length = 0; files.clear();
      view.launchQueue?.setConsumer(() => {});
    },
  };
}
