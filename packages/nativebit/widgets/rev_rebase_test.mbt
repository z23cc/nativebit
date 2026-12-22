///|
/// B02: with a Select open in main and a modal on top, clicking the modal's OK runs it every time
/// instead of the background Select's outside press taking it.
test "rev-rebase B02: an open Select behind a modal does not swallow its click" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(480.0)).with_h(Pt(640.0)),
    )
    .unwrap()
  let scope = root.scope()
  let f : Fx = { driver, ui: @widgets.Ui::new(driver, scope), scope, root, }
  let model = scope.signal(@widgets.SelectModel::closed())
  let trigger = make_select(f, scope.signal(31UL), model)
  let open = scope.signal(false)
  let mut count = 0
  let ok : Ref[@signal.NodeHandle?] = Ref(None)
  assert_true(
    driver.show_layer(
      scope,
      () => open.get(),
      @signal.LayerSpec::new(990UL, modal=true, autofocus=true),
      (sc, p) => {
        ok.val = Some(f.ui.button(sc, p, 991UL, () => "OK", () => count += 1))
      },
    ),
  )
  f.frame()
  f.click(trigger)
  f.frame()
  assert_true(model.peek().open)
  driver.invoke_app(() => open.set(true))
  f.frame()
  let btn = ok.val.unwrap()
  assert_true(f.is_focused(btn))
  f.click(btn)
  assert_eq(count, 1)
  f.click(btn)
  assert_eq(count, 2)
}

///|
/// B06: setting the cursor to the row it already names, after the list was scrolled away from
/// it, reveals the row again.
test "rev-rebase B06: same-row cursor write after scrolling away reveals again" {
  let f = fx()
  let (list, _, _) = make_list(f, total=500)
  for _ in 0..<3 {
    f.frame()
  }
  let r = f.scene().abs_rect(list.id()).unwrap()
  f.driver.push_scroll(r.x + 5.0, r.y + 6.0, 0.0, 1200.0) |> ignore
  for _ in 0..<3 {
    f.frame()
  }
  assert_true(list.row_id(0) is None)
  assert_eq(f.driver.list_cursor(list), 0)
  assert_false(f.driver.needs_frame())
  f.driver.set_list_cursor(list, 0)
  assert_true(f.driver.needs_frame())
  f.frame()
  assert_true(list.row_id(0) is Some(_))
}
