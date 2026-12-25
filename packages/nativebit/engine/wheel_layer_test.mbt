///|
fn layer_wheel(
  ext : Bool,
  modal : Bool,
  sideways : Bool,
  scrolls : Bool,
) -> Wheel raise {
  let a = @engine.FrameArena::new()
  let stack = a.push_box(-1, 10UL, wheel_box(160.0, 160.0), None, -1, -1)
  a.set_layer_stack_root(stack)
  let page = a.push_box(stack, 1UL, wheel_box(160.0, 160.0), None, 7, 1)
  let inner = a.push_box(page, 2UL, wheel_box(140.0, 400.0), None, 7, 2)
  if sideways {
    a.push_box(inner, 3UL, wheel_box(500.0, 400.0), None, -1, -1) |> ignore
  }
  let wrap = a.push_box(stack, 11UL, wheel_box(100.0, 100.0), None, -1, -1)
  a.set_overlay_layer(
    wrap,
    @engine.layer_flag_layer |
    (if modal { @engine.layer_flag_modal } else { 0U }),
    0UL,
    @engine.AnchorSpec::centered(),
  )
  let panel = a.push_box(wrap, 12UL, wheel_box(80.0, 80.0), None, 7, 12)
  if scrolls {
    a.push_box(panel, 13UL, wheel_box(80.0, 240.0), None, -1, -1) |> ignore
  }
  a.set_root(stack)
  publish_wheel(a, ext)
}

///|
fn Wheel::top_at(self : Wheel, x : Float) -> @engine.StableId {
  if self.ext {
    self.scene.hit_test_accepted_ext(x, 80.0)
  } else {
    self.scene.hit_test_accepted(x, 80.0)
  }
}

///|
test "a popup without a scroller blocks the page under it with or without a sideways pane" {
  let got = []
  let expected = []
  for ext in [false, true] {
    for modal in [false, true] {
      for sideways in [false, true] {
        let w = layer_wheel(ext, modal, sideways, false)
        assert_eq(w.top_at(80.0), w.scene.find_by_key(12UL))
        let moved = w.send(0.0, 24.0)
        got.push(
          (
            ext,
            modal,
            sideways,
            moved,
            w.scene.scroll_offset(w.outer).unwrap().1,
          ),
        )
        expected.push((ext, modal, sideways, false, 0.0F))
      }
    }
  }
  assert_eq(got, expected)
}

///|
test "only the transparent part of a nonmodal layer lets the wheel reach the page" {
  for ext in [false, true] {
    let w = layer_wheel(ext, false, true, false)
    assert_eq(w.top_at(120.0), w.scene.find_by_key(11UL))
    assert_true(w.send(0.0, 24.0, x=120.0))
    assert_eq(w.scene.scroll_offset(w.outer), Some((0.0, 24.0)))
  }
}

///|
test "a popup that can scroll receives its own wheel" {
  for ext in [false, true] {
    for modal in [false, true] {
      let w = layer_wheel(ext, modal, true, true)
      assert_true(w.send(0.0, 24.0))
      assert_eq(
        w.scene.scroll_offset(w.scene.find_by_key(12UL)),
        Some((0.0, 24.0)),
      )
      assert_eq(w.scene.scroll_offset(w.outer), Some((0.0, 0.0)))
    }
  }
}

///|
test "a pointer barrier with no action keeps a press from the control under it" {
  let a = @engine.FrameArena::new()
  let stack = a.push_box(-1, 10UL, wheel_box(160.0, 160.0), None, -1, -1)
  a.set_layer_stack_root(stack)
  a.push_box(stack, 1UL, wheel_box(160.0, 160.0), None, 7, 1) |> ignore
  let wrap = a.push_box(stack, 11UL, wheel_box(100.0, 100.0), None, -1, -1)
  a.set_overlay_layer(
    wrap,
    @engine.layer_flag_layer,
    0UL,
    @engine.AnchorSpec::centered(),
  )
  let card = a.push_box(wrap, 12UL, wheel_box(80.0, 80.0), None, -1, -1)
  a.push_box(card, 13UL, wheel_box(80.0, 20.0), None, 7, 13) |> ignore
  a.set_root(stack)
  let scene = publish_wheel(a, true).scene
  let hit = (y : Float) => {
    scene.hit_test_accepted_ext(80.0, y, require_action=true)
  }
  let page = scene.find_by_key(1UL)
  assert_eq(hit(100.0), page)
  assert_true(
    scene.set_control_flags(
      scene.find_by_key(12UL),
      @engine.ctrl_pointer_barrier,
    ),
  )
  scene.encode_ext(
    160.0,
    160.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  |> ignore
  scene.on_submit_result_presented(Accepted, 160.0, 160.0)
  assert_false(hit(100.0).is_present())
  assert_eq(hit(40.0), scene.find_by_key(13UL))
  assert_eq(hit(10.0), page)
}

///|
/// A page that takes hover, focus and the wheel under a barrier that covers it, with the pointer over
/// both.
fn covered_page(ext : Bool) -> (Wheel, @engine.StableId) raise {
  let a = @engine.FrameArena::new()
  let page = a.push_box(
    -1,
    1UL,
    wheel_box(160.0, 160.0),
    None,
    7,
    1,
    control_flags=@engine.ctrl_focusable,
  )
  a.push_box(
    page,
    2UL,
    wheel_box(160.0, 400.0),
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_pointer_barrier,
  )
  |> ignore
  a.set_root(page)
  let w = publish_wheel(a, ext)
  if ext {
    w.scene.apply_pointer_ext(0U, Move, 80.0, 80.0) |> ignore
  } else {
    w.scene.apply_pointer(0U, Move, 80.0, 80.0) |> ignore
  }
  (w, w.inner)
}

///|
test "a pointer barrier keeps the hover when a wheel comes to rest" {
  for ext in [false, true] {
    let (w, barrier) = covered_page(ext)
    let s = w.scene
    assert_eq(s.hovered_id(), barrier)
    assert_true(w.send(0.0, 20.0, precise=false))
    assert_false(s.hovered_id().is_present())
    let mut ms = 1UL
    while s.has_active_scroll_inertia() {
      ms += 16UL
      s.tick_scroll_inertia(ms * 1_000_000UL) |> ignore
    }
    assert_eq(s.hovered_id(), barrier)
  }
}

///|
test "a pointer barrier keeps the hover when a scroll is cancelled" {
  for ext in [false, true] {
    let (w, barrier) = covered_page(ext)
    let s = w.scene
    assert_true(w.send(0.0, 20.0, momentum=Began))
    assert_false(s.hovered_id().is_present())
    // Signal ends a scroll this way when the window loses the focus, whatever draws the window.
    s.apply_scroll(0UL, Cancelled, None, false, 0.0, 0.0, 0.0, 0.0) |> ignore
    assert_eq(s.hovered_id(), barrier)
  }
}

///|
test "a press on a pointer barrier leaves the focus where it is" {
  for ext in [false, true] {
    let (w, _) = covered_page(ext)
    let s = w.scene
    let press = if ext {
      s.apply_pointer_ext(1U, Down, 80.0, 80.0)
    } else {
      s.apply_pointer(1U, Down, 80.0, 80.0)
    }
    assert_true(press is NoOp)
    assert_false(s.focused_id().is_present())
  }
}
