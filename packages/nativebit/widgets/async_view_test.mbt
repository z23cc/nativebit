///|
test "context reaches both control flows, a virtual row and both kinds of layer" {
  let f = layered_fx()
  let sc = f.scope.child()
  let key = @signal.ContextKey::new(0)
  f.scope.provide(key, 1)
  sc.provide(key, 2)
  let got : Map[String, Int32] = Map([])
  @signal.show_in(sc, f.root, () => true, s => {
    got["show"] = key.get(s)
    f.ui.new_box(s, 3UL)
  })
  @signal.for_each_in(sc, f.root, () => [4UL], (s, k) => {
    got["each"] = key.get(s)
    f.ui.new_box(s, k)
  })
  let list = @signal.mount_virtual_list(
    sc,
    f.root,
    5UL,
    row_h=20,
    viewport_h=40,
    () => 2,
    (s, _, _) => got["row"] = key.get(s),
  )
  f.driver.track_virtual_list(list)
  let anchor = f.ui.button(sc, f.root, 6UL, () => "Open", () => ())
  let show = sc.signal(true)
  assert_true(
    f.ui.popover(
      sc,
      7UL,
      anchor,
      () => show.get(),
      (s, _) => got["popover"] = key.get(s),
      _ => (),
    ),
  )
  f.frame()
  show.set(false)
  f.frame()
  assert_true(
    f.ui.dialog(
      sc,
      8UL,
      () => true,
      "Test",
      (s, _) => got["dialog"] = key.get(s),
      _ => (),
    ),
  )
  f.frame()
  for name in ["show", "each", "row", "popover", "dialog"] {
    assert_eq(got.get(name), Some(2), msg=name)
  }
}

///|
fn async_status(f : Fx, rev : UInt32) -> (String, Int32) raise {
  f.frame()
  let records = ax_view(
    f.driver.encode_ax_publish_packet_v7(rev).unwrap().bytes,
  )
  f.driver.ax_published()
  guard records.filter(r => r.role == 22U) is [status] else {
    fail("expected one live status")
  }
  (status.label, status.row_count)
}

///|
test "one status per transition and a keyboard and pointer retry" {
  let f = fx()
  let runs : Array[@signal.Load[Int32, Int32]] = []
  let value = f.scope.async_value(run => runs.push(run))
  f.ui.async_view(f.scope, f.root, 2UL, value, (_, _, _) => (), message=n => {
    "Error " + n.to_string()
  })
  |> ignore
  assert_eq(async_status(f, 1U), ("Loading", 1))
  runs[0].progress(0.75)
  assert_eq(async_status(f, 2U), ("Loading", 1))
  runs[0].finish(Err(7))
  assert_eq(async_status(f, 3U), ("Load failed: Error 7", 2))
  let retry = @widgets.part_key(2UL, 0x52545259UL)
  let button = f.ax_by_key(retry)
  assert_eq(button.label, "Retry")
  assert_eq(button.role, 2U)
  assert_true(has(button.flags, ax_press | ax_enabled))
  f.step_key(@engine.vk_tab)
  assert_true(f.on(retry))
  f.step_key(@engine.vk_return)
  assert_eq(async_status(f, 4U), ("Loading", 3))
  assert_eq(runs.length(), 2)
  runs[1].finish(Err(7))
  assert_eq(async_status(f, 5U), ("Load failed: Error 7", 4))
  f.click_key(retry)
  assert_eq(async_status(f, 6U), ("Loading", 5))
  assert_eq(runs.length(), 3)
  runs[2].finish(Ok(9))
  assert_eq(async_status(f, 7U), ("Loaded", 6))
  assert_eq(async_status(f, 8U), ("Loaded", 6))
  // A refresh behind a value on show speaks only when it fails, and when it recovers.
  value.refetch()
  assert_eq(async_status(f, 9U), ("Loaded", 6))
  runs[3].finish(Ok(10))
  assert_eq(async_status(f, 10U), ("Loaded", 6))
  value.refetch()
  f.frame()
  runs[4].finish(Err(7))
  assert_eq(async_status(f, 11U), ("Load failed: Error 7", 7))
  value.refetch()
  f.frame()
  runs[5].finish(Ok(11))
  assert_eq(async_status(f, 12U), ("Loaded", 8))
}

///|
test "reload retains focused draft, scroll offset and the ready builder's scope" {
  let f = fx()
  let runs : Array[@signal.Load[String, String]] = []
  let value = f.scope.async_value(run => runs.push(run))
  let mounted = []
  let loading = []
  let errors = []
  f.ui.async_view(
    f.scope,
    f.root,
    2UL,
    value,
    (sc, box, read) => {
      let buf = @signal.TextBuffer::new(sc)
      let input = f.ui.text_input(sc, box, 3UL, buf, label="Draft")
      let area = f.ui.scroll_area(sc, box, 4UL, height=60)
      f.ui.surface(sc, area.viewport, layout={
        ..@engine.LayoutStyle::default().with_h(Pt(300)),
        flex_shrink: 0.0,
      })
      |> ignore
      mounted.push((input, buf, area.scroll, read))
    },
    loading=(sc, _) => loading.push(sc),
    failed=(_, _, error) => errors.push(error()),
    message=e => e,
  )
  |> ignore
  f.frame()
  assert_eq(loading.length(), 1)
  runs[0].finish(Ok("first"))
  f.frame()
  assert_true(loading[0].is_disposed())
  let (input, draft, scroll, read) = mounted[0]
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(input))
  assert_true(f.driver.push_paste("draft"))
  f.frame()
  scroll.set_offset(0, 80)
  f.frame()
  assert_eq(scroll.offset().1, 80)
  value.refetch()
  f.frame()
  assert_eq(read(), "first")
  runs[1].finish(Err("offline"))
  f.frame()
  assert_eq(errors, ["offline"])
  value.refetch()
  f.frame()
  runs[2].finish(Ok("next"))
  f.frame()
  assert_eq(read(), "next")
  assert_eq(mounted.length(), 1)
  assert_eq(loading.length(), 1)
  assert_true(f.is_focused(input))
  assert_eq(draft.text(), "draft")
  assert_eq(scroll.offset().1, 80)
}

///|
test "reduced motion leaves the default async spinner still" {
  let f = fx()
  let motion = @signal.WorkbenchExt::new(f.driver, host_caps=24U)
  assert_true(motion.install())
  motion.set_reduced_motion(true)
  let value : @signal.AsyncValue[Int32, String] = f.scope.async_value(_ => ())
  f.ui.async_view(
    f.scope,
    f.root,
    2UL,
    value,
    (_, _, _) => (),
    message=e => e,
    motion~,
  )
  |> ignore
  assert_true(skeleton_frame(f, caps=24U).length() > 0)
  assert_false(f.driver.ext_needs_frame())
}
