///|
/// D1b3 review R6, rule D: an active index past a menu that shrank means its last row, for the
/// highlight, the steps and Return alike, as Elm's `menu_view`.
test "R6 a menu that shrank under its active row steps and activates from its last row" {
  let m = nested_menu()
  m.f.step_key(@engine.vk_end)
  let rows = nested_items(100UL)
  m.rows.set([rows[0], rows[4]])
  m.f.frame()
  assert_eq(m.model.peek().levels[0].active, 4)
  m.f.step_key(@engine.vk_return)
  assert_eq(m.picked, [12U])
  let m = nested_menu()
  m.f.step_key(@engine.vk_end)
  m.rows.set([rows[0], rows[4]])
  m.f.frame()
  m.f.step_key(@engine.vk_up)
  assert_eq(m.model.peek().levels[0].active, 0)
  m.f.step_key(@engine.vk_return)
  assert_eq(m.picked, [10U])
}

///|
/// D1b3 review R7: PageUp and PageDown move by the rows the panel shows, in a submenu too.
test "R7 PageDown and PageUp move a menu level by a page and skip rows that cannot be active" {
  let m = nested_menu()
  m.f.step_key(@engine.vk_page_down)
  assert_eq(m.model.peek().levels[0].active, 4)
  m.f.step_key(@engine.vk_page_up)
  assert_eq(m.model.peek().levels[0].active, 0)
  m.f.step_key(@engine.vk_down)
  m.f.step_key(@engine.vk_right)
  assert_eq(m.model.peek().levels.length(), 2)
  assert_eq(m.model.peek().levels[1].active, 1)
  // The last row is disabled: the page lands on the nearest row that can be active.
  m.f.step_key(@engine.vk_page_down)
  assert_eq(m.model.peek().levels[1].active, 2)
  m.f.step_key(@engine.vk_page_up)
  assert_eq(m.model.peek().levels[1].active, 1)
  m.f.step_key(@engine.vk_return)
  assert_eq(m.picked, [20U])
}

///|
/// D1b3 review R1 (rule F): the Cancel a right press sends a drag runs app code first; a handler
/// whose node that code disposed, or whose registration it replaced, does not run.
test "R1 a context handler whose node or registration the drag's Cancel took away does not run" {
  for replace in [false, true] {
    let f = layered_fx()
    let sc = f.scope.child()
    let b = f.ui.button(sc, f.root, 10UL, () => "Drag", () => ())
    let events : Array[String] = []
    assert_true(
      f.driver.on_drag(b, ev => {
        match ev.phase {
          Down => events.push("down")
          Cancel => {
            events.push("cancel")
            if replace {
              f.driver.on_context_menu(b, (_, _) => events.push("new"))
              |> ignore
            } else {
              sc.dispose()
            }
          }
          _ => ()
        }
      }),
    )
    assert_true(f.driver.on_context_menu(b, (_, _) => events.push("old")))
    f.frame()
    let r = f.key_rect(10UL)
    f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down)
    assert_true(f.driver.dragging())
    f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down, button=Secondary)
    f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Up)
    f.frame()
    assert_eq(events, ["down", "cancel"])
    assert_false(f.driver.dragging())
  }
}

///|
/// D1b3 review R10 (rule A): a right press routes by what the node is after the pending writes
/// land, on a plain root as on a layered one.
test "R10 a node disabled by a pending write takes no right press on either root" {
  for layered in [false, true] {
    let f = if layered { layered_fx() } else { fx() }
    let enabled = f.scope.signal(true)
    let n = @signal.NodeHandle::box(
      f.scope,
      f.scene(),
      50UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(40.0)),
    )
    assert_true(f.root.append(n))
    n.bind_control_flags(() => {
      if enabled.get() {
        0U
      } else {
        @engine.ctrl_disabled
      }
    })
    let calls = Ref(0)
    assert_true(f.driver.on_context_menu(n, (_, _) => calls.val += 1))
    f.frame()
    enabled.set(false)
    f.driver.push_pointer(20.0, 20.0, Down, button=Secondary)
    assert_eq(calls.val, 0)
    enabled.set(true)
    f.driver.push_pointer(20.0, 20.0, Down, button=Secondary)
    assert_eq(calls.val, 1)
  }
}

///|
/// D1b3 review R2: `cancel_pointer_capture` while a frame is pending does, once delivered, what
/// it does at once: hover and the tooltip it showed are gone.
test "R2 a queued pointer capture cancel clears hover and the tooltip like a direct one" {
  for queued in [false, true] {
    let f = layered_fx()
    let b = f.ui.button(f.scope, f.root, 10UL, () => "Hover", () => ())
    f.ui.tooltip(f.scope, 20UL, b, () => "Info")
    f.frame()
    let r = f.key_rect(10UL)
    f.driver.push_pointer(r.x + 6.0, r.y + 6.0, Move)
    assert_true(f.scene().hovered_id().is_present())
    assert_true(f.ax().any(n => n.role == 21U))
    if queued {
      assert_true(
        f.driver.begin_frame(
          481.0,
          640.0,
          1.0,
          @nb.Color::rgb(1, 1, 1),
          @engine.DeterministicMetricsShaper::new(),
        )
        is Staged(_),
      )
      f.driver.on_submit_result(Retry)
    }
    f.driver.cancel_pointer_capture() |> ignore
    if queued {
      f.driver.on_submit_result(Accepted)
    }
    assert_eq(f.driver.pending_input(), 0)
    assert_false(f.scene().hovered_id().is_present())
    assert_false(f.ax().any(n => n.role == 21U))
  }
}
