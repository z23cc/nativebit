///|
test "fit text shrinks in the first frame, stays still, and returns to full size on resize" {
  let f = layered_fx(w=250)
  let msg = f.scope.signal("abcdefghij")
  let make = (box : Bool, scale : Float) => {
    let layout = @engine.LayoutStyle::default().with_w(Pt(72)).with_h(Pt(30))
    let n = f.ui.text(
      f.scope,
      f.root,
      () => msg.get(),
      size=20,
      color=p => p.text_primary,
      wrap=box,
      layout~,
    )
    f.driver.fit_text(n, size=20, min_scale=scale)
    n
  }
  let line = make(false, 0.4)
  let box = make(true, 0.4)
  let high = make(false, 0.9)
  let invalid = make(false, 0.0 / 0.0)
  let s = f.driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let size = (n : @signal.NodeHandle) => {
    s.text_of(n.id()).unwrap().1.font_size_pt
  }
  f.frame_with(shaper)
  assert_true(size(line) >= 8 && size(line) < 20)
  assert_true(s.shaped_of(line.id()).unwrap().width_pt <= 72)
  assert_true(s.shaped_of(box.id()).unwrap().height_pt <= 30)
  assert_eq(size(high), 18)
  assert_eq(size(invalid), 20)
  let runs = s.layout_count()
  f.frame_with(shaper)
  assert_eq(s.layout_count(), runs)
  line.write_layout(@engine.LayoutStyle::default().with_w(Pt(200))) |> ignore
  f.frame_with(shaper)
  assert_eq(size(line), 20)
  msg.set("abc")
  f.frame_with(shaper)
  assert_eq(size(high), 20)
}
