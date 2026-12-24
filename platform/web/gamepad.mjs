// Optional startApp setup. A browser may expose only animation-frame snapshots.
export function connectGamepad({canvas, wake}) {
  const view = canvas.ownerDocument.defaultView;
  let pads = [], active = false, dirty = false;
  const slots = Array.from({length:4}, () => ({down:[], edges:[], values:[]}));
  function devices(e) {
    if (e.type === "gamepaddisconnected") {
      const slot = slots[e.gamepad.index];
      if (slot) { slot.down = []; slot.edges = []; }
    }
    dirty = true;
    wake();
  }
  function raw({gamepad:p}) {
    const slot = slots[p.index];
    if (!slot || p.mapping !== "standard") return;
    p.buttons.slice(0,17).forEach(({value},i) => {
      const down = value >= .5;
      if (down !== !!slot.down[i] && slot.edges.length < 64)
        slot.edges.push(down ? i+1 : -i-1);
      slot.down[i] = down;
    });
  }
  function pad_active(on) {
    active = !!on;
    const method = active ? "addEventListener" : "removeEventListener";
    view[method]("gamepadconnected",devices);
    view[method]("gamepaddisconnected",devices);
    view[method]("gamepadrawinputchanged",raw);
    if (!active) {
      for (const p of pads) p?.vibrationActuator?.reset?.()?.catch(() => {});
      pads = [];
      for (const slot of slots) { slot.edges = []; slot.down = []; }
    }
  }
  function pad_poll() {
    dirty = false;
    if (!active) return;
    try { pads = Array.from(view.navigator.getGamepads()).slice(0,4); }
    catch { pads = []; }
    slots.forEach((slot,s) => {
      const p = pads[s];
      slot.name = p?.mapping === "standard" ? p.id || "Gamepad" : "";
      if (!slot.name) { slot.values = []; return; }
      const buttons = Array.from({length:17},(_,i) => p.buttons[i]?.value ?? 0);
      slot.down = buttons.map(v => v >= .5);
      slot.values = [...buttons, ...Array.from({length:4},(_,i) => p.axes[i] ?? 0), ...slot.edges];
      slot.edges = [];
    });
  }
  function pad_motors(s,strongMagnitude,weakMagnitude) {
    const motor = pads[s]?.vibrationActuator;
    if (!active || !slots[s]?.name || !motor?.playEffect) return false;
    try {
      motor.playEffect("dual-rumble",{duration:200,strongMagnitude,weakMagnitude}).catch(()=>{});
      return true;
    } catch { return false; }
  }
  return { imports: { pad_active, pad_ready:()=>dirty, pad_poll, pad_name:s=>slots[s].name,
    pad_value:(s,i)=> i===85 ? Math.max(0,slots[s].values.length-21) : slots[s].values[i] ?? 0,
    pad_motors }, dispose:()=>pad_active(false) };
}
