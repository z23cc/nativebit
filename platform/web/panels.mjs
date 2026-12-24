export function connectPanels({canvas, wake}, resolveFile) {
  const view = canvas.ownerDocument.defaultView, nav = view.navigator;
  let closed = false;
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
    panel_supported: mode=>Number(!!(mode ? nav.share : view.EyeDropper)),
    panel_send(mode,t,s,done) {
      run(mode,s).catch(e=>e.name==="AbortError"?-1:-4).then(n=>{
        if (!closed) { done(t,n); wake(); }
      });
    },
  }, dispose() { closed = true; }};
}
