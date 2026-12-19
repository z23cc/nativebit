///|
// Elm: preferences and settings preserve workspace state across scaled viewport changes
test "preferences and settings preserve workspace state across scaled viewport changes" {
  let state = with_files(initial_state(), [("local.log", "local")])
  let state = update(state, preferences(true, 300.0))
  let invalid = update(state, preferences(false, 361.0))
  assert_true(is_dark(invalid))
  assert_eq(sidebar_width(invalid), 300.0F)
  let settings = update(invalid, Navigate(Settings))
  assert_true(settings.page is Settings)
  let replay = rig(initial=settings)
  replay.click(replay.node(Group, "Text size, 14"))
  replay.key(@engine.vk_end)
  replay.key(@engine.vk_right)
  replay.click(replay.node(Group, "Resize sidebar, 300 pt"))
  replay.key(@engine.vk_home)
  assert_eq(replay.s().font, 18.0)
  assert_eq(sidebar_width(replay.s()), 164.0F)
  let st = replay.app.st()
  let changes = []
  st.owner.effect(() => changes.push(st.viewport.get()))
  replay.tick(settle=true)
  let resized = replay.resize(780, 1200, 2.0)
  assert_eq(resized.driver().viewport(), (390.0F, 600.0F))
  let again = resized.resize(780, 1200, 2.0)
  assert_eq(changes, [(1100.0F, 740.0F), (390.0F, 600.0F)])
  again.click(again.node(Switch(true), "Dark mode"))
  again.key(@engine.vk_f2)
  let restored = again.s()
  assert_false(is_dark(restored))
  assert_eq(restored.font, 18.0)
  assert_eq(source(restored, restored.rows[0]), "local")
}

///|
// Elm: Runtime settings and file navigation remain usable after resizing to 390 points
test "Runtime settings and file navigation remain usable after resizing to 390 points" {
  let replay = rig(
    initial=with_files(initial_state(), [
      ("first.log", "one"),
      ("second.log", "two"),
    ]),
  )
  let _ = replay.node(ListBox, "Files")
  replay.click(replay.node(Tab(false), "Settings"))
  let dark = replay.node(Switch(false), "Dark mode")
  let slider = replay.node(Group, "Text size, 14")
  assert_true(slider.rect.x > dark.rect.x)
  replay.click(dark)
  assert_true(is_dark(replay.s()))
  let _ = replay.node(Switch(true), "Dark mode")
  replay.click(slider)
  replay.key(@engine.vk_end)
  assert_eq(replay.s().font, 18.0)
  let _ = replay.node(StaticText, "Text size · 18 pt")

  let replay = replay.resize(780, 1200, 2.0)
  assert_eq(replay.driver().viewport().0, 390.0F)
  assert_false(
    replay.nodes().any(node => node.role == ListBox && node.label == "Files"),
  )
  let dark = replay.node(Switch(true), "Dark mode")
  let slider = replay.node(Group, "Text size, 18")
  assert_true(slider.rect.y > dark.rect.y)
  assert_true(slider.rect.x + slider.rect.w <= 390.0F)

  replay.click(replay.node(Button, "Next file"))
  let _ = replay.node(Tab(true), "File")
  let _ = replay.node(Row, "Selected · second.log · 1 · two")
  assert_true(is_dark(replay.s()))
  assert_eq(replay.s().font, 18.0)
  let replay = replay.resize(1100, 740, 1.0)
  let _ = replay.node(ListBox, "Files")
  let _ = replay.node(Row, "Selected · second.log · 1 · two")
}
