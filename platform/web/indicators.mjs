export function connectIndicators({canvas, wake}) {
  const nav = canvas.ownerDocument.defaultView.navigator;
  const supported = !!(nav.setAppBadge && nav.clearAppBadge);
  let changed = false;
  return {
    imports: {
      badge_supported: () => Number(supported),
      async badge_send(id, n, done) {
        try {
          changed = true;
          await (n ? nav.setAppBadge(n) : nav.clearAppBadge());
        } catch { done(id, -1); wake(); return; }
        done(id, 0); wake();
      },
    },
    dispose() { if (changed && supported) nav.clearAppBadge().catch(() => {}); },
  };
}
