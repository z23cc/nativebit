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
  ox : Float,
  oy : Float,
  passive : Bool,
  base : FixedArray[Byte],
  n : Int32,
  extra : FixedArray[Byte],
  m : Int32,
) -> Bool = "nb_popup_stage_plane"

///|
extern "C" fn nb_popup_finish(win : Int64, count : Int32) = "nb_popup_finish"

///|
extern "C" fn nb_popup_take_close(win : Int64) -> Int32 = "nb_popup_take_close"

///|
struct Session {
  handle : Int64
  screen_points : Bool
  driver : @signal.SceneDriver
  host : @engine.PopupHost
  mut shown : Array[@engine.PopupPacket]
  mut failed : Array[@engine.StableId]
  stage : (Int32, @engine.PopupPacket) -> Bool
  finish : (Int32) -> Unit
}

///|
pub fn Session::new(
  handle : Int64,
  runtime : @runtime_abi.RuntimeHost,
  screen_points~ : Bool,
) -> Session {
  let host : @engine.PopupHost = {
    owner: () => {
      if screen_points {
        { x: 0.0, y: 0.0, scale: 1.0, }
      } else {
        let r = FixedArray::make(8, 0.0F)
        nb_popup_screen(handle, 0.0, 0.0, r)
        { x: r[5], y: r[6], scale: r[7], }
      }
    },
    screen: (x, y) => {
      let r = FixedArray::make(8, 0.0F)
      nb_popup_screen(handle, x, y, r)
      { work: @nb.Rect::new(r[0], r[1], r[2], r[3]), scale: r[4], }
    },
  }
  runtime.set_popup_host(Some(host), screen_points~)
  {
    handle,
    screen_points,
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
        p.map.x,
        p.map.y,
        p.passive,
        p.base,
        p.base.length(),
        p.sidecar,
        p.sidecar.length(),
      )
    },
    finish: n => nb_popup_finish(handle, n),
  }
}

///|
pub fn Session::detach(self : Session) -> Unit {
  self.driver.scene().set_popup_host(None)
}

///|
pub fn Session::sync(p : Session) -> Unit {
  let close = nb_popup_take_close(p.handle)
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
    scene.set_popup_host(Some(p.host), screen_points=p.screen_points)
  }
}

///|
pub fn Session::submit(
  self : Session,
  draw : () -> @engine.SubmitResult,
) -> @engine.SubmitResult {
  let scene = self.driver.scene()
  let packets = scene.popup_packets()
  if packets.is_empty() && self.shown.is_empty() {
    return draw()
  }
  for i, p in packets {
    if !(self.stage)(i, p) {
      (self.finish)(0)
      self.shown = []
      self.failed = packets.map(p => p.id)
      scene.set_popup_host(None)
      return NeedFull
    }
  }
  let result = draw()
  if result is Accepted {
    (self.finish)(packets.length())
    self.shown = packets
  }
  result
}
