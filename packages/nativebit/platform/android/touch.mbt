///|
priv struct HeldTouch {
  seq : UInt32
  ns : UInt64
  x : Float
  y : Float
  target : @engine.StableId
}

///|
/// The Java recognizer owns contact IDs. Only its primary sequence is a pointer.
/// Coordinates and scroll deltas are in points, angles in degrees, scale is a ratio.
/// Return reserved axes for Down, consumption for motion, or 6 on an invalid call.
pub fn Window::touch(
  self : Window,
  kind : Int32,
  seq : UInt32,
  ns : UInt64,
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
) -> Int32 {
  guard self.visible &&
    seq != 0U &&
    x.is_finite() &&
    y.is_finite() &&
    dx.is_finite() &&
    dy.is_finite() else {
    return 6
  }
  let driver = self.host.host().driver()
  let window = self.port.id
  match kind {
    0 | 1 | 2 | 3 => {
      let phase : @engine.PointerPhase = match kind {
        0 => Down
        1 => Move
        2 => Up
        _ => Cancel
      }
      let scene = driver.scene()
      if phase is Down {
        let axes = driver.touch_axes(x, y)
        let target = scene.hit_test_accepted_ext(x, y)
        let editable = target.is_present() &&
          (
            scene.control_flags_of(target) &
            (@engine.ctrl_editable_text | @engine.ctrl_text_input)
          ) !=
          0U
        // Cancel cannot undo an editor focus change or a widget's drag callback.
        if axes != 0 || editable || driver.ime_owner_id() is Some(_) {
          self.held = Some({ seq, ns, x, y, target, })
          return axes
        }
      } else if self.held is Some(press) {
        guard seq == press.seq else { return 0 }
        if phase is Cancel {
          self.held = None
          return 0
        }
        if scene.hit_test_accepted_ext(press.x, press.y) != press.target {
          if phase is Up {
            self.held = None
          }
          return 0
        }
        self.held = None
        self.host.handle_events([
          Pointer(window, press.ns, seq, Down, Primary, 0U, press.x, press.y),
        ])
      }
      self.host.handle_events([
        Pointer(window, ns, seq, phase, Primary, 0U, x, y),
      ])
      0
    }
    4 | 5 | 6 | 7 | 12 | 13 | 14 => {
      let phase : @engine.ScrollPhase = match kind {
        4 => Began
        5 => Changed
        6 => Ended
        7 => Cancelled
        _ => None
      }
      let momentum : @engine.MomentumPhase = match kind {
        12 => Began
        13 => Changed
        14 => Ended
        _ => None
      }
      // An edge ends Android momentum without another idle frame.
      if driver.push_scroll(
          x,
          y,
          dx,
          dy,
          now_ns=ns,
          phase~,
          momentum~,
          precise=true,
        ) {
        1
      } else {
        0
      }
    }
    8 | 9 | 10 | 11 => {
      guard dy > 0.0 else { return 6 }
      let phase : @engine.ScrollPhase = match kind {
        8 => Began
        9 => Changed
        10 => Ended
        _ => Cancelled
      }
      // The existing trackpad protocol reserves 0x2000 for rotation.
      self.host.handle_events([
        Scroll(window, ns, phase, None, true, 0x2000U, x, y, 0.0, dx),
      ])
      let took = driver.push_pinch(
        x,
        y,
        dy.to_double(),
        match kind {
          8 => Began
          9 => Changed
          10 => Ended
          _ => Cancelled
        },
        now_ns=ns,
      )
      if took {
        1
      } else {
        0
      }
    }
    _ => 6
  }
}
