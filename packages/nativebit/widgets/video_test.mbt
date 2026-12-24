///|
test "video uses a poster at rest and names a decoder failure" {
  let (f, pixels) = picture_fx()
  let paused = f.scope.signal(true)
  let (box, player) = f.ui.video(
    f.scope,
    f.root,
    { base: Desktop("/"), open: (_, _, _) => None, },
    () => @signal.VideoWish::new("/test.mp4", paused=paused.get()),
    alt="Waves",
    poster=() => Data("waves", widget_png),
    radius=4.0,
    layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(80.0)),
  )
  f.picture_frames()
  assert_eq(f.picture_label(box), "Waves")
  assert_eq(pixels.live_count(), 1)
  paused.set(false)
  f.picture_frames()
  assert_true(player.state().error is Some(MissingDecoder))
  assert_eq(f.picture_label(box), "Waves — Video decoder unavailable")
}
