///|
test "media time, fraction and rate helpers are exact and hostile-safe" {
  assert_eq(@widgets.format_media_time(0.0), "0:00")
  assert_eq(@widgets.format_media_time(65.9), "1:05")
  assert_eq(@widgets.format_media_time(3661.0), "1:01:01")
  assert_eq(@widgets.format_media_time(-3.0), "0:00")
  assert_eq(@widgets.format_media_time((0.0/0.0)), "0:00")
  assert_eq(@widgets.format_media_time((1.0/0.0)), "0:00")
  assert_eq(@widgets.media_fraction(30.0, 60.0), 0.5)
  assert_eq(@widgets.media_fraction(90.0, 60.0), 1.0)
  assert_eq(@widgets.media_fraction(10.0, 0.0), 0.0)
  assert_eq(@widgets.media_fraction((0.0/0.0), 60.0), 0.0)
  assert_eq(@widgets.next_media_rate(1.0), 1.25)
  assert_eq(@widgets.next_media_rate(2.0), 0.5)
  assert_eq(@widgets.next_media_rate((0.0/0.0)), 1.0)
  assert_true(@widgets.video_controls_shown(false, false, false, false, 99999))
  assert_true(@widgets.video_controls_shown(true, true, false, false, 99999))
  assert_true(@widgets.video_controls_shown(true, false, true, false, 99999))
  assert_true(@widgets.video_controls_shown(true, false, false, true, 99999))
  assert_true(!@widgets.video_controls_shown(true, false, false, false, 2500))
}

///|
test "video controls play, mute and rate go through the wish" {
  let f = fx()
  let wish = f.scope.signal(@signal.MediaWish::new("/clip.mp4"))
  let media = @signal.Media::new(f.scope)
  let bar = f.ui.video_controls(
    f.scope,
    f.root,
    77001UL,
    media,
    () => wish.get(),
    w => wish.set(w),
    buffered=() => 2.0,
  )
  f.frame()
  ignore(bar)
  f.click_key(@widgets.part_key(77001UL, 0x504C4159UL))
  f.frame()
  assert_eq(wish.get().paused, false)
  f.click_key(@widgets.part_key(77001UL, 0x4D555445UL))
  f.frame()
  assert_eq(wish.get().muted, true)
  f.click_key(@widgets.part_key(77001UL, 0x52415445UL))
  f.frame()
  assert_eq(wish.get().rate, 1.25)
}
