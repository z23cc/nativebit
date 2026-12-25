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
  ui.video_controls(f.scope, f.root, 77002UL, media, () => wish.get(), w => {
    wish.set(w)
  })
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
  let bar = f.ui.video_controls(
    f.scope,
    f.root,
    77003UL,
    media,
    () => wish.get(),
    w => wish.set(w),
    video=picture,
    motion=f.driver.surface_ext(),
  )
  f.ui.button(f.scope, f.root, 77004UL, () => "Outside", () => ()) |> ignore
  f.frame()
  let opacity = () => f.scene().resolved_paint(bar.id()).unwrap().opacity
  let tick = (ms : UInt64) => {
    f.driver.set_frame_time_ns(ms * 1_000_000UL)
    f.driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
    opacity()
  }
  f.driver.push_pointer(20, 20, Move)
  f.frame()
  assert_eq(tick(2000UL), 1.0F)
  f.driver.push_pointer(40, 20, Move)
  f.frame()
  assert_eq(tick(3000UL), 1.0F)
  assert_eq(tick(4600UL), 0.0F)
  f.click_at(40, 20)
  f.frame()
  assert_eq(opacity(), 1.0F)
  assert_eq(tick(7600UL), 0.0F)
  f.step_key(@engine.vk_right)
  assert_eq(opacity(), 1.0F)
  assert_eq(tick(10600UL), 0.0F)
  f.step_key(@engine.vk_tab)
  assert_true(f.on(@widgets.part_key(77003UL, 0x504C4159UL)))
  assert_eq(opacity(), 1.0F)
  assert_eq(tick(13600UL), 1.0F)
  f.hover_key(@widgets.part_key(77003UL, 0x504C4159UL))
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_tab)
  assert_true(f.on(77004UL))
  assert_eq(tick(16600UL), 1.0F)
  f.driver.surface_ext().set_reduced_motion(true)
  f.driver.push_pointer(20, 20, Move)
  f.frame()
  assert_eq(tick(19600UL), 1.0F)
}

///|
test "narrow video controls keep only visible controls in Tab and AX" {
  let f = fx(w=380)
  let media = @signal.Media::new(f.scope)
  f.ui.video_controls(
    f.scope,
    f.root,
    77UL,
    media,
    () => @signal.MediaWish::new("/clip"),
    _ => (),
    on_fullscreen=() => (),
  )
  |> ignore
  f.ui.button(f.scope, f.root, 78UL, () => "Next", () => ()) |> ignore
  f.frame()
  for salt in [0x504C4159UL, 0x4D555445UL, 0x52415445UL] {
    f.step_key(@engine.vk_tab)
    assert_true(f.on(@widgets.part_key(77UL, salt)))
    assert_true(f.scene().abs_rect(f.focused()).unwrap().w > 0)
  }
  f.step_key(@engine.vk_tab)
  assert_true(f.on(78UL))
  assert_false(
    f.ax().any(n => n.label is ("Full screen" | "Volume" | "0:00 / 0:00")),
  )
}

///|
test "video seek track takes spare width" {
  let f = fx(w=900)
  f.ui.video_controls(
    f.scope,
    f.root,
    77UL,
    @signal.Media::new(f.scope),
    () => @signal.MediaWish::new("/clip"),
    _ => (),
    buffered=() => 1.0,
  )
  |> ignore
  f.frame()
  assert_true(f.key_rect(@widgets.part_key(77UL, 0x5345454BUL)).w > 400)
}

///|
test "played and buffered portions share one slider axis" {
  let f = fx()
  let loaded = f.scope.signal(0.75)
  let slider = f.ui.slider(
    f.scope,
    f.root,
    79UL,
    "Seek",
    () => 0.25,
    _ => (),
    width_pt=216,
    buffered=() => loaded.get(),
  )
  f.frame()
  let sizes = () => {
    f
    .scene()
    .children_ids(slider.id())
    .map(id => f.scene().abs_rect(id).unwrap().w)
  }
  assert_eq(sizes(), [50.0F, 16.0F, 100.0F, 50.0F])
  loaded.set(0.1)
  f.frame()
  assert_eq(sizes(), [50.0F, 16.0F, 0.0F, 150.0F])
}
