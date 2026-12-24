export function connectPanels({canvas, wake}, resolveFile) {
  const view = canvas.ownerDocument.defaultView, nav = view.navigator;
  let closed = false;
  let printing, busy = false;
  function print(t,s,n,done) {
    const answer = code => { if (!closed) { done(t,code); wake(); } };
    if (!nav.userActivation?.isActive || busy) {
      const code = busy ? -3 : -4;
      return queueMicrotask(()=>answer(code));
    }
    printing?.();
    busy = true;
    let frame, url, timer;
    function remove() {
      if (printing !== remove) return;
      printing = undefined;
      clearTimeout(timer);
      frame?.remove();
      if (url) URL.revokeObjectURL(url);
      if (busy) { busy=false; answer(-4); }
    }
    printing = remove;
    try {
      const data = new Uint8Array(n);
      for (let i=0; i<n; i++) data[i] = s.charCodeAt(i>>1) >> ((i&1)*8);
      url = URL.createObjectURL(new Blob([data],{type:"application/pdf"}));
      frame = canvas.ownerDocument.createElement("iframe");
      frame.style.cssText="position:fixed;left:-10px;width:1px;height:1px;border:0";
      frame.tabIndex = -1;
      frame.src = url;
      frame.onerror = remove;
      frame.onload = () => {
        if (printing !== remove || !busy) return;
        try {
          frame.contentWindow.print();
          busy = false;
          answer(0);
        } catch { remove(); }
      };
      timer = setTimeout(remove, 120000);
      canvas.ownerDocument.body.append(frame);
    } catch { queueMicrotask(remove); }
  }
  async function run(mode, s) {
    if (!nav.userActivation?.isActive) return -4;
    if (!mode) return parseInt((await new view.EyeDropper().open()).sRGBHex.slice(1), 16);
    const [kind, ...items] = s.split("\0").slice(4);
    if (kind === "f" && !resolveFile) return -2;
    const data = kind === "f" ? {files:items.map(key=>resolveFile(key))}
      : kind === "u" ? {url:items[0]} : {text:items[0]};
    if (nav.canShare && !nav.canShare(data)) return -2;
    await nav.share(data);
    return 0;
  }
  return {imports:{
    panel_print: print,
    panel_supported: mode=>Number(!!(mode===2 ? view.print && nav.pdfViewerEnabled : mode ? nav.share : view.EyeDropper)),
    panel_send(mode,t,s,done) {
      run(mode,s).catch(e=>e.name==="AbortError"?-1:-4).then(n=>{
        if (!closed) { done(t,n); wake(); }
      });
    },
  }, dispose() { closed = true; printing?.(); }};
}
