// Pass as startApp's setup, or compose its imports and dispose with the app's own.
export function pointerLock({canvas, input}) {
  const doc = canvas.ownerDocument;
  let pending = 0, active = 0, cancelled = false, closed = false;
  function send(id, phase, dx = 0, dy = 0) {
    if (!closed) input.push("nb_wb_push_pointer", dx, dy, phase, 0, 32768, id);
  }
  function failed(id) {
    if (!id || id !== pending) return;
    pending = 0;
    if (!cancelled) send(id, 2);
    if (closed) remove();
  }
  function change() {
    if (doc.pointerLockElement === canvas && pending) {
      const id = pending;
      pending = 0;
      if (cancelled || closed) doc.exitPointerLock();
      else { active = id; send(id, 0); }
    } else if (doc.pointerLockElement !== canvas && active) {
      const id = active;
      active = 0;
      send(id, 3);
    }
    if (closed && !pending) remove();
  }
  function move(e) {
    if (!active || doc.pointerLockElement !== canvas) return;
    e.stopImmediatePropagation();
    const samples = e.getCoalescedEvents?.();
    let x = 0, y = 0;
    for (const point of samples?.length ? samples : [e]) {
      x += point.movementX;
      y += point.movementY;
    }
    send(active, 1, x, y);
  }
  const error = () => failed(pending);
  const events = [["pointerlockerror", error], ["pointerlockchange", change], ["pointermove", move]];
  for (const [type, f] of events) doc.addEventListener(type, f, true);
  function emergency() {
    if (pending && !cancelled) { release(pending); send(pending, 3); }
    if (active && doc.pointerLockElement === canvas) doc.exitPointerLock();
  }
  const view = doc.defaultView;
  const exits = ["error", "unhandledrejection", "pagehide"];
  for (const type of exits) view?.addEventListener(type, emergency);
  function remove() {
    for (const type of exits) view?.removeEventListener(type, emergency);
    for (const [type, f] of events) doc.removeEventListener(type, f, true);
  }
  function release(id) {
    if (id === pending) cancelled = true;
    if (active && id === active) {
      active = 0;
      if (doc.pointerLockElement === canvas) doc.exitPointerLock();
    }
  }
  return {
    imports: {
      pointer_lock(id, take) {
        if (!take) { release(id); return 1; }
        if (closed || active || pending || doc.pointerLockElement ||
            view?.navigator?.userActivation?.isActive === false) return 0;
        pending = id;
        cancelled = false;
        try { canvas.requestPointerLock()?.catch(() => failed(id)); }
        catch { pending = 0; return 0; }
        return 1;
      },
    },
    dispose() {
      closed = true;
      release(active || pending);
      if (!pending) remove();
    },
  };
}
