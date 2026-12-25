///|
priv struct Wave {
  f : Fx
  pixels : @engine.MockPixelPort
  node : @signal.NodeHandle
  at : @signal.Signal[Double]
  picked : @signal.Signal[(Double, Double)?]
  length : @signal.Signal[Double]
  view : @signal.Signal[(Double, Double)]
  enabled : @signal.Signal[Bool]
}

///|
/// 100 seconds over 200 points: loud in the first half, silent after it.
fn wave(selects~ : Bool = true, rtl~ : Bool = false) -> Wave raise {
  let (f, pixels) = picture_fx()
  if rtl {
    f.driver.bind_direction(f.scope, () => Rtl)
  }
  let sc = f.scope
  let at = sc.signal(0.0)
  let picked = sc.signal(None)
  let length = sc.signal(100.0)
  let view = sc.signal((0.0, 100.0))
  let enabled = sc.signal(true)
  let box = f.ui.column(sc, f.root, key=900UL)
  box.bind_layout(() => @engine.LayoutStyle::default().with_w(Pt(200)))
  let pick = (r : (Double, Double)?) => picked.set(r)
  let node = f.ui.waveform(
    sc,
    box,
    901UL,
    "Take one",
    () => length.get(),
    (from, _) => {
      if from < 50 {
        Some((-0.5, 0.5))
      } else if from < 90 {
        Some((0, 0))
      } else {
        None
      }
    },
    () => at.get(),
    t => at.set(t),
    view=() => view.get(),
    selection=() => picked.get(),
    on_select?=if selects { Some(pick) } else { None },
    enabled=() => enabled.get(),
  )
  f.picture_frames()
  { f, pixels, node, at, picked, length, view, enabled, }
}

///|
fn Wave::pointer(self : Wave, x : Float, phase : @engine.PointerPhase) -> Unit {
  let r = self.f.scene().abs_rect(self.node.id()).unwrap()
  self.f.driver.push_pointer(r.x + x, r.y + 10, phase)
}

///|
/// How many device pixels of the column under point `x` are drawn.
fn Wave::ink(self : Wave, x : Int32) -> Int32 raise {
  self.f.picture_frames()
  let s = self.f.scene().node_surface(self.node.id()).unwrap().surface
  let buffer = self.pixels.buffer(s).unwrap()
  let scale = buffer.width_px / 200
  let mut n = 0
  for y in 0..<buffer.height_px {
    if self.pixels.pixel(s, x * scale, y).unwrap().3 != b'\x00' {
      n += 1
    }
  }
  n / scale
}

///|
fn Wave::key(self : Wave, code : UInt32, mods~ : UInt32 = 0U) -> Unit raise {
  if !self.f.is_focused(self.node) {
    assert_true(self.f.driver.focus_id(self.node.id()))
  }
  self.f.press(code, mods~) |> ignore
  self.f.picture_frames()
}

///|
fn Wave::spoken(self : Wave) -> String {
  let packet = self.f.driver.encode_ax_packet_v7(1U).unwrap()
  ax_view(packet).iter().find_first(r => r.label == "Take one").unwrap().value
}

///|
test "a waveform draws the visible part and marks the position" {
  let w = wave()
  assert_true(w.ink(10) > 25 && w.ink(90) > 25)
  assert_true(w.ink(120) is (1..<=2))
  assert_eq(w.ink(190), 0)
  w.view.set((40, 60))
  assert_true(w.ink(90) > 25)
  assert_true(w.ink(110) is (1..<=2))
  w.at.set(50)
  w.picked.set(Some((45, 70)))
  w.f.picture_frames()
  let scene = w.f.scene()
  let r = scene.abs_rect(w.node.id()).unwrap()
  let kids = scene
    .children_ids(w.node.id())
    .map(id => {
      let k = scene.abs_rect(id).unwrap()
      (k.x - r.x, k.w)
    })
  assert_eq(kids, [(50, 150), (99, 2)])
}

///|
test "a click on a waveform seeks and a drag selects or seeks" {
  let w = wave()
  w.pointer(50, Down)
  w.pointer(52, Move)
  assert_eq(w.at.peek(), 0)
  w.pointer(52, Up)
  assert_eq((w.at.peek(), w.picked.peek()), (26, None))
  w.pointer(120, Down)
  w.pointer(80, Move)
  assert_eq(w.picked.peek(), Some((40, 60)))
  w.pointer(-30, Move)
  w.pointer(-30, Up)
  assert_eq((w.at.peek(), w.picked.peek()), (26, Some((0, 60))))
  w.pointer(100, Down)
  w.pointer(150, Move)
  w.pointer(150, Cancel)
  assert_eq(w.picked.peek(), Some((0, 60)))
  let w = wave(selects=false)
  w.pointer(50, Down)
  assert_eq(w.at.peek(), 25)
  w.pointer(100, Move)
  assert_eq(w.at.peek(), 50)
  w.pointer(100, Cancel)
  assert_eq((w.at.peek(), w.picked.peek()), (0, None))
}

///|
test "Shift moves the free end of a dragged selection and the release counts" {
  let w = wave()
  w.at.set(5)
  w.pointer(80, Down)
  w.pointer(100, Move)
  w.pointer(120, Up)
  assert_eq(w.picked.peek(), Some((40, 60)))
  let shift = @engine.mod_shift
  w.key(@engine.vk_right, mods=shift)
  assert_eq(w.picked.peek(), Some((40, 61)))
  w.picked.set(None)
  w.at.set(5)
  w.pointer(30, Down)
  w.pointer(100, Up)
  assert_eq((w.at.peek(), w.picked.peek()), (5, Some((15, 50))))
}

///|
test "a screen reader steps by the hundredth of the whole it was told" {
  let w = wave()
  w.view.set((0, 20))
  w.f.picture_frames()
  w.f.driver.encode_ax_publish_packet_v7(1U).unwrap() |> ignore
  w.f.driver.ax_published()
  assert_true(w.f.driver.push_ax_action(6, w.node.key()))
  assert_eq(w.at.peek(), 1)
}

///|
test "waveform keys move, select with Shift and follow the writing direction" {
  let w = wave()
  w.key(@engine.vk_right)
  assert_eq(w.at.peek(), 1)
  w.key(@engine.vk_page_down)
  assert_eq(w.at.peek(), 11)
  let shift = @engine.mod_shift
  w.key(@engine.vk_page_down, mods=shift)
  w.key(@engine.vk_right, mods=shift)
  assert_eq(w.picked.peek(), Some((11, 22)))
  w.key(@engine.vk_home, mods=shift)
  assert_eq((w.at.peek(), w.picked.peek()), (0, Some((0, 11))))
  assert_eq(w.spoken(), "0:00.0, 0:00.0–0:11.0")
  w.key(@engine.vk_escape)
  assert_eq(w.picked.peek(), None)
  w.key(@engine.vk_end)
  w.key(@engine.vk_right)
  assert_eq(w.at.peek(), 100)
  assert_eq(w.spoken(), "1:40.0")
  w.enabled.set(false)
  w.key(@engine.vk_home)
  assert_eq(w.at.peek(), 100)
  let w = wave(rtl=true)
  w.key(@engine.vk_left)
  assert_eq(w.at.peek(), 1)
  w.pointer(40, Down)
  w.pointer(40, Up)
  assert_eq(w.at.peek(), 80)
  assert_eq(w.ink(10), 0)
  assert_true(w.ink(190) > 25)
}

///|
test "a waveform survives numbers that make no sense" {
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  let w = wave()
  for view in [(nan, 1.0), (5, 5), (9, 3), (-inf, inf)] {
    w.view.set(view)
    assert_true(w.ink(10) > 25)
  }
  w.at.set(nan)
  w.picked.set(Some((nan, inf)))
  w.f.picture_frames()
  assert_eq(w.spoken(), "0:00.0, 0:00.0–1:40.0")
  for length in [nan, inf, -1.0, 0] {
    w.length.set(length)
    assert_eq(w.ink(10), 0)
    w.pointer(50, Down)
    w.pointer(50, Up)
    assert_true(w.at.peek().is_nan())
  }
}
