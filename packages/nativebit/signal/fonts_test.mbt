///|
test "a marked composition holds shared fonts until the next safe boundary" {
  let (d, buf, field, _, _) = two_fields()
  let other = @signal.SceneDriver::new(@signal.Graph::new())
  let shaper = @engine.DeterministicMetricsShaper::new()
  let initial = shaper.current_font_epoch()
  let fonts = @signal.FontHost::new(@engine.FontBook::deterministic(shaper))
  for driver in [d, other] {
    driver.set_surface_host(
      Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new(), fonts~)),
    )
  }
  click_node(d, field)
  let session = d.ime_session()
  assert_true(d.push_ime_marked("中", session~))
  let mut family : @engine.FontFamily = Ui
  other.register_font([@engine.FontFace::installed("Test")], done=r => {
    if r is Ok(f) {
      family = f
    }
  })
  other.publish_fonts()
  assert_eq(family, Ui)
  assert_eq(shaper.current_font_epoch(), initial)
  assert_true(d.push_ime_commit("中", session~))
  other.publish_fonts()
  assert_true(family is App(_))
  assert_eq(buf.text(), "中")
  assert_eq(shaper.current_font_epoch(), initial + 1U)
  for driver in [d, other] {
    driver.set_surface_host(None)
  }
}
