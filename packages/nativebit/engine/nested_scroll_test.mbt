///|
priv struct Wheel {
  scene : @engine.Scene
  ext : Bool
  outer : @engine.StableId
  inner : @engine.StableId
}

///|
fn wheel_box(w : Float, h : Float) -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
    direction: Column,
    overflow: Clip,
    flex_shrink: 0.0,
  }
}

///|
fn publish_wheel(arena : @engine.FrameArena, ext : Bool) -> Wheel raise {
  let scene = @engine.Scene::new()
  let shaper = @engine.DeterministicMetricsShaper::new()
  scene.reconcile_with_springs(arena)
  scene.sync_cold_after_reconcile(arena, @engine.StableId::invalid())
  if scene.has_layer_stack() {
    scene.layout_layer_stack(160.0, 160.0, shaper)
    scene.place_overlay_layers(160.0, 160.0, shaper) |> ignore
  } else {
    scene.layout(160.0, 160.0, shaper)
  }
  let bg = @nb.Color::rgb(0, 0, 0)
  if ext {
    scene.encode_ext(160.0, 160.0, 1.0, bg, @engine.host_cap_all) |> ignore
    scene.on_submit_result_presented(Accepted, 160.0, 160.0)
  } else {
    scene.encode(160.0, 160.0, 1.0, bg) |> ignore
    scene.on_submit_result(Accepted, 160.0, 160.0)
    if scene.has_layer_stack() {
      scene.republish_layer_hits(160.0, 160.0)
    }
  }
  { scene, ext, outer: scene.find_by_key(1UL), inner: scene.find_by_key(2UL), }
}

///|
fn nested_wheel(ext : Bool, vertical~ : Bool = false) -> Wheel raise {
  let a = @engine.FrameArena::new()
  let page = a.push_box(-1, 1UL, wheel_box(160.0, 160.0), None, 7, 1)
  let inner = a.push_box(page, 2UL, wheel_box(100.0, 400.0), None, 7, 2)
  let body = if vertical {
    wheel_box(100.0, 600.0)
  } else {
    wheel_box(500.0, 400.0)
  }
  a.push_box(inner, 3UL, body, None, -1, -1) |> ignore
  a.set_root(page)
  publish_wheel(a, ext)
}

///|
fn Wheel::send(
  self : Wheel,
  dx : Float,
  dy : Float,
  ms~ : UInt64 = 1UL,
  phase~ : @engine.ScrollPhase = None,
  momentum~ : @engine.MomentumPhase = None,
  precise~ : Bool = true,
  x~ : Float = 80.0,
) -> Bool {
  let ns = ms * 1_000_000UL
  if self.ext {
    self.scene.apply_scroll_ext(ns, phase, momentum, precise, x, 80.0, dx, dy)
  } else {
    self.scene.apply_scroll(ns, phase, momentum, precise, x, 80.0, dx, dy)
  }
}

///|
test "wheel uses the larger axis, falls back to the only scroller and never chains at an edge" {
  for ext in [false, true] {
    let w = nested_wheel(ext)
    let s = w.scene
    assert_true(w.send(2.0, 20.0, phase=Began))
    assert_eq(s.scroll_offset(w.outer), Some((0.0, 20.0)))
    assert_eq(s.scroll_offset(w.inner), Some((0.0, 0.0)))
    assert_true(w.send(15.0, 1.0, phase=Changed))
    assert_eq(s.scroll_offset(w.inner), Some((15.0, 0.0)))
    assert_eq(s.scroll_offset(w.outer), Some((0.0, 20.0)))
    assert_eq(s.take_scroll_settled(), [(w.outer, 7, 1, 0.0, 20.0)])
    // At x=140 the pointer is over the page alone.
    assert_true(w.send(25.0, 3.0, x=140.0))
    assert_eq(s.scroll_offset(w.outer), Some((0.0, 23.0)))
    assert_eq(s.scroll_offset(w.inner), Some((15.0, 0.0)))
    let v = nested_wheel(ext, vertical=true)
    assert_true(v.send(0.0, 200.0))
    assert_false(v.send(0.0, 5.0))
    assert_eq(v.scene.scroll_offset(v.inner), Some((0.0, 200.0)))
    assert_eq(v.scene.scroll_offset(v.outer), Some((0.0, 0.0)))
  }
}

///|
fn Wheel::check_settle(self : Wheel, across : Bool) -> Unit raise {
  let (id, slot, other) = if across {
    (self.inner, 2, self.outer)
  } else {
    (self.outer, 1, self.inner)
  }
  let s = self.scene
  let (x, y) = s.scroll_offset(id).unwrap()
  assert_eq(s.scroll_offset(other), Some((0.0, 0.0)))
  assert_eq(s.take_scroll_settled(), [(id, 7, slot, x, y)])
  assert_false(s.tick_scroll_inertia(3_000_000_000UL))
  assert_true(s.take_scroll_settled().is_empty())
}

///|
test "finger lift over an inner scroller defers the one settle until momentum ends" {
  for ext in [false, true] {
    for across in [false, true] {
      let w = nested_wheel(ext)
      let s = w.scene
      let (dx, dy) : (Float, Float) = if across {
        (9.0, 1.0)
      } else {
        (1.0, 9.0)
      }
      assert_true(w.send(dx, dy, phase=Began))
      assert_true(w.send(dx, dy, phase=Changed, ms=10UL))
      assert_false(w.send(0.0, 0.0, phase=Ended, ms=20UL))
      assert_true(s.has_pending_scroll_settle())
      assert_false(s.tick_scroll_inertia(28_000_000UL))
      assert_true(s.take_scroll_settled().is_empty())
      assert_true(w.send(dx, dy, momentum=Began, ms=30UL))
      // Momentum must have cancelled the finger-lift deadline.
      assert_false(s.tick_scroll_inertia(80_000_000UL))
      assert_true(w.send(dx, dy, momentum=Changed, ms=90UL))
      assert_true(s.take_scroll_settled().is_empty())
      assert_false(w.send(0.0, 0.0, momentum=Ended, ms=100UL))
      assert_eq(
        s.scroll_offset(w.inner).unwrap().0,
        if across {
          36.0
        } else {
          0.0
        },
      )
      assert_eq(
        s.scroll_offset(w.outer).unwrap().1,
        if across {
          0.0
        } else {
          36.0
        },
      )
      w.check_settle(across)
    }
  }
}

///|
test "discrete wheel inertia continues on the box that moved and settles once" {
  for ext in [false, true] {
    for across in [false, true] {
      let w = nested_wheel(ext)
      let s = w.scene
      let (dx, dy) : (Float, Float) = if across {
        (12.0, 1.0)
      } else {
        (1.0, 12.0)
      }
      assert_true(w.send(dx, dy, precise=false))
      assert_eq(
        s.scroll_offset(w.inner).unwrap().0,
        if across {
          dx
        } else {
          0.0
        },
      )
      assert_eq(
        s.scroll_offset(w.outer).unwrap().1,
        if across {
          0.0
        } else {
          dy
        },
      )
      assert_true(s.has_active_scroll_inertia())
      for i in 1..<120 {
        assert_true(s.take_scroll_settled().is_empty())
        if !s.tick_scroll_inertia(1_000_000UL + i.to_uint64() * 16_000_000UL) {
          break
        }
      }
      assert_false(s.has_active_scroll_inertia())
      if across {
        assert_true(s.scroll_offset(w.inner).unwrap().0 > dx)
      } else {
        assert_true(s.scroll_offset(w.outer).unwrap().1 > dy)
      }
      w.check_settle(across)
    }
  }
}

///|
fn popup_wheel(ext : Bool, wide_popup : Bool) -> Wheel raise {
  let a = @engine.FrameArena::new()
  let stack = a.push_box(-1, 10UL, wheel_box(160.0, 160.0), None, -1, -1)
  a.set_layer_stack_root(stack)
  let page = a.push_box(stack, 1UL, wheel_box(160.0, 160.0), None, 7, 1)
  let wrap = a.push_box(stack, 11UL, wheel_box(100.0, 100.0), None, -1, -1)
  a.set_overlay_layer(
    wrap,
    @engine.layer_flag_layer,
    0UL,
    @engine.AnchorSpec::centered(),
  )
  let popup = a.push_box(wrap, 2UL, wheel_box(100.0, 100.0), None, 7, 2)
  let wide = wheel_box(400.0, 100.0)
  let tall = wheel_box(100.0, 400.0)
  a.push_box(page, 3UL, if wide_popup { tall } else { wide }, None, -1, -1)
  |> ignore
  a.push_box(popup, 4UL, if wide_popup { wide } else { tall }, None, -1, -1)
  |> ignore
  a.set_root(stack)
  publish_wheel(a, ext)
}

///|
test "a wheel over a popup cannot switch axes by scrolling a sibling behind it" {
  for ext in [false, true] {
    let code = popup_wheel(ext, true)
    assert_true(code.scene.has_layer_stack())
    assert_false(code.send(0.0, 20.0))
    assert_eq(code.scene.scroll_offset(code.outer), Some((0.0, 0.0)))
    assert_true(code.send(12.0, 0.0))
    assert_eq(code.scene.scroll_offset(code.inner), Some((12.0, 0.0)))
    assert_true(code.send(0.0, 20.0, x=10.0))
    assert_eq(code.scene.scroll_offset(code.outer), Some((0.0, 20.0)))
    let list = popup_wheel(ext, false)
    assert_true(list.send(20.0, 3.0))
    assert_eq(list.scene.scroll_offset(list.inner), Some((0.0, 3.0)))
    assert_eq(list.scene.scroll_offset(list.outer), Some((0.0, 0.0)))
    assert_true(list.send(20.0, 0.0, x=10.0))
    assert_eq(list.scene.scroll_offset(list.outer), Some((20.0, 0.0)))
  }
}
