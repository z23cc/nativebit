///|
test "video controls play, mute and rate go through the wish" {
  let f = fx()
  let wish = f.scope.signal(@signal.MediaWish::new("/clip.mp4"))
  let media = @signal.Media::new(f.scope)
  f.ui.video_controls(
    f.scope,
    f.root,
    77001UL,
    media,
    () => wish.get(),
    w => wish.set(w),
    buffered=() => 2.0,
  )
  |> ignore
  f.frame()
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

///|
test "video controls name their buttons from the words of the language" {
  let f = fx()
  let ui = f.ui.with_words(@widgets.words_for_language(() => "zh-Hans"))
  let wish = f.scope.signal(@signal.MediaWish::new("/clip.mp4"))
  let media = @signal.Media::new(f.scope)
  ui.video_controls(
    f.scope,
    f.root,
    77002UL,
    media,
    () => wish.get(),
    w => wish.set(w),
  )
  |> ignore
  assert_eq(
    f.ax_by_key(@widgets.part_key(77002UL, 0x504C4159UL)).label,
    "播放",
  )
  assert_eq(
    f.ax_by_key(@widgets.part_key(77002UL, 0x5345454BUL)).label,
    "定位",
  )
}

///|
test "a hidden video bar is still reached by Tab after three seconds" {
  let f = fx()
  let wish = f.scope.signal(@signal.MediaWish::new("/clip.mp4", paused=false))
  let media = @signal.Media::new(f.scope)
  let picture = f.ui.surface(
    f.scope,
    f.root,
    layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(80.0)),
  )
  f.ui.video_controls(
    f.scope,
    f.root,
    77003UL,
    media,
    () => wish.get(),
    w => wish.set(w),
    video=picture,
  )
  |> ignore
  f.frame()
  // Playing with no interaction: the hide timer runs on the frame clock.
  f.driver.set_frame_time_ns(3_000_000_000UL)
  f.frame()
  f.driver.set_frame_time_ns(6_000_000_000UL)
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(@widgets.part_key(77003UL, 0x504C4159UL)))
}
