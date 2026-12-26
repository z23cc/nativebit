///|
/// ADR-3 revision: the reach a text slot needs is measured from its anchor, which sits at
/// `border_width + max(pad_l, pad_t)`. Growing any of those moves the anchor without
/// reshaping the paragraph and without rewriting the overlay, so every writer that can move
/// it has to re-grow the bound. These tests drive each of those writers.

///|
/// Root is a 64 pt clip holding a text row and a tall spacer, scrolled so the row sits
/// `scroll` pt ABOVE the clip. Growing the row's `pad_t` past `scroll` then pushes its
/// glyphs back down into the viewport while its rect stays offscreen -- the exact shape the
/// reach exists to cover.
fn reach_scrolled_row(
  scroll : Double,
) -> (Scene, StableId, StableId, DeterministicMetricsShaper) raise {
  let scene = Scene::new()
  let shaper = DeterministicMetricsShaper::new()
  let root = scene.create_box(1UL, {
    ..cull_fixed(64.0, 64.0),
    direction: Column,
    overflow: Clip,
  })
  let row = scene.create_text(2UL, cull_fixed(64.0, 8.0), "ADR3", {
    ..TextStyle::default(),
    font_size_pt: 8.0,
    wrap: false,
  })
  let spacer = scene.create_box(3UL, cull_fixed(64.0, 400.0), paint=cull_fill())
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, row))
  assert_true(scene.append_child(root, spacer))
  scene.layout(64.0, 64.0, shaper)
  scene.set_scroll_offset_d(root, 0.0, scroll)
  scene.layout(64.0, 64.0, shaper)
  (scene, root, row, shaper)
}

///|
/// Decodes all three encoders and returns the text draw commands they agree on.
fn reach_text_cmds(scene : Scene) -> Array[DecodedCmd] raise {
  cull_shapes(cull_read_all(scene))
}

///|
test "ADR-3: growing pad_t through set_layout refreshes the reach on a cached shape" {
  let (scene, _, row, shaper) = reach_scrolled_row(100.0)
  // Offscreen above, nothing drawn yet.
  assert_true(scene.layout_rect(row).unwrap().y == 0.0)
  assert_eq(reach_text_cmds(scene).length(), 0)
  let shapes_before = scene.layout_count()
  // Only `pad_t` changes: same text, same size, unconstrained wrap, so `ensure_text_shaped`
  // takes its cache-hit early return and never reaches the reshape site.
  assert_true(scene.set_layout(row, { ..cull_fixed(64.0, 8.0), pad_t: 120.0, }))
  scene.layout(64.0, 64.0, shaper)
  assert_true(scene.layout_count() > shapes_before)
  // The glyphs now land inside the clip while the rect is still 100 pt above it.
  let cmds = reach_text_cmds(scene)
  assert_eq(cmds.length(), 1)
  assert_true(cmds is [DrawShape(_, _, _, _, 20.0, _, _, _)])
}

///|
test "ADR-3: growing pad_t through reconcile refreshes the reach" {
  let scene = Scene::new()
  let shaper = DeterministicMetricsShaper::new()
  let build = (pad_t : Float) => {
    let arena = FrameArena::new()
    let root = arena.push_box(
      -1,
      1UL,
      { ..cull_fixed(64.0, 64.0), direction: Column, overflow: Clip, },
      None,
      -1,
      -1,
    )
    let _ = arena.push_text(
      root,
      2UL,
      { ..cull_fixed(64.0, 8.0), pad_t, },
      None,
      "ADR3",
      { ..TextStyle::default(), font_size_pt: 8.0, wrap: false, },
      -1,
      -1,
    )
    let _ = arena.push_box(
      root,
      3UL,
      cull_fixed(64.0, 400.0),
      Some(cull_fill()),
      -1,
      -1,
    )
    arena.set_root(root)
    arena
  }
  scene.reconcile(build(0.0))
  scene.sync_cold_after_reconcile(build(0.0), StableId::invalid())
  scene.layout(64.0, 64.0, shaper)
  scene.set_scroll_offset_d(scene.root_id(), 0.0, 100.0)
  scene.layout(64.0, 64.0, shaper)
  assert_eq(reach_text_cmds(scene).length(), 0)
  // The second arena differs only in `pad_t`, so the shape cache still hits.
  scene.reconcile(build(120.0))
  scene.layout(64.0, 64.0, shaper)
  let cmds = reach_text_cmds(scene)
  assert_eq(cmds.length(), 1)
  assert_true(cmds is [DrawShape(_, _, _, _, 20.0, _, _, _)])
}

///|
test "ADR-3: growing pad_l refreshes the reach of a slot that only holds an overlay" {
  let (scene, root, row, shaper) = reach_scrolled_row(100.0)
  assert_true(scene.set_text_target(root, row))
  let edit = TextEditState::new(text="ADR3").apply_pointer_caret(1, Downstream)
  ignore(
    scene.apply_text_edit_overlay(
      root,
      edit,
      TextOverlayStyle::default(),
      true,
      false,
      64.0,
      64.0,
      shaper,
    ),
  )
  let reach_before = scene.cull_reach_pt
  // `pad_l` moves the anchor too, and on a `wrap: false` row it changes nothing the shaper
  // would reshape for.
  assert_true(scene.set_layout(row, { ..cull_fixed(64.0, 8.0), pad_l: 140.0, }))
  scene.layout(64.0, 64.0, shaper)
  assert_true(scene.cull_reach_pt > reach_before)
  assert_true(scene.cull_reach_pt >= 140.0)
}

///|
/// P1-2: overlay rects are positioned against the text anchor and can sit at a negative
/// offset from it -- a line whose baseline is above its ascent puts the selection and the
/// caret at a negative `y`. Measuring only `x + w` and `y + h` leaves the bound short of
/// everything drawn above or left of the anchor.
test "ADR-3: overlay reach measures all four directions from the anchor" {
  let up : @nb.Rect = @nb.Rect::new(-30.0, -22.0, 2.0, 4.0)
  assert_eq(overlay_rect_reach_pt(up), 30.0)
  assert_eq(overlay_rect_reach_pt(@nb.Rect::new(0.0, -41.0, 2.0, 4.0)), 41.0)
  assert_eq(overlay_rect_reach_pt(@nb.Rect::new(3.0, 5.0, 7.0, 90.0)), 95.0)
  // NaN fields sanitize to 0 rather than poisoning the bound.
  assert_eq(
    overlay_rect_reach_pt(@nb.Rect::new(0.0 / 0.0, 0.0, 6.0, 0.0 / 0.0)),
    6.0,
  )
  let ov : TextOverlay = {
    shape_id: 0U,
    font_epoch: 0U,
    selection_rects: [
      {
        rect: @nb.Rect::new(0.0, -17.0, 4.0, 4.0),
        color: @nb.Color::rgb(1, 2, 3),
      },
    ],
    marked_underlines: [
      {
        rect: @nb.Rect::new(-55.0, 0.0, 4.0, 4.0),
        color: @nb.Color::rgb(1, 2, 3),
      },
    ],
    caret_rect: Some(@nb.Rect::new(0.0, -9.0, 2.0, 12.0)),
    caret_color: @nb.Color::rgb(1, 2, 3),
  }
  assert_eq(text_overlay_reach_pt(ov), 55.0)
}

///|
/// P1-3: `children_y_sorted[s]` has to mean "this exact child list is still in the order
/// `layout_box` placed it in". A node whose rect was written while it was unmounted carries
/// no ancestor for `retire_child_order` to walk, so attaching it has to retire the parent.
test "ADR-3: appending a hand-placed child retires the parent's recorded order" {
  let scene = Scene::new()
  let shaper = DeterministicMetricsShaper::new()
  let root = scene.create_box(1UL, {
    ..cull_fixed(64.0, 64.0),
    direction: Column,
    overflow: Clip,
  })
  let head = scene.create_box(2UL, cull_fixed(64.0, 8.0), paint=cull_fill())
  let below = scene.create_box(
    3UL,
    { ..cull_fixed(64.0, 8.0), margin_t: 68.0, },
    paint=cull_fill(),
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, head))
  assert_true(scene.append_child(root, below))
  scene.layout(64.0, 64.0, shaper)
  // The break would stop here: `below` starts past the clip and the order is recorded.
  assert_true(scene.children_y_sorted[root.idx])
  assert_true(scene.layout_rect(below).unwrap().y > 64.0)
  // Placed by hand while unmounted, so the retire walk has no parent to reach.
  let late = scene.create_box(4UL, cull_fixed(16.0, 16.0), paint=cull_fill())
  scene.set_layout_rect(late, {
    ..LayoutRect::zero(),
    y: 24.0,
    w: 16.0,
    h: 16.0,
  })
  assert_true(scene.append_child(root, late))
  assert_false(scene.children_y_sorted[root.idx])
  // Encode straight away, with no layout in between.
  let culled = cull_read_all(scene)
  cull_disable_early_outs(scene)
  let reference = cull_read_all(scene)
  assert_eq(culled.quads, reference.quads)
  // `head` at the top and the hand-placed `late`; `below` is genuinely offscreen and is
  // dropped by exact per-quad clipping in both, which is what makes the pair comparable.
  assert_eq(culled.quads.length(), 2)
  assert_eq(culled.quads[0].y, 0.0)
  assert_eq(culled.quads[1].y, 24.0)
  assert_eq(culled.quads[1].h, 16.0)
}

///|
test "ADR-3: replacing children in reverse order retires the recorded order" {
  let scene = Scene::new()
  let shaper = DeterministicMetricsShaper::new()
  let root = scene.create_box(1UL, {
    ..cull_fixed(64.0, 64.0),
    direction: Column,
    overflow: Clip,
  })
  let a = scene.create_box(2UL, cull_fixed(64.0, 8.0), paint=cull_fill())
  let b = scene.create_box(
    3UL,
    { ..cull_fixed(64.0, 8.0), margin_t: 68.0, },
    paint=cull_fill(),
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, a))
  assert_true(scene.append_child(root, b))
  scene.layout(64.0, 64.0, shaper)
  assert_true(scene.children_y_sorted[root.idx])
  // Same two nodes, reversed, with the rects they already have: now the later sibling is
  // the one at y=0 and the recorded order is a lie.
  assert_true(scene.replace_children(root, [b, a]))
  assert_false(scene.children_y_sorted[root.idx])
  let culled = cull_read_all(scene)
  cull_disable_early_outs(scene)
  let reference = cull_read_all(scene)
  assert_eq(culled.quads, reference.quads)
}

///|
/// P2-1: the negative-spacing check runs nine fields through one `min_f` chain.
/// `min_f(a, b)` is `if a < b { a } else { b }`, so a `NaN` in a `b` position is returned
/// unchanged and carries all the way to the final `< 0.0`, which it then fails. Here the
/// chain ends in `min_f(pads, margins)` with `margin_r` the `NaN` and a real negative
/// `pad_t` on the other side, so without sanitizing the negative padding is swallowed.
test "ADR-3: a NaN beside a negative margin still retires the ordering premise" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(64.0, 64.0))
  assert_true(scene.set_root_node(root))
  assert_true(scene.cull_layout_ordered)
  let child = scene.create_box(2UL, cull_fixed(8.0, 8.0))
  assert_true(scene.append_child(root, child))
  assert_true(scene.cull_layout_ordered)
  assert_true(
    scene.set_layout(child, {
      ..cull_fixed(8.0, 8.0),
      pad_t: -4.0,
      margin_r: 0.0 / 0.0,
    }),
  )
  assert_false(scene.cull_layout_ordered)
}

///|
/// The arena frontend reaches the same invariant by a different route: `reconcile_node`
/// rebuilds `first_child`/`next_sibling` itself and never goes through
/// `invalidate_measure_chain`, so it has to clear the record on its own. Reconciling the
/// same two keys in the opposite order leaves both slots holding the rects the last layout
/// gave them, with the list now saying the offscreen one comes first.
test "ADR-3: reconciling children in reverse order retires the recorded order" {
  let scene = Scene::new()
  let shaper = DeterministicMetricsShaper::new()
  let build = (reversed : Bool) => {
    let arena = FrameArena::new()
    let root = arena.push_box(
      -1,
      1UL,
      { ..cull_fixed(64.0, 64.0), direction: Column, overflow: Clip, },
      None,
      -1,
      -1,
    )
    let top = () => {
      arena.push_box(
        root,
        2UL,
        cull_fixed(64.0, 8.0),
        Some(cull_fill()),
        -1,
        -1,
      )
    }
    let low = () => {
      arena.push_box(
        root,
        3UL,
        { ..cull_fixed(64.0, 8.0), margin_t: 68.0, },
        Some(cull_fill()),
        -1,
        -1,
      )
    }
    if reversed {
      let _ = low()
      let _ = top()
    } else {
      let _ = top()
      let _ = low()
    }
    arena.set_root(root)
    arena
  }
  scene.reconcile(build(false))
  scene.layout(64.0, 64.0, shaper)
  let root_idx = scene.root_id().idx
  assert_true(scene.children_y_sorted[root_idx])
  scene.reconcile(build(true))
  assert_false(scene.children_y_sorted[root_idx])
  // Encode straight after reconcile, with no layout to re-record the order.
  let culled = cull_read_all(scene)
  cull_disable_early_outs(scene)
  let reference = cull_read_all(scene)
  assert_eq(culled.quads, reference.quads)
  assert_eq(culled.quads.length(), 1)
  assert_eq(culled.quads[0].y, 0.0)
}

///|
/// A layer stack places the root's children through `layout_sized_root`, which never runs
/// `layout_box`'s placement loop, so the order a plain root recorded has to go. It is
/// also the net under `place_overlay_layers`, which can `continue` past a layer with a lost
/// anchor before reaching its own retire.
test "ADR-3: the layer stack pass retires the root's recorded order" {
  let scene = Scene::new()
  let shaper = DeterministicMetricsShaper::new()
  let show = (stack : Bool) => {
    let arena = FrameArena::new()
    let root = arena.push_box(
      -1,
      1UL,
      { ..cull_fixed(64.0, 64.0), direction: Column, overflow: Clip, },
      None,
      -1,
      -1,
    )
    let _ = arena.push_box(
      root,
      2UL,
      cull_fixed(64.0, 8.0),
      Some(cull_fill()),
      -1,
      -1,
    )
    let layer = arena.push_box(
      root,
      3UL,
      { ..cull_fixed(16.0, 16.0), margin_t: 68.0, },
      Some(cull_fill()),
      -1,
      -1,
    )
    if stack {
      arena.set_layer_stack_root(root)
      arena.set_overlay_layer(
        layer,
        layer_flag_modal,
        0UL,
        AnchorSpec::centered(),
      )
    }
    arena.set_root(root)
    let pf = scene.focused_id()
    scene.reconcile(arena)
    scene.sync_cold_after_reconcile(arena, pf)
    scene.layout(64.0, 64.0, shaper)
  }
  show(false)
  let root = scene.root_id()
  assert_true(scene.children_y_sorted[root.idx])
  // The layer stack pass alone, with no `place_overlay_layers` after it.
  show(true)
  assert_eq(scene.root_id(), root)
  assert_false(scene.children_y_sorted[root.idx])
  let culled = cull_read_all(scene)
  cull_disable_early_outs(scene)
  assert_eq(culled.quads, cull_read_all(scene).quads)
}
