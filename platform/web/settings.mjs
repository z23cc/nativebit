// Optional startApp hook. Browser preferences are estimates, not a device settings API.
export function connectSettings({ canvas, wake }) {
  const doc = canvas.ownerDocument, view = doc.defaultView;
  const motion = view.matchMedia("(prefers-reduced-motion: reduce)");
  const contrast = view.matchMedia("(prefers-contrast: more)");
  const forced = view.matchMedia("(forced-colors: active)");
  const sample = doc.createElement("span");
  sample.style.cssText = "position:absolute;top:0;left:0;display:block;visibility:hidden;pointer-events:none;font-size:medium;width:1em;height:0";
  doc.body.appendChild(sample);
  let pending = false, stopped = false, refresh;
  const skew = () => (view.Date || Date).now() - (view.performance || performance).now();
  let previous = skew();
  function clock() {
    const current = skew(), adjusted = Math.abs(current - previous) > 250;
    previous = current;
    return +adjusted + (new view.Intl.DateTimeFormat().resolvedOptions().timeZone || "") + "\n";
  }
  function change() {
    if (!stopped && !pending) { pending = true; wake(); }
  }
  const targets = [[motion, "change"], [contrast, "change"], [forced, "change"],
    [view, "languagechange"], [view, "focus"], [doc, "visibilitychange"]];
  for (const [target, type] of targets) target.addEventListener(type, change);
  const observer = view.ResizeObserver ? new view.ResizeObserver(change) : null;
  observer?.observe(sample);
  function read() {
    const options = new view.Intl.DateTimeFormat(undefined, { hour: "numeric" }).resolvedOptions();
    const locale = new view.Intl.Locale(options.locale);
    const region = locale.region || locale.maximize().region || "";
    const languages = view.navigator.languages?.length ? view.navigator.languages :
      [view.navigator.language || options.locale];
    const week = locale.getWeekInfo?.() ?? locale.weekInfo;
    const day = week?.firstDay ?? (["US","CA","MX","BR","JP","TW","HK","KR","IN","IL","TH","ID"].includes(region) ? 7 : 1);
    const size = parseFloat(view.getComputedStyle(sample).fontSize) || 16;
    return [languages.join(","), region, day, +!options.hour12, Math.round(100 * size / 16),
      +motion.matches, +(contrast.matches || forced.matches)].join("\n");
  }
  return {
    imports: { settings_read: read, settings_clock: clock, settings_register(f) { refresh = f; } },
    beforeStep() { if (pending) { pending = false; refresh?.(); } },
    dispose() {
      stopped = true;
      refresh = null;
      for (const [target, type] of targets) target.removeEventListener(type, change);
      observer?.disconnect();
      sample.remove();
    },
  };
}
