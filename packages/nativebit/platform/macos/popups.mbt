///|
#borrow(out)
extern "C" fn nb_popup_screen(
  win : Int64,
  x : Float,
  y : Float,
  out : FixedArray[Float],
) = "nb_popup_screen"

///|
#borrow(base, extra)
extern "C" fn nb_popup_stage(
  win : Int64,
  idx : Int32,
  x : Float,
  y : Float,
  passive : Bool,
  base : FixedArray[Byte],
  n : Int32,
  extra : FixedArray[Byte],
  m : Int32,
) -> Bool = "nb_popup_stage"

///|
extern "C" fn nb_popup_finish(win : Int64, count : Int32) = "nb_popup_finish"

///|
extern "C" fn nb_popup_take_close(win : Int64) -> Int32 = "nb_popup_take_close"

///|
priv struct PopupSession {
  driver : @signal.SceneDriver
  host : @engine.PopupHost
  mut shown : Array[@engine.PopupPacket]
  mut failed : Array[@engine.StableId]
  stage : (Int32, @engine.PopupPacket) -> Bool
  finish : (Int32) -> Unit
}

///|
fn NativeWindow::install_popups(
  self : NativeWindow,
  runtime : @runtime_abi.RuntimeHost,
) -> Unit {
  let handle = self.handle
  let host : @engine.PopupHost = {
    owner: () => { x: 0.0, y: 0.0, scale: 1.0, },
    screen: (x, y) => {
      let r = FixedArray::make(5, 0.0F)
      nb_popup_screen(handle, x, y, r)
      { work: @nb.Rect::new(r[0], r[1], r[2], r[3]), scale: r[4], }
    },
  }
  runtime.set_popup_host(Some(host), screen_points=true)
  self.popups = Some({
    driver: runtime.driver(),
    host,
    shown: [],
    failed: [],
    stage: (i, p) => {
      nb_popup_stage(
        handle,
        i,
        p.bounds.x,
        p.bounds.y,
        p.passive,
        p.base,
        p.base.length(),
        p.sidecar,
        p.sidecar.length(),
      )
    },
    finish: n => nb_popup_finish(handle, n),
  })
}

///|
fn NativeWindow::sync_popups(self : NativeWindow) -> Unit {
  guard self.popups is Some(p) else { return }
  let close = nb_popup_take_close(self.handle)
  if close != 0 {
    if close == 2 {
      p.failed = p.shown.map(pic => pic.id)
      p.driver.scene().set_popup_host(None)
    } else {
      p.driver.dismiss_window_popups(p.shown)
    }
    p.shown = []
  }
  let scene = p.driver.scene()
  if !p.failed.is_empty() && !p.failed.any(id => scene.is_valid(id)) {
    p.failed = []
    scene.set_popup_host(Some(p.host), screen_points=true)
  }
}

///|
fn NativeWindow::with_popups(
  self : NativeWindow,
  draw : () -> @engine.SubmitResult,
) -> @engine.SubmitResult {
  match self.popups {
    Some(p) => p.submit(draw)
    None => draw()
  }
}

///|
fn PopupSession::submit(
  self : PopupSession,
  draw : () -> @engine.SubmitResult,
) -> @engine.SubmitResult {
  let scene = self.driver.scene()
  let packets = scene.popup_packets()
  if packets.is_empty() && self.shown.is_empty() {
    return draw()
  }
  let mut ready = true
  for i, p in packets {
    if !(self.stage)(i, p) {
      ready = false
      break
    }
  }
  let result = if ready { draw() } else { NeedFull }
  if result is Accepted {
    (self.finish)(packets.length())
    self.shown = packets
  } else if !packets.is_empty() {
    // Retry would replay the same split frame. Restage this opening in the owner.
    (self.finish)(0)
    self.shown = []
    self.failed = packets.map(p => p.id)
    scene.set_popup_host(None)
    return NeedFull
  }
  result
}
