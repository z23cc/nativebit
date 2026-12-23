///|
priv struct RollFx {
  f : Fx
  text : @signal.Signal[String]
  mut now : UInt64
}

///|
fn roll_fx(initial : String, reduced~ : Bool = false) -> RollFx raise {
  let f = fx()
  let ext = @signal.WorkbenchExt::new(f.driver)
  assert_true(ext.install())
  ext.set_reduced_motion(reduced)
  let text = f.scope.signal(initial)
  f.ui.rolling_text(f.scope, f.root, 40UL, () => text.get(), motion=ext)
  |> ignore
  let r = { f, text, now: 1_000_000_000UL, }
  r.frame()
  r
}

///|
fn RollFx::frame(self : RollFx, ms~ : UInt64 = 16UL) -> Unit raise {
  self.now += ms * 1_000_000UL
  self.f.driver.set_frame_time_ns(self.now)
  let out = self.f.driver.begin_frame_ext(
    480.0,
    640.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  if out is Staged(_) {
    self.f.driver.on_submit_result_ext(Accepted)
  } else {
    assert_true(out is Unchanged)
  }
}

///|
/// The characters mounted in each place, left to right.
fn RollFx::mounted(self : RollFx) -> Array[String] {
  let scene = self.f.scene()
  let root = scene.find_unique_by_key(40UL)
  let out : Array[String] = []
  for slot in scene.children_ids(root) {
    let mut s = ""
    for g in scene.children_ids(slot) {
      s = s + scene.text_of(g).unwrap().0
    }
    out.push(s)
  }
  out
}

///|
fn RollFx::sleeps(self : RollFx) -> Bool {
  !self.f.driver.needs_frame() &&
  !self.f.driver.ext_needs_frame() &&
  self.f.driver.work_wait_ms(self.now / 1_000_000UL, -1) < 0
}

///|
test "places are matched from the right and only what changed rolls" {
  let r = roll_fx("99")
  assert_eq(r.mounted(), ["9", "9"])
  assert_true(r.sleeps())
  r.text.set("199")
  r.frame()
  assert_eq(r.mounted(), ["1", "9", "9"])
  r.text.set("205")
  r.frame()
  assert_eq(r.mounted(), ["12", "90", "95"])
  for _ in 0..<80 {
    r.frame()
  }
  assert_eq(r.mounted(), ["2", "0", "5"])
  assert_true(r.sleeps())
}

///|
test "AX reads one text with the final value at once" {
  let r = roll_fx("$1,204")
  r.text.set("$998")
  r.frame()
  let texts = ax_view(r.f.driver.encode_ax_packet_v5(1U).unwrap()).filter(n => {
    n.role == 5U
  })
  assert_eq(texts.map(n => n.label), ["$998"])
}

///|
test "reduced motion shows the new value at once and leaves nothing running" {
  let r = roll_fx("12", reduced=true)
  r.text.set("34")
  r.frame()
  assert_eq(r.mounted(), ["3", "4"])
  assert_eq(r.f.scene().active_spring_count(), 0)
  assert_true(r.sleeps())
}

///|
test "fast changes keep few characters and end in a sleeping window" {
  let r = roll_fx("0")
  for i in 1..<30 {
    r.text.set((i % 10).to_string())
    r.frame()
    assert_true(r.mounted()[0].length() <= 4)
  }
  for _ in 0..<80 {
    r.frame()
  }
  assert_eq(r.mounted(), ["9"])
  assert_true(r.sleeps())
}

///|
test "without motion the text changes in place and a shorter one drops its left places" {
  let f = fx()
  let text = f.scope.signal("-105.50")
  let line = f.ui.surface(f.scope, f.root, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
  })
  let node = f.ui.rolling_text(f.scope, line, 40UL, () => text.get())
  f.frame()
  assert_eq(f.scene().children_ids(node.id()).length(), 7)
  let before = f.key_rect(40UL)
  text.set("7")
  f.frame()
  assert_eq(f.scene().children_ids(node.id()).length(), 1)
  assert_true(f.key_rect(40UL).w < before.w)
  assert_eq(f.key_rect(40UL).h, before.h)
  text.set("")
  f.frame()
  assert_eq(f.scene().children_ids(node.id()).length(), 0)
  assert_eq(f.key_rect(40UL).h, before.h)
  assert_false(f.driver.needs_frame())
}

///|
test "a rolling place never becomes a scroll target" {
  let r = roll_fx("10")
  r.text.set("27")
  let scene = r.f.scene()
  for _ in 0..<5 {
    r.frame()
    for slot in scene.children_ids(scene.find_unique_by_key(40UL)) {
      assert_eq(scene.scroll_limits(slot), (0.0, 0.0))
    }
  }
}
