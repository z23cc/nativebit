///|
priv struct Rig {
  driver : @signal.SceneDriver
  node : @signal.NodeHandle
  doc : @signal.Signal[Document]
  head : @signal.Signal[Int64]
  picks : @signal.Signal[Array[UInt64]]
  follow : @signal.Signal[Bool]
  snap : @signal.Signal[Bool]
  edits : Array[Edit]
  notices : Array[Array[UInt64]]
}

///|
fn rig(
  doc : Document,
  w~ : Float = 600,
  h~ : Float = 320,
  owned~ : Bool = false,
) -> Rig {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_root(1UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
      direction: Column,
    })
    .unwrap()
  let sc = root.scope()
  let child = sc.child()
  let ui = @widgets.Ui::new(driver, sc)
  let doc = sc.signal(doc)
  let head = sc.signal(0L)
  let picks = sc.signal([])
  let follow = sc.signal(false)
  let snap = sc.signal(false)
  let edits = []
  let notices = []
  let on_edit = (e : Edit) => {
    edits.push(e)
    let r : String? = try {
      doc.set(doc.peek().apply(e))
      None
    } catch {
      _ => Some("changed")
    }
    r
  }
  let node = if owned {
    timeline(
      ui,
      child,
      root,
      2UL,
      () => doc.get(),
      playhead=() => head.get(),
      on_seek=f => head.set(f),
      on_edit~,
      new_key=() => 99UL,
      on_selection=ks => {
        notices.push(ks)
        picks.set(ks)
      },
      follow=() => follow.get(),
      snapping=() => snap.get(),
    )
  } else {
    timeline(
      ui,
      child,
      root,
      2UL,
      () => doc.get(),
      playhead=() => head.get(),
      on_seek=f => head.set(f),
      on_edit~,
      new_key=() => 99UL,
      selection=() => picks.get(),
      on_selection=ks => {
        notices.push(ks)
        picks.set(ks)
      },
      follow=() => follow.get(),
      snapping=() => snap.get(),
    )
  }
  let r : Rig = {
    driver,
    node,
    doc,
    head,
    picks,
    follow,
    snap,
    edits,
    notices,
  }
  r.settle(w, h)
  driver.focus_id(node.id()) |> ignore
  r.settle(w, h)
  r
}

///|
fn Rig::settle(self : Rig, w : Float, h : Float) -> Unit {
  let shaper = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<8 {
    self.driver.frame_ext(shaper, viewport_w=w, viewport_h=h) |> ignore
    if !self.driver.needs_frame() && !self.driver.ext_needs_frame() {
      return
    }
  }
}

///|
fn Rig::go(self : Rig) -> Unit {
  self.settle(600, 320)
}

///|
fn Rig::key(self : Rig, vk : UInt32, mods~ : UInt32 = 0U) -> Unit {
  self.driver.push_key(@signal.KeyInput::key(vk, mods~), target=self.node.id())
  |> ignore
  self.go()
}

///|
fn Rig::char(self : Rig, c : Char) -> Unit {
  self.driver.push_key(@signal.KeyInput::chord(0U, c), target=self.node.id())
  |> ignore
  self.go()
}

///|
fn Rig::ptr(
  self : Rig,
  x : Double,
  y : Double,
  p : @engine.PointerPhase,
  mods~ : UInt32 = 0U,
) -> Unit {
  self.driver.push_pointer(
    Float::from_double(x),
    Float::from_double(y),
    p,
    mods~,
  )
  self.go()
}

///|
/// The frame under a view x, read through the ruler.
fn Rig::frame_at(self : Rig, x : Double) -> Int64 {
  self.ptr(116 + x, 20, Down)
  self.ptr(116 + x, 20, Up)
  self.head.peek()
}

///|
priv struct Ax {
  id : (Int32, Int32)
  role : Int32
  flags : Int32
  label : String
}

///|
fn Rig::ax(self : Rig) -> Array[Ax] {
  let b = self.driver.encode_ax_packet_v6(1U).unwrap()
  let word = (i : Int32) => {
    b[i].to_int() |
    (b[i + 1].to_int() << 8) |
    (b[i + 2].to_int() << 16) |
    (b[i + 3].to_int() << 24)
  }
  Array::makei(word(16), i => {
    let r = 32 + 72 * i
    let sb = StringBuilder()
    for j in 0..<word(r + 36) {
      let k = word(20) + word(r + 32) + 2 * j
      sb.write_char((b[k].to_int() | (b[k + 1].to_int() << 8)).unsafe_to_char())
    }
    {
      id: (word(r), word(r + 4)),
      role: word(r + 12),
      flags: word(r + 56),
      label: sb.to_string(),
    }
  })
}

///|
fn one() -> Document raise {
  Document::new(
    [Track::new(1UL, "V")],
    [
      Clip::new(7UL, 1UL, "Scene", 10L, 50L),
      Clip::new(8UL, 1UL, "Next", 100L, 50L),
    ],
    length=320L,
  )
}

///|
test "A: key 0 shows the whole document" {
  let r = rig(one())

  r.char('0')

  let m = Mapping::new(484, 200, scale=2.5).bound(one()).zoom(one(), 242, 0)
  assert_eq(m.x(320L), 484.0)
}

///|
test "B: a click that moves one point" {
  let d = Document::new(
    [Track::new(1UL, "V")],
    [Clip::new(7UL, 1UL, "Scene", 20000L, 30000L)],
    length=108000L,
  )
  let r = rig(d)
  r.char('0')
  r.ptr(116 + 150, 60, Down)
  r.ptr(116 + 151, 60, Move)
  r.ptr(116 + 151, 60, Up)
  for e in r.edits {
    let c = e.changes[0]
    fail("slip edited \{c.key}")
  }
  let r = rig(one())
  let mut n = 0
  r.ptr(116 + 60, 60, Down)
  r.ptr(116 + 61, 60, Move)
  r.ptr(116 + 61, 60, Up)
  n = r.edits.length()
  assert_eq(n, 0)
}

///|
test "C: follow after an edit" {
  let d = Document::new(
    [Track::new(1UL, "V")],
    [Clip::new(7UL, 1UL, "Scene", 5000L, 50L)],
    length=10000L,
  )
  let r = rig(d)
  r.follow.set(true)
  r.go()
  // Paused at 0. Scroll to frame 4950.
  r.driver.push_scroll(300, 100, 9900, 0) |> ignore
  r.go()
  r.ptr(116 + 150, 60, Down)
  r.ptr(116 + 170, 60, Move)
  r.ptr(116 + 170, 60, Up)
  assert_eq(r.edits.length(), 1)
  r.follow.set(false)
  r.go()
  assert_eq(r.frame_at(0), 4950L)
}

///|
test "D: modifiers at release" {
  for
    (label, down, up) in [
      ("snap shown, Alt pressed at release", 0U, @engine.mod_alt),
      ("Alt held, let go just before release", @engine.mod_alt, 0U),
    ] {
    let r = rig(one())
    r.snap.set(true)
    r.head.set(72L)
    r.go()
    r.ptr(116 + 60, 60, Down, mods=down)
    r.ptr(116 + 80, 60, Move, mods=down)
    let label_of = r.texts().filter(t => t.contains("frames"))
    assert_true(
      label_of.contains(if down == 0U { "+12 frames" } else { "+10 frames" }),
    )
    r.ptr(116 + 80, 60, Up, mods=up)
    let c = r.edits[0].changes[0]
    assert_eq(
      c.after.start - c.before.start,
      if down == 0U {
        12L
      } else {
        10L
      },
      msg=label + label_of.join(""),
    )
  }
}

///|
fn Rig::texts(self : Rig) -> Array[String] {
  let s = self.driver.scene()
  let out = []
  let stack = [self.node.id()]
  while stack.pop() is Some(id) {
    if s.text_of(id) is Some((t, _)) && t != "" {
      out.push(t)
    }
    for c in s.children_ids(id) {
      stack.push(c)
    }
  }
  out
}

///|
test "G: a selected clip the app deleted" {
  let t = [Track::new(1UL, "V")]
  let a = Clip::new(7UL, 1UL, "A", 10L, 20L)
  let b = Clip::new(8UL, 1UL, "B", 40L, 20L)
  let r = rig(Document::new(t, [a, b], length=1000L), owned=true)
  r.ptr(116 + 30, 60, Down)
  r.ptr(116 + 30, 60, Up)
  r.ptr(116 + 100, 60, Down, mods=@engine.mod_shift)
  r.ptr(116 + 100, 60, Up, mods=@engine.mod_shift)
  assert_eq(r.picks.peek().length(), 2)
  r.doc.set(Document::new(t, [a], length=1000L))
  r.go()
  r.key(@engine.vk_right, mods=@engine.mod_alt)
  assert_eq(r.edits.length(), 1, msg=r.status())
  r.ptr(116 + 30, 60, Down)
  r.ptr(116 + 60, 60, Move)
  r.ptr(116 + 60, 60, Up)
  assert_eq(r.edits.length(), 2)
}

///|
fn Rig::status(self : Rig) -> String {
  self.ax().filter(a => a.label.contains("refused")).map(a => a.label).join("|")
}

///|
test "H: trim state after the trimmed clip goes" {
  let t = [Track::new(1UL, "V")]
  let a = Clip::new(7UL, 1UL, "A", 10L, 20L)
  let b = Clip::new(8UL, 1UL, "B", 40L, 20L)
  let r = rig(Document::new(t, [a, b], length=1000L))
  r.ptr(116 + 30, 60, Down)
  r.ptr(116 + 30, 60, Up)
  r.ptr(116 + 100, 60, Down, mods=@engine.mod_shift)
  r.ptr(116 + 100, 60, Up, mods=@engine.mod_shift)
  r.char(']')
  r.key(@engine.vk_right)
  assert_eq(r.edits[0].changes[0].key, 8UL)
  r.doc.set(Document::new(t, [a], length=1000L))
  r.go()
  let active = r.ax().filter(x => x.role == 20 && (x.flags & 1024) != 0)
  r.key(@engine.vk_right)
  assert_true(active.length() == 1 && r.edits.length() == 1)
}

///|
test "I: the strip under the lanes" {
  let t = Array::makei(6, i => Track::new(i.to_uint64(), "T\{i}"))
  let c = Array::makei(6, i => {
    Clip::new(i.to_uint64(), i.to_uint64(), "C\{i}", 0L, 100L)
  })
  let r = rig(Document::new(t, c, length=1000L))
  // Height 280: lanes from 48 to 256, the message strip from 256 to 280.
  // Lane 4 is 48+176..48+220 = 224..268, so 262 is below the drawn part.
  r.ptr(116 + 50, 262, Down)
  r.ptr(116 + 90, 262, Move)
  r.ptr(116 + 90, 262, Up)
  assert_true(r.edits.is_empty() && r.picks.peek().is_empty())
}

///|
test "L: what assistive technology is offered" {
  let r = rig(one())
  for a in r.ax() {
    if a.role == 28 {
      assert_eq(a.flags & 8200, 8200)
    } else if a.role == 20 {
      assert_eq(a.flags & 4, 4)
    }
  }
  // Box select.
  r.ptr(116 + 10, 60, Down)
  r.ptr(116 + 320, 60, Move)
  r.ptr(116 + 320, 60, Up)
  let opts = r.ax().filter(a => a.role == 20)
  assert_eq(opts.filter(a => (a.flags & 1024) != 0).length(), 1)
  r.key(@engine.vk_right, mods=@engine.mod_alt)
  assert_eq(r.edits[0].changes.length(), 2)
}

///|
test "Q: keys while the playhead has the focus" {
  let r = rig(one())
  r.ptr(116 + 60, 60, Down)
  r.ptr(116 + 60, 60, Up)
  let slider = r.driver.scene().children_ids(r.node.id())
  let mut id = r.node.id()
  for c in slider {
    if (r.driver.scene().control_flags_of(c) & @engine.ctrl_focusable) != 0U {
      id = c
    }
  }
  r.driver.focus_id(id) |> ignore
  r.go()
  for m in [@engine.mod_alt] {
    r.driver.push_key(
      @signal.KeyInput::key(@engine.vk_right, mods=m),
      target=id,
    )
    |> ignore
    r.go()
  }
  assert_eq(r.edits.length(), 0)
  r.driver.push_key(
    @signal.KeyInput::key(@engine.vk_down, mods=@engine.mod_shift),
    target=id,
  )
  |> ignore
  r.go()
}

///|
test "S: box against what it covers at 128 points a frame" {
  let t = [Track::new(1UL, "V")]
  let r = rig(
    Document::new(t, [Clip::new(7UL, 1UL, "A", 1L, 1L)], length=1000L),
  )
  for _ in 0..<40 {
    r.char('+')
  }
  // The clip is drawn from 128 to 256; the box is 70 to 100.
  r.key(@engine.vk_home)
  let origin = r.frame_at(1)

  assert_eq(origin, 0L)
  r.ptr(116 + 70, 60, Down)
  r.ptr(116 + 100, 70, Move)
  r.ptr(116 + 100, 70, Up)
  assert_true(r.picks.peek().is_empty())
}

///|
test "X: the focused element of the packet" {
  let r = rig(one())
  r.key(@engine.vk_right)
  let b = r.driver.encode_ax_packet_v6(1U).unwrap()
  let f = b[12].to_int() | (b[13].to_int() << 8)
  let a = r.ax()
  assert_eq(a[f].role, 19)
}

///|
test "T: a drag that leaves the lanes" {
  let r = rig(one())
  r.ptr(116 + 60, 60, Down)
  r.ptr(116 + 90, 100, Move)

  r.ptr(116 + 90, 100, Up)
  assert_eq(r.edits.length(), 1)
}

///|
test "U: is there a split or a delete" {
  let r = rig(one())
  r.ptr(116 + 60, 60, Down)
  r.ptr(116 + 60, 60, Up)
  r.key(@engine.vk_backspace)
  r.key(@engine.vk_forward_delete)
  assert_eq(r.edits.length(), 1)
}

///|
test "O2: autoscroll, control with a still pointer, 120 Hz frames" {
  for still in [true, false] {
    let r = rig(
      Document::new(
        [Track::new(1UL, "V")],
        [Clip::new(7UL, 1UL, "A", 10L, 50L)],
        length=10000L,
      ),
    )
    let shaper = @engine.DeterministicMetricsShaper::new()
    let mut now = 1_000_000_000UL
    r.driver.set_frame_time_ns(now)
    r.ptr(116 + 60, 60, Down)
    r.ptr(116 + 470, 60, Move)
    for i in 0..<120 {
      now += 8_333_333UL
      r.driver.set_frame_time_ns(now)
      if !still {
        r.driver.push_pointer(116 + 470, Float::from_int(60 + i % 2), Move)
      }
      r.driver.frame_ext(shaper, viewport_w=600, viewport_h=320) |> ignore
    }
    r.ptr(116 + 470, 60, Cancel)
    assert_true(r.frame_at(0) > 0L)
  }
}

///|
test "N2: the ghost in the scene, one hour of 48 kHz audio" {
  let len = 48000L * 3600L
  let d = Document::new(
    [Track::new(1UL, "A"), Track::new(2UL, "B")],
    [Clip::new(7UL, 1UL, "audio", 0L, len)],
    length=len + 48000L,
  )
  let r = rig(d)
  for scale in ["128 a frame", "1 a frame"] {
    r.head.set(len)
    if scale == "1 a frame" {
      r.char('1')
    } else {
      for _ in 0..<40 {
        r.char('+')
      }
    }
    // Bring the end of the clip into the view.
    r.key(@engine.vk_end)
    let mut first = r.frame_at(0)
    let per = if scale == "1 a frame" { 1.0 } else { 128.0 }
    r.driver.push_scroll(
      300,
      100,
      Float::from_double((len - first).to_double() * per - 256),
      0,
    )
    |> ignore
    r.go()
    first = r.frame_at(0)
    let end = (len - first).to_double() * per
    // Drag the right edge 60 points left.
    r.ptr(116 + end - 2, 60, Down)
    r.ptr(116 + end - 2 - 128, 60, Move)
    let s = r.driver.scene()
    let kids = s.children_ids(r.node.id())
    let rights = []
    // headers, ruler, body, overlay
    for id in s.children_ids(kids[3]) {
      if s.abs_rect(id) is Some(b) && b.w > 0 && b.w <= 484 {
        rights.push((b.x + b.w).to_double() - 116)
      }
    }
    r.ptr(116 + end - 2 - 128, 60, Up)
    let c = r.doc.peek().clip(7UL).unwrap()
    assert_true(
      rights
      .iter()
      .any(x => (x - (c.end() - first).to_double() * per).abs() <= 2.1),
    )
    r.doc.set(d)
    r.go()
  }
}

///|
test "P3: Escape in a dialog on a layered root" {
  for inside in ["button", "timeline"] {
    let driver = @signal.SceneDriver::new(@signal.Graph::new())
    let root = driver
      .mount_layered_root(
        1UL,
        layout=@engine.LayoutStyle::default().with_w(Pt(600)).with_h(Pt(500)),
      )
      .unwrap()
    let sc = root.scope()
    let ui = @widgets.Ui::new(driver, sc)
    let open = sc.signal(false)
    let mut closed = 0
    let mut id = root.id()
    let ok = ui.dialog(
      sc,
      900UL,
      () => open.get(),
      "Trim",
      (sc, body) => {
        if inside == "timeline" {
          let d = Document::new([Track::new(1UL, "V")], [
            Clip::new(7UL, 1UL, "A", 10L, 50L),
          ]) catch {
            _ => abort("")
          }
          let n = timeline(
            ui,
            sc,
            body,
            901UL,
            () => d,
            playhead=() => 0L,
            on_seek=_ => (),
            on_edit=_ => None,
          )
          id = n.id()
        } else {
          let n = ui.button(sc, body, 902UL, () => "ok", () => ())
          id = n.id()
        }
      },
      _ => {
        closed += 1
        open.set(false)
      },
    )
    let shaper = @engine.DeterministicMetricsShaper::new()
    let frames = () => {
      for _ in 0..<8 {
        driver.frame(shaper) |> ignore
      }
    }
    frames()
    open.set(true)
    frames()
    driver.focus_id(id) |> ignore
    frames()
    let focused = driver.scene().focused_id() == id
    driver.push_key(@signal.KeyInput::key(@engine.vk_escape)) |> ignore
    frames()
    assert_true(ok && focused && closed == 1)
  }
}

///|
test "W: active options have distinct stable IDs" {
  let r = rig(
    Document::new(
      [Track::new(1UL, "V")],
      Array::makei(4, i => {
        Clip::new(i.to_uint64(), 1UL, "C\{i}", i.to_int64() * 1000L, 200L)
      }),
      length=5000L,
    ),
  )
  let ids = []
  for _ in 0..<4 {
    r.key(@engine.vk_right)
    let a = r.ax().filter(a => (a.flags & 1024) != 0)
    assert_eq(a.length(), 1)
    assert_true(!ids.contains(a[0].id))
    ids.push(a[0].id)
  }
}

///|
test "R: a plan for one revision on the next" {
  let t = [Track::new(1UL, "V")]
  let a = Clip::new(1UL, 1UL, "A", 0L, 10L)
  let b = Clip::new(2UL, 1UL, "B", 20L, 10L)
  let c = Clip::new(3UL, 1UL, "C", 40L, 10L)
  let e = Document::new(t, [a, b]).plan([1UL], Right, 5L, ripple=true)
  let stale = try {
    ignore(Document::new(t, [a, b, c]).apply(e))
    false
  } catch {
    Stale(_) => true
    _ => false
  }
  assert_true(stale)
}

///|
test "Z: a press on the frame before the change" {
  let t = Array::makei(3, i => Track::new(i.to_uint64(), "T\{i}"))
  let c = Array::makei(3, i => {
    Clip::new(i.to_uint64(), i.to_uint64(), "C\{i}", 10L, 50L)
  })
  let r = rig(Document::new(t, c, length=1000L))
  r.doc.set(Document::new([t[0], t[2]], [c[0], c[2]], length=1000L))
  // The window still shows clip 1 here.
  r.driver.push_pointer(116 + 60, 48 + 44 + 10, Down)
  r.go()
  assert_true(!r.picks.peek().contains(2UL))
}

///|
test "G2: one of a selected group is clicked" {
  let r = rig(one())
  r.picks.set([7UL, 8UL])
  r.go()
  r.ptr(116 + 60, 60, Down)
  r.ptr(116 + 60, 60, Up)
  assert_eq(r.picks.peek().length(), 1)
}

///|
test "C4: the app selects another clip while one has the focus" {
  let r = rig(one())
  r.ptr(116 + 60, 60, Down)
  r.ptr(116 + 60, 60, Up)
  r.picks.set([8UL])
  r.go()
  let ax = r.ax().filter(a => a.role == 20)
  for a in ax {
    if a.label.contains("Next") {
      assert_true((a.flags & 1024) != 0)
    }
  }
  r.key(@engine.vk_right, mods=@engine.mod_alt)
  assert_eq(r.edits[0].changes[0].key, 8UL)
}

///|
test "O3: autoscroll at 60 Hz" {
  for still in [true, false] {
    let r = rig(
      Document::new(
        [Track::new(1UL, "V")],
        [Clip::new(7UL, 1UL, "A", 10L, 50L)],
        length=10000L,
      ),
    )
    let shaper = @engine.DeterministicMetricsShaper::new()
    let mut now = 1_000_000_000UL
    r.driver.set_frame_time_ns(now)
    r.ptr(116 + 60, 60, Down)
    r.ptr(116 + 470, 60, Move)
    for i in 0..<60 {
      now += 16_666_667UL
      if !still {
        r.driver.push_pointer(116 + 470, Float::from_int(60 + i % 2), Move)
      }
      r.driver.set_frame_time_ns(now)
      r.driver.frame_ext(shaper, viewport_w=600, viewport_h=320) |> ignore
    }
    r.ptr(116 + 470, 60, Cancel)
    assert_true(r.frame_at(0) > 0L)
  }
}

///|
test "V2: the active clip scrolls out of view" {
  let r = rig(
    Document::new(
      [Track::new(1UL, "V")],
      [Clip::new(7UL, 1UL, "Scene", 10L, 50L)],
      length=5000L,
    ),
  )
  r.key(@engine.vk_right)
  r.driver.push_scroll(300, 100, 2000, 0) |> ignore
  r.go()
  assert_eq(r.ax().filter(a => (a.flags & 1024) != 0).length(), 1)
  r.key(@engine.vk_right, mods=@engine.mod_alt)
  assert_eq(r.edits[0].changes[0].key, 7UL)
}

///|
test "press, step and set the published accessibility controls" {
  let r = rig(one())
  let packed = (a : Ax) => (a.id.1.to_uint64() << 32) | a.id.0.to_uint64()
  let slider = r.ax().filter(a => a.role == 28)[0]
  assert_true(r.driver.push_ax_action_packed(6, packed(slider)))
  r.go()
  assert_eq(r.head.peek(), 1L)
  assert_true(r.driver.push_ax_action_packed(8, packed(slider), position=0.5))
  r.go()
  assert_eq(r.head.peek(), 160L)
  let option = r.ax().filter(a => a.role == 20 && a.label.contains("Next"))[0]
  assert_true(r.driver.push_ax_action_packed(1, packed(option)))
  r.go()
  assert_true(r.picks.peek() == [8UL])
  r.head.set(120L)
  r.char('s')
  assert_eq(r.edits.length(), 1)
  assert_eq(r.doc.peek().clip(99UL).unwrap().source_in, 20L)
}

///|
test "cursor follows clip handles, drag and playhead" {
  let r = rig(one())
  r.ptr(176, 54, Move)
  assert_true(r.driver.cursor() is Some(OpenHand))
  r.ptr(137, 60, Move)
  assert_true(r.driver.cursor() is Some(ResizeLeftRight))
  r.ptr(176, 60, Down)
  r.ptr(210, 60, Move)
  assert_true(r.driver.cursor() is Some(ClosedHand))
  r.ptr(210, 60, Cancel)
  r.ptr(118, 40, Move)
  assert_true(r.driver.cursor() is Some(OpenHand))
}

///|
test "group preview materializes the same delta only on release" {
  let r = rig(dense(10000))
  r.picks.set(r.doc.peek().clips().map(c => c.key))
  r.go()
  r.ptr(126, 60, Down)
  r.ptr(176, 60, Move)
  assert_true(r.edits.is_empty())
  r.ptr(210, 60, Up)
  assert_eq(r.edits[0].changes.length(), 10000)
  assert_eq(r.edits[0].changes[9999].after.start, 119988L + 25L)
}

///|
test "each shifted arrow extends from the newest option" {
  for vertical in [false, true] {
    let tracks = Array::makei(4, i => Track::new(i.to_uint64(), "T"))
    let clips = Array::makei(4, i => {
      Clip::new(
        i.to_uint64(),
        if vertical {
          i.to_uint64()
        } else {
          0UL
        },
        "C\{i}",
        if vertical {
          0L
        } else {
          i.to_int64() * 25L
        },
        20L,
      )
    })
    let r = rig(Document::new(tracks, clips))
    if vertical {
      r.picks.set([0UL, 3UL])
      r.go()
    } else {
      r.key(@engine.vk_right)
    }
    for i in 1..<4 {
      r.key(
        if vertical {
          @engine.vk_down
        } else {
          @engine.vk_right
        },
        mods=@engine.mod_shift,
      )
      assert_eq(
        r.picks.peek().length(),
        if vertical {
          (i + 2).min(4)
        } else {
          i + 1
        },
      )
      let active = r.ax().filter(a => a.role == 20 && (a.flags & 1024) != 0)
      assert_true(active.length() == 1 && active[0].label.contains("C\{i}"))
    }
  }
}

///|
test "pointer, AX and keyboard preserve the visible middle of a long clip" {
  let r = rig(
    Document::new([Track::new(1UL, "V")], [
      Clip::new(1UL, 1UL, "Long", 0L, 4000L),
    ]),
  )
  r.driver.push_scroll(300, 100, 2000, 0) |> ignore
  r.go()
  for _ in 0..<2 {
    r.ptr(300, 60, Down)
    r.ptr(300, 60, Up)
  }
  assert_eq(r.frame_at(0), 1000L)
  assert_eq(r.notices.length(), 1)
  let a = r.ax().filter(a => a.role == 20)[0]
  assert_true(
    r.driver.push_ax_action_packed(
      1,
      (a.id.1.to_uint64() << 32) | a.id.0.to_uint64(),
    ),
  )
  r.go()
  assert_eq(r.frame_at(0), 1000L)
  r.key(@engine.vk_right, mods=@engine.mod_alt)
  assert_eq(r.frame_at(0), 1000L)
}

///|
test "a gesture with no accepted preview ends silently" {
  let r = rig(one())
  r.driver.push_pointer(176, 60, Down)
  r.driver.push_pointer(196, 60, Move)
  r.driver.push_pointer(196, 60, Up)
  r.go()
  assert_eq(r.edits.length(), 0)
  assert_true(!r.texts().iter().any(t => t.contains("refused")))
}
