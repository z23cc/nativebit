///|
fn demo_app() -> @testkit.App raise {
  let demo = @image_demo.ImageDemo::load(platform="testkit")
  let host = demo.host()
  assert_eq(host.mount(), 0)
  @testkit.App::from_driver(host.driver())
}

///|
test "the demo shows its captions and images" {
  let app = demo_app()
  let texts = app.texts()
  assert_true(texts.contains("Canvas"))
  assert_true(texts.contains("PNG with alpha"))
  assert_true(texts.contains("Animated GIF"))
  assert_true(app.count(@testkit.Role(Image, "")) >= 7)
  app.close()
}

///|
test "the canvas is there and the window resizes" {
  let app = demo_app()
  assert_true(app.count(@testkit.Text("Canvas")) >= 1)
  let before = app.work()
  app.resize(360.0, 300.0)
  assert_true(app.work().frames > before.frames)
  assert_true(app.texts().contains("Not an image"))
  app.close()
}

///|
test "work counts are stable across reads" {
  let app = demo_app()
  let first = app.work()
  let second = app.work()
  assert_eq(second.diff(first).frames, 0)
  assert_true(first.nodes > 0)
  app.close()
}
