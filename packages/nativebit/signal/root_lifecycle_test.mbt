///|
/// A layer over nothing in particular. `build` counts how often it opens.
fn plain_layer(
  d : @signal.SceneDriver,
  owner : @signal.Scope,
  key : UInt64,
  anchor_key~ : UInt64 = 0UL,
  on_dismiss? : (@signal.DismissReason) -> Unit,
) -> Bool {
  let open = owner.signal(true)
  d.show_layer(
    owner,
    () => open.get(),
    @signal.LayerSpec::new(key, anchor_key~),
    (s, mount) => lbtn(d, s, mount, key + 1UL, 1) |> ignore,
    on_dismiss=reason => if on_dismiss is Some(f) { f(reason) },
  )
}

///|
fn same_root(d : @signal.SceneDriver, node : @signal.NodeHandle?) -> Bool {
  match (d.root(), node) {
    (Some(a), Some(b)) => physical_equal(a, b)
    (None, None) => true
    _ => false
  }
}

///|
test "a sibling below a disposing ancestor cannot own a new window" {
  let (d, main) = layered()
  let parent = d.root_scope().child()
  let sibling = parent.child()
  let last = parent.child()
  let mut accepted = false
  last.on_cleanup(() => accepted = d.mount_root_in(sibling, 3UL) is Some(_))
  parent.dispose()
  assert_eq((accepted, main.is_alive()), (false, true))
  assert_true(same_root(d, Some(main)))
}

///|
test "a scope that goes with the outgoing root cannot own the next one" {
  // Under the live root: a bound scope, one inside it, a declaration's layer and the root itself.
  let (d, main) = layered()
  let layer : Ref[@signal.Scope?] = Ref(None)
  assert_true(
    d.show_layer(d.root_scope(), () => true, @signal.LayerSpec::new(20UL), (
      s,
      _,
    ) => layer.val = Some(s)),
  )
  assert_true(lframe(d) is Staged(_))
  let bound = d.layer_scope(d.root_scope()).unwrap()
  for owner in [bound, bound.child(), main.scope(), layer.val.unwrap()] {
    assert_true(d.mount_root_in(owner, 2UL) is None)
    assert_true(main.is_alive() && same_root(d, Some(main)))
    assert_false(owner.is_disposed())
  }
  // While the root goes: one that is still waiting for its own disposal.
  let next = d.layer_scope(d.root_scope()).unwrap()
  let inside = next.child()
  let mut tried = []
  bound.on_cleanup(() => {
    tried = [
      next.is_disposed(),
      d.mount_root_in(next, 3UL) is Some(_),
      d.mount_root_in(inside, 3UL) is Some(_),
      d.layer_scope(next) is Some(_),
      d.root() is Some(_),
    ]
  })
  let owner = d.root_scope().child()
  let replacement = d.mount_root_in(owner, 2UL)
  assert_eq(tried, [false, false, false, false, false])
  assert_true(replacement is Some(_) && same_root(d, replacement))
}

///|
test "a refused owner leaves the root, its focus and its published actions alone" {
  let (d, main) = layered()
  let button = lbtn(d, d.root_scope(), main, 0x10UL, 10)
  assert_true(lframe(d) is Staged(_))
  lclick(d, button)
  assert_eq(invoked(d), [10])
  lframe(d) |> ignore
  let gone = d.root_scope().child()
  gone.dispose()
  let other = @signal.SceneDriver::new(@signal.Graph::new())
  for owner in [gone, main.scope().child(), other.root_scope()] {
    assert_true(d.mount_root_in(owner, 1UL) is None)
    assert_eq(d.scene().focused_id(), button.id())
    assert_false(d.needs_frame())
    lclick(d, button)
    assert_eq(invoked(d), [10])
  }
}

///|
test "mounting a hundred and one times holds on to one root" {
  for owned in [false, true] {
    let d = @signal.SceneDriver::new(@signal.Graph::new())
    let owner = d.root_scope().child()
    let mut first = (0, 0, 0)
    for i in 0..<101 {
      let main = if owned {
        d.mount_root_in(owner, 11UL).unwrap()
      } else {
        d.mount_root(11UL).unwrap()
      }
      assert_true(same_root(d, Some(main)))
      assert_true(plain_layer(d, main.scope(), 20UL))
      assert_true(lframe(d) is Staged(_))
      let now = (
        d.graph().live_scopes(),
        d.root_scope().cleanup_count(),
        d.scene().live_node_count(),
      )
      if i == 0 {
        first = now
      }
      assert_eq(now, first)
    }
    d.root_scope().dispose()
    assert_true(d.root() is None)
    assert_eq(d.graph().live_scopes(), 0)
    assert_eq(d.scene().live_node_count(), 0)
  }
}

///|
test "disposing the root, its owner or the driver unmounts it once" {
  for way in 0..<3 {
    let d = @signal.SceneDriver::new(@signal.Graph::new())
    let owner = d.root_scope().child()
    let main = d.mount_root_in(owner, 1UL).unwrap()
    let mut gone = 0
    d.layer_scope(d.root_scope()).unwrap().on_cleanup(() => gone += 1)
    assert_true(plain_layer(d, main.scope(), 20UL))
    assert_true(lframe(d) is Staged(_))
    match way {
      0 => main.scope().dispose()
      1 => owner.dispose()
      _ => d.root_scope().dispose()
    }
    assert_eq(gone, 1)
    assert_true(d.root() is None)
    assert_false(main.is_alive())
    assert_true(lframe(d) is NoRoot)
    assert_true(d.layer_scope(d.root_scope()) is None)
    assert_eq(d.scene().live_node_count(), 0)
    if way < 2 {
      let again = d.mount_root(1UL)
      assert_true(again is Some(_) && same_root(d, again))
      assert_true(plain_layer(d, again.unwrap().scope(), 20UL))
      assert_true(lframe(d) is Staged(_))
      assert_true(d.scene().find_by_key(21UL).is_present())
    }
  }
}

///|
test "a root mounted while another goes keeps the window" {
  for fate in 0..<3 {
    let (d, _) = layered()
    let bound = d.layer_scope(d.root_scope()).unwrap()
    let other = d.root_scope().child()
    let owner = d.root_scope().child()
    let mut nested : @signal.NodeHandle? = None
    bound.on_cleanup(() => {
      match fate {
        // Refused: the outer mount still has the window.
        0 => nested = d.mount_root_in(bound, 2UL)
        _ => {
          nested = d.mount_root_in(other, 2UL)
          // Gone again before the outer mount returns, which does not bring it the window back.
          if fate == 2 {
            other.dispose()
          }
        }
      }
    })
    let outer = d.mount_root_in(owner, 3UL)
    assert_eq(nested is Some(_), fate != 0)
    assert_eq(outer is Some(_), fate == 0)
    assert_true(
      same_root(
        d,
        if fate == 0 {
          outer
        } else if fate == 1 {
          nested
        } else {
          None
        },
      ),
    )
    assert_eq(owner.child_count(), if fate == 0 { 1 } else { 0 })
    assert_eq(d.scene().live_node_count(), if fate == 2 { 0 } else { 2 })
    if fate != 2 {
      assert_true(plain_layer(d, d.root_scope(), 20UL))
      assert_true(lframe(d) is Staged(_))
      assert_true(d.scene().find_by_key(21UL).is_present())
    }
  }
}

///|
test "an owner that goes with the old root gets no root" {
  let (d, main) = layered()
  let owner = d.root_scope().child()
  main.scope().on_cleanup(() => owner.dispose())
  assert_true(d.mount_root_in(owner, 2UL) is None)
  assert_true(d.root() is None)
  assert_eq(d.scene().live_node_count(), 0)
}

///|
test "a build that mounts another root hands it the frame" {
  let (d, main) = layered()
  let old = d.root_scope().child()
  let next : Ref[@signal.NodeHandle?] = Ref(None)
  let open = old.signal(false)
  let log = []
  assert_true(
    d.show_layer(old, () => open.get(), @signal.LayerSpec::new(20UL), (_, _) => {
      next.val = d.mount_root(2UL)
      if next.val is Some(root) {
        plain_layer(d, root.scope(), 40UL) |> ignore
      }
    }),
  )
  assert_true(
    d.show_layer(old, () => open.get(), @signal.LayerSpec::new(30UL), (_, _) => {
      log.push("old")
    }),
  )
  assert_true(lframe(d) is Staged(_))
  open.set(true)
  assert_true(lframe(d) is Staged(Accepted))
  assert_false(main.is_alive())
  assert_true(next.val is Some(_) && same_root(d, next.val))
  assert_eq(log, [])
  assert_true(d.scene().abs_rect(d.scene().find_by_key(41UL)) is Some(_))
}

///|
test "an AnchorLost callback may change the root, and the new one hears of its own once" {
  let (d, main) = layered()
  let anchor_scope = d.root_scope().child()
  lbtn(d, anchor_scope, main, 0x30UL, 1) |> ignore
  let old = []
  let new = []
  for key in [0xA00UL, 0xA10UL] {
    assert_true(
      plain_layer(d, d.root_scope().child(), key, anchor_key=0x30UL, on_dismiss=_ => {
        old.push(key)
        guard d.mount_root(2UL) is Some(root) else { return }
        plain_layer(d, root.scope(), 0xB00UL, anchor_key=0x31UL, on_dismiss=reason => {
          new.push(reason)
        })
        |> ignore
      }),
    )
  }
  assert_true(lframe(d) is Staged(_))
  anchor_scope.dispose()
  assert_true(lframe(d) is Staged(_))
  assert_eq(old, [0xA00UL])
  assert_eq(new, [AnchorLost])
  assert_false(main.is_alive())
  for _ in 0..<3 {
    d.scene().mark_dirty(@engine.dirty_layout)
    lframe(d) |> ignore
  }
  assert_eq(new, [AnchorLost])
  assert_false(d.scene().find_by_key(0xA00UL).is_present())
}

///|
test "an unmounted driver takes input without a root to give it to" {
  let (d, main) = layered()
  let button = lbtn(d, main.scope(), main, 0x10UL, 10)
  assert_true(lframe(d) is Staged(_))
  main.scope().dispose()
  assert_false(button.is_alive())
  lclick_at(d, 5.0, 5.0)
  assert_eq(d.push_key(esc()), Unhandled)
  d.push_scroll(5.0, 5.0, 0.0, 10.0) |> ignore
  assert_eq(invoked(d), [])
  assert_false(d.needs_frame())
}

///|
/// A root in `owner` whose fading canvas is all that is left of its scope.
fn fading_canvas(
  d : @signal.SceneDriver,
  ext : @signal.WorkbenchExt,
  main : @signal.NodeHandle,
  now : Ref[UInt64],
) -> (@engine.MockPixelPort, @signal.Scope) raise {
  let pixels = @engine.MockPixelPort::new()
  d.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let leaf = main.scope().child()
  let make = (scope : @signal.Scope, key : UInt64) => {
    let row = @signal.NodeHandle::box(
      scope,
      d.scene(),
      key,
      layout=@engine.LayoutStyle::default().with_w(Pt(60.0)).with_h(Pt(24.0)),
      paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(50, 60, 70), },
    )
    row.bind_control_flags(() => @engine.ctrl_focusable)
    assert_true(ext.exit(row, Timed(100, Linear)))
    assert_true(main.append(row))
    row
  }
  d.bind_canvas(make(leaf, 84UL), size => size.buffer())
  let stays = main.scope().child()
  make(stays, 85UL) |> ignore
  fade_frame(d, now)
  assert_eq(pixels.live_count(), 1)
  leaf.dispose()
  fade_frame(d, now)
  assert_eq(pixels.live_count(), 1)
  (pixels, stays)
}

///|
fn fade_frame(d : @signal.SceneDriver, now : Ref[UInt64]) -> Unit raise {
  now.val += 16_000_000UL
  d.set_frame_time_ns(now.val)
  assert_true(
    d.frame_ext(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=400.0,
      viewport_h=300.0,
    )
    is Staged(Accepted),
  )
}

///|
test "a root gives the pictures of its fades back as it goes, and starts none" {
  for way in 0..<4 {
    let d = @signal.SceneDriver::new(@signal.Graph::new())
    let ext = @signal.WorkbenchExt::new(d)
    assert_true(ext.install())
    let owner = d.root_scope().child()
    let main = d.mount_root_in(owner, 80UL).unwrap()
    let (pixels, stays) = fading_canvas(d, ext, main, Ref(1_000_000_000UL))
    let mut held = -1
    // By the first cleanup of the root the canvas is back.
    stays.on_cleanup(() => held = pixels.live_count())
    match way {
      0 => owner.dispose()
      1 => main.scope().dispose()
      2 => d.mount_root(81UL).unwrap() |> ignore
      _ => d.root_scope().dispose()
    }
    assert_eq(held, 0)
    assert_eq(pixels.live_count(), 0)
    assert_eq(d.scene().live_node_count(), if way == 2 { 2 } else { 0 })
    assert_false(main.is_alive())
  }
}

///|
/// A root whose layer loses its anchor and answers that with the next such root.
fn anchorless_root(
  d : @signal.SceneDriver,
  key : UInt64,
  lost : Array[UInt64],
) -> Unit {
  guard d.mount_root(key) is Some(root) else { return }
  plain_layer(d, root.scope(), 0xB00UL, anchor_key=0x31UL, on_dismiss=_ => {
    lost.push(key)
    anchorless_root(d, key + 1UL, lost)
  })
  |> ignore
}

///|
test "roots that change in AnchorLost share one budget of eight a frame" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let lost = []
  anchorless_root(d, 1UL, lost)
  assert_true(lframe(d) is Staged(Accepted))
  assert_eq(lost, [1UL, 2UL, 3UL, 4UL, 5UL, 6UL, 7UL, 8UL])
  // The ninth is told by the next frame, once.
  assert_true(d.needs_frame())
  assert_true(lframe(d) is Staged(Accepted))
  assert_eq(lost[8], 9UL)
  for i, key in lost {
    assert_eq(key, i.to_uint64() + 1UL)
  }
}

///|
test "a layer that opens for the size of a node is in the frame that shows the size" {
  let (d, main) = layered()
  let s = d.root_scope()
  let node = @signal.NodeHandle::box(s, d.scene(), 0x40UL)
  main.append(node) |> ignore
  let width = s.signal((50.0 : Float))
  node.bind_layout(() => {
    @engine.LayoutStyle::default().with_w(Pt(width.get())).with_h(Pt(20.0))
  })
  let size = d.watch_layout(node)
  assert_true(
    d.show_layer(s, () => size().w > 60.0, @signal.LayerSpec::new(0xA00UL), (
      s,
      mount,
    ) => lbtn(d, s, mount, 0xA01UL, 1) |> ignore),
  )
  for w in ([50.0, 90.0, 50.0] : Array[Float]) {
    width.set(w)
    assert_true(lframe(d) is Staged(Accepted))
    assert_eq(d.scene().find_by_key(0xA01UL).is_present(), w > 60.0)
    assert_false(d.needs_frame())
  }
}

///|
test "what handlers of a layout change over and over is laid out in one frame, up to a bound" {
  for changes in [6, 1000] {
    let (d, main) = layered()
    let s = d.root_scope()
    let node = @signal.NodeHandle::box(s, d.scene(), 0x40UL)
    main.append(node) |> ignore
    let mut left = 0
    assert_true(
      d.on_layout(node, _ => {
        guard left > 0 else { return false }
        left -= 1
        d
        .scene()
        .set_layout(
          node.id(),
          @engine.LayoutStyle::default()
          .with_w(Pt(Float::from_int(10 + left)))
          .with_h(Pt(20.0)),
        )
        |> ignore
        true
      }),
    )
    assert_true(lframe(d) is Staged(Accepted))
    left = changes
    d
    .scene()
    .set_layout(
      node.id(),
      @engine.LayoutStyle::default().with_w(Pt(5.0)).with_h(Pt(20.0)),
    )
    |> ignore
    assert_true(lframe(d) is Staged(Accepted))
    if changes == 6 {
      assert_eq(d.scene().abs_rect(node.id()).unwrap().w, 10.0)
      assert_false(d.needs_frame())
    } else {
      assert_true(left > 900)
      assert_true(d.needs_frame())
    }
  }
}

///|
test "an effect that changes nothing on screen asks for no packet" {
  let (d, _) = layered()
  let n = d.root_scope().signal(0)
  let mut runs = 0
  d
  .root_scope()
  .effect(() => {
    n.get() |> ignore
    runs += 1
  })
  assert_true(lframe(d) is Staged(Accepted))
  runs = 0
  n.set(1)
  assert_true(lframe(d) is Unchanged)
  assert_eq((runs, d.effect_runs_in_frame()), (1, 1))
}

///|
test "what an AnchorLost callback resizes is followed in the frame that shows it" {
  let (d, main) = layered()
  let s = d.root_scope()
  let box = (key : UInt64) => {
    let n = @signal.NodeHandle::box(
      s,
      d.scene(),
      key,
      layout=@engine.LayoutStyle::default().with_w(Pt(50.0)).with_h(Pt(20.0)),
    )
    main.append(n) |> ignore
    n
  }
  let lead = box(0x40UL)
  let follower = box(0x41UL)
  let size = d.watch_layout(lead)
  let width = s.signal((50.0 : Float))
  let sized = (w : Float) => {
    @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(20.0))
  }
  lead.bind_layout(() => sized(width.get()))
  follower.bind_layout(() => sized(size().w))
  let anchor = s.child()
  lbtn(d, anchor, main, 0x30UL, 1) |> ignore
  assert_true(
    plain_layer(d, s.child(), 0xA00UL, anchor_key=0x30UL, on_dismiss=_ => {
      width.set(90.0)
    }),
  )
  assert_true(lframe(d) is Staged(_))
  anchor.dispose()
  assert_true(lframe(d) is Staged(_))
  assert_eq(d.scene().abs_rect(lead.id()).unwrap().w, 90.0)
  assert_eq(d.scene().abs_rect(follower.id()).unwrap().w, 90.0)
}
