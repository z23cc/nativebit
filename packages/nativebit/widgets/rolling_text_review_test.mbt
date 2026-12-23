///|
priv struct DifferentDigits {
  base : @engine.DeterministicMetricsShaper
}

///|
impl @engine.TextLayoutPort for DifferentDigits with fn font_epoch(self) {
  self.base.current_font_epoch()
}

///|
impl @engine.TextLayoutPort for DifferentDigits with fn shape_paragraph(
  self,
  text,
  size,
  width,
) {
  let p = self.base.shape_paragraph(text, size, width)
  if text == "8" || text == "1" {
    let w : Float = if text == "8" { 12.0 } else { 6.0 }
    {
      ..p,
      width_pt: w,
      lines: p.lines.map(l => { ..l, width_pt: w, ink_right_pt: w, }),
    }
  } else {
    p
  }
}

///|
impl @engine.TextLayoutPort for DifferentDigits with fn release_shape(self, id) {
  self.base.release_shape(id)
}

///|
impl @engine.TextLayoutPort for DifferentDigits with fn caret_x_for_utf16(
  self,
  id,
  i,
  pos,
) {
  self.base.caret_x_for_utf16(id, i, pos)
}

///|
impl @engine.TextLayoutPort for DifferentDigits with fn utf16_for_x(
  self,
  id,
  i,
  x,
) {
  self.base.utf16_for_x(id, i, x)
}

///|
test "a place stays as wide as the glyph that leaves it" {
  let f = fx()
  let shaper : DifferentDigits = {
    base: @engine.DeterministicMetricsShaper::new(),
  }
  let ext = @signal.WorkbenchExt::new(f.driver)
  assert_true(ext.install())
  let text = f.scope.signal("8")
  f.ui.rolling_text(f.scope, f.root, 40UL, () => text.get(), motion=ext)
  |> ignore
  let frame = (ms : UInt64) => {
    f.driver.set_frame_time_ns(ms * 1_000_000UL)
    if f.driver.begin_frame_ext(
        480.0,
        640.0,
        1.0,
        @nb.Color::rgb(0, 0, 0),
        shaper,
      )
      is Staged(_) {
      f.driver.on_submit_result_ext(Accepted)
    }
  }
  frame(1000UL)
  let scene = f.scene()
  let slot = scene.children_ids(scene.find_unique_by_key(40UL))[0]
  assert_eq(scene.abs_rect(slot).unwrap().w, 12.0)
  text.set("1")
  frame(1016UL)
  let outgoing = scene.children_ids(slot)[0]
  let ink = scene.shaped_paragraph(outgoing).unwrap().lines[0].ink_right_pt
  let clip = scene.abs_rect(slot).unwrap().w
  assert_true(clip >= ink, msg="slot clip=\{clip}, outgoing ink=\{ink}")
}

///|
test "a place is what a reader takes for one character" {
  for text in ["e\u{301}👍🏾👩‍💻", "🇩🇪1️⃣ก็"] {
    let r = roll_fx(text, reduced=true)
    assert_eq(r.mounted().join(""), text)
    assert_eq(r.mounted().length(), 3)
  }
}
