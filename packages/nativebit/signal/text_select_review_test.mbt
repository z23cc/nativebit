///|
fn check_inert_region(kind : String) -> Unit raise {
  let (d, root) = watch_fx()
  let (_, other) = watch_fx()
  assert_eq(root.id(), other.id())
  selection_text(root, 2UL, "actual") |> ignore
  selection_text(other, 3UL, "other") |> ignore
  let button = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    4UL,
    layout=field_layout(),
  )
  assert_true(root.append(button))
  assert_true(d.scene().set_control_flags(button.id(), @engine.ctrl_focusable))
  let first = d.text_region(root, color=selection_color)
  let (valid, stale) = match kind {
    "node" => (first, d.text_region(other, color=selection_color))
    "focus" => (first, d.text_region(root, focus=other, color=selection_color))
    _ => (d.text_region(root, color=selection_color), first)
  }
  let copies = []
  d.set_clipboard_writer(
    Some((text, done) => {
      copies.push(text)
      done(Done)
    }),
  )
  watch_frame(d, 1UL)
  valid.select_all()
  let (a, b) = valid.selection().unwrap()
  assert_true(d.focus_id(button.id()))
  stale.take_focus()
  let stole_focus = d.scene().focused_id() != button.id()
  let accepted = stale.select(a, b)
  stale.select_all()
  stale.copy()
  let state = (
    stale.has_selection(),
    stale.selection() is Some(_),
    stale.selected_text(),
  )
  stale.clear()
  assert_eq(
    (stole_focus, accepted, state, copies, valid.selected_text()),
    (false, false, (false, false, ""), [], "actual"),
  )
  assert_eq(d.scene().focused_id(), button.id())
}

///|
test "a foreign node cannot borrow a region by packed id" {
  check_inert_region("node")
}

///|
test "a foreign focus handle rejects the region" {
  check_inert_region("focus")
}

///|
test "registering a second region retires the first handle" {
  check_inert_region("replaced")
}

///|
test "registering a region preserves disabled state and blocks clicks" {
  let (d, root) = watch_fx()
  let box = @signal.NodeHandle::box(root.scope().child(), d.scene(), 123UL)
  assert_true(root.append(box))
  selection_text(box, 2UL, "sample") |> ignore
  let mut clicks = 0
  assert_true(d.on_action(box, () => clicks += 1))
  assert_true(d.scene().set_control_flags(box.id(), @engine.ctrl_disabled))
  let region = d.text_region(box, color=selection_color)
  watch_frame(d, 1UL)
  d.push_pointer(2.0, 5.0, Down)
  d.push_pointer(2.0, 5.0, Up)
  let disabled = (d.scene().control_flags_of(box.id()) & @engine.ctrl_disabled) !=
    0U
  assert_eq((disabled, clicks, region.has_selection()), (true, 0, false))
}

///|
test "registering a region keeps virtual scroll geometry" {
  let (d, root) = watch_fx()
  let list = @signal.mount_virtual_list(
    root.scope(),
    root,
    2UL,
    row_h=20.0,
    viewport_h=40.0,
    () => 100,
    (_, _, _) => (),
    stride=1,
    overscan=0,
  )
  d.track_virtual_list(list)
  let shaper = @engine.DeterministicMetricsShaper::new()
  ignore(d.frame(shaper))
  assert_eq(d.scene().scroll_limits(list.id()), (0.0, 1960.0))
  d.text_region(list.node(), color=selection_color) |> ignore
  ignore(d.frame(shaper))
  let is_virtual = (
      d.scene().control_flags_of(list.id()) & @engine.ctrl_virtual_list
    ) !=
    0U
  assert_eq(
    (is_virtual, d.scene().scroll_limits(list.id())),
    (true, (0.0, 1960.0)),
  )
}

///|
fn selection_loss(reason : String) -> Unit raise {
  let (d, root) = watch_fx()
  let sc = root.scope()
  let value = sc.signal("first")
  let item = selection_text(root, 2UL, "first")
  item.bind_text(() => value.get())
  let field = d
    .mount_text_field(
      sc,
      root,
      3UL,
      @signal.TextBuffer::new(sc),
      layout=field_layout(),
    )
    .unwrap()
  let region = d.text_region(root, color=selection_color)
  watch_frame(d, 1UL)
  region.select_all()
  let seen = Ref(false)
  sc.effect(() => seen.val = region.has_selection())
  sc.graph().flush() |> ignore
  assert_true(seen.val)
  match reason {
    "edit" => value.set("other")
    "remove" => item.scope().dispose()
    _ => assert_true(d.focus_id(field.id()))
  }
  sc.graph().flush() |> ignore
  let immediate = seen.val
  value.set("first")
  region.take_focus()
  sc.graph().flush() |> ignore
  assert_eq((immediate, seen.val, region.selected_text()), (false, false, ""))
}

///|
test "an edit invalidates reactive selection before paint, even if undone" {
  selection_loss("edit")
}

///|
test "removing an endpoint invalidates reactive selection before paint" {
  selection_loss("remove")
}

///|
test "field focus invalidates reactive selection before paint, even if focus returns" {
  selection_loss("focus")
}

///|
test "select rejects a range while a field owns focus" {
  let (d, root) = watch_fx()
  let sc = root.scope()
  selection_text(root, 2UL, "first") |> ignore
  let field = d
    .mount_text_field(
      sc,
      root,
      3UL,
      @signal.TextBuffer::new(sc),
      layout=field_layout(),
    )
    .unwrap()
  let region = d.text_region(root, color=selection_color)
  watch_frame(d, 1UL)
  region.select_all()
  let (a, b) = region.selection().unwrap()
  assert_true(d.focus_id(field.id()))
  assert_false(region.select(a, b))
}

///|
test "shift arrows cross whole graphemes in both directions" {
  let actual = []
  let expected = []
  for cluster in ["e\u{301}", "👩‍💻", "🇺🇸", "👍🏽", "\r\n"] {
    let (d, root) = watch_fx()
    selection_text(root, 2UL, "a" + cluster + "z") |> ignore
    let region = d.text_region(root, color=selection_color)
    watch_frame(d, 1UL)
    region.select_all()
    let a = region.selection().unwrap().0
    let lo = { ..a, offset: 1, }
    let hi = { ..a, offset: 1 + cluster.length(), }
    for
      (start, end, key) in [
        (lo, hi, @engine.vk_right),
        (hi, lo, @engine.vk_left),
      ] {
      assert_true(region.select(start, start))
      d.push_key(@signal.KeyInput::key(key, mods=@engine.mod_shift)) |> ignore
      actual.push(
        (region.selection().unwrap().1.offset, region.selected_text()),
      )
      expected.push((end.offset, cluster))
    }
  }
  assert_eq(actual, expected)
}

///|
test "bottom anchoring tracks a smaller and larger viewport until the user scrolls up" {
  let states = []
  for pinned in [true, false] {
    let f = var_parity_fx(
      make_var_items(0, 100, _ => 60.0),
      initial_est_pt=60.0,
      anchor_mode=BottomAnchor,
      viewport_h=250.0,
    )
    f.list.scroll_to(1.0e12)
    for _ in 0..<4 {
      ignore(var_parity_frame(f))
    }
    assert_true(f.list.pinned_bottom())
    if !pinned {
      f.list.scroll_to(600.0)
      for _ in 0..<4 {
        ignore(var_parity_frame(f))
      }
    }
    for h in [120.0, 300.0] {
      assert_true(f.list.set_viewport_h(h))
      for _ in 0..<4 {
        ignore(var_parity_frame(f))
      }
      states.push((f.list.pinned_bottom(), f.list.scroll_y()))
    }
  }
  assert_eq(states, [
    (true, 5880.0),
    (true, 5700.0),
    (false, 600.0),
    (false, 600.0),
  ])
}

///|
test "word selection crosses a whole grapheme in either direction" {
  for cluster in ["👩‍💻", "🇺🇸", "e\u{301}"] {
    let (d, root) = watch_fx()
    selection_text(root, 2UL, cluster) |> ignore
    let region = d.text_region(root, color=selection_color)
    watch_frame(d, 1UL)
    region.select_all()
    let (a, b) = region.selection().unwrap()
    for (from, to, key) in [(a, b, @engine.vk_right), (b, a, @engine.vk_left)] {
      assert_true(region.select(from, from))
      d.push_key(
        @signal.KeyInput::key(key, mods=@engine.mod_shift | @engine.mod_alt),
      )
      |> ignore
      assert_eq(region.selected_text(), cluster)
      assert_true(region.selection() == Some((from, to)))
    }
  }
}

///|
test "losing an endpoint to hiding, skipping or a nested region updates readers without a frame" {
  for change in ["hide", "skip", "nest"] {
    for endpoint in [false, true] {
      let (d, root) = watch_fx()
      let sc = root.scope()
      let box = @signal.NodeHandle::box(sc.child(), d.scene(), 2UL)
      assert_true(root.append(box))
      selection_text(box, 3UL, "one") |> ignore
      selection_text(root, 4UL, "two") |> ignore
      let region = d.text_region(root, color=selection_color)
      watch_frame(d, 1UL)
      region.select_all()
      let (a, b) = region.selection().unwrap()
      let start = if endpoint { a } else { { ..b, offset: 0, } }
      assert_true(region.select(start, b))
      let seen = Ref(false)
      sc.effect(() => seen.val = region.has_selection())
      sc.graph().flush() |> ignore
      assert_true(seen.val)
      match change {
        "hide" => assert_true(d.set_hidden(box, true))
        "skip" => assert_true(d.skip_selection(box))
        _ => d.text_region(box, color=selection_color) |> ignore
      }
      sc.graph().flush() |> ignore
      assert_eq(seen.val, !endpoint, msg=change)
      assert_eq(
        region.selected_text(),
        if endpoint {
          ""
        } else {
          "two"
        },
        msg=change,
      )
    }
  }
}

///|
test "a pinned list tracks an append and each frame of a resize until the user scrolls up" {
  let f = var_parity_fx(
    make_var_items(0, 100, _ => 60.0),
    initial_est_pt=60.0,
    anchor_mode=BottomAnchor,
    viewport_h=250.0,
  )
  f.list.scroll_to(1.0e12)
  for _ in 0..<4 {
    var_parity_frame(f) |> ignore
  }
  assert_true(f.list.pinned_bottom())
  var_parity_append(f, make_var_items(100, 3, _ => 60.0))
  for i in 0..<10 {
    let height = 150.0 + i.to_double() * 10.0
    assert_true(f.list.set_viewport_h(height))
    var_parity_frame(f) |> ignore
    assert_true(f.list.pinned_bottom())
    assert_eq(f.list.scroll_y(), 6180.0 - height)
  }
  assert_true(f.driver.push_scroll(60.0, 60.0, 0.0, -180.0, phase=Began))
  assert_true(f.list.set_viewport_h(200.0))
  for _ in 0..<4 {
    var_parity_frame(f) |> ignore
  }
  assert_false(f.list.pinned_bottom())
  assert_eq(f.list.scroll_y(), 5760.0)
}

///|
test "select all on a disabled or hidden region stays empty when a field loses focus" {
  let states = []
  for hidden in [false, true] {
    let (d, root) = watch_fx()
    let sc = root.scope()
    let box = @signal.NodeHandle::box(sc.child(), d.scene(), 2UL)
    assert_true(root.append(box))
    selection_text(box, 3UL, "inside") |> ignore
    let region = d.text_region(box, color=selection_color)
    let field = d
      .mount_text_field(
        sc,
        root,
        4UL,
        @signal.TextBuffer::new(sc),
        layout=field_layout(),
      )
      .unwrap()
    let other = @signal.NodeHandle::box(
      sc.child(),
      d.scene(),
      5UL,
      layout=field_layout(),
    )
    assert_true(root.append(other))
    assert_true(d.scene().set_control_flags(other.id(), @engine.ctrl_focusable))
    watch_frame(d, 1UL)
    assert_true(d.focus_id(field.id()))
    if hidden {
      assert_true(d.set_hidden(box, true))
    } else {
      assert_true(
        d
        .scene()
        .set_control_flags(
          box.id(),
          @engine.ctrl_focusable | @engine.ctrl_disabled,
        ),
      )
    }
    region.select_all()
    assert_eq(d.scene().focused_id(), field.id())
    assert_true(region.selection() is None)
    assert_false(region.has_selection())
    assert_true(d.focus_id(other.id()))
    states.push(
      (
        region.selection() is None,
        region.has_selection(),
        region.selected_text(),
      ),
    )
  }
  assert_eq(states, [(true, false, ""), (true, false, "")])
}
