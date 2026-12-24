export function connectLinks({ canvas, wake }) {
  const view = canvas.ownerDocument.defaultView;
  return { imports: {
    link_open(url) {
      let tab;
      try {
        if (!view.navigator.userActivation?.isActive) return 1;
        // Opening with noopener can also return null on success. Detach
        // the blank page before giving it the external destination.
        tab = view.open("about:blank", "_blank");
        if (!tab || tab.closed) return 1;
        tab.opener = null;
        tab.location.replace(url);
        return 0;
      } catch {
        tab?.close();
        return 1;
      } finally {
        wake();
      }
    },
  } };
}
